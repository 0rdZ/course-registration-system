"""Instructor pages scoped to courses assigned to the current account."""

from hashlib import sha256

import pymysql
from flask import Blueprint, abort, flash, redirect, render_template, request, url_for
from flask_login import current_user

from . import fields
from .auth import role_required
from .db import UserError, first, mutex, notify_error, procedure, query
from .seats import SEAT_COUNTS

bp = Blueprint("instructor", __name__, url_prefix="/instructor")
GRADE_SQL = """
    SELECT e.enrollment_id,e.student_id,e.status,e.final_grade,e.letter_grade,e.grade_point,e.graded_at,
           s.student_number,s.name
    FROM Enrollment e JOIN Student s USING (student_id)
    WHERE e.section_id=%s AND e.status IN ('enrolling','passed','failed')
"""


def grade_revision(row):
    values = tuple(row[key] for key in ("enrollment_id", "status", "final_grade", "graded_at"))
    return sha256(repr(values).encode()).hexdigest()


def owned_section(section_id):
    row = first("""
        SELECT sec.*,c.course_code,c.course_name,c.credits,sem.semester_name
        FROM Section sec JOIN Course c USING (course_id) JOIN Semester sem USING (semester_id)
        WHERE sec.section_id=%s AND sec.instructor_id=%s
    """, (section_id, current_user.profile_id))
    if not row:
        abort(404)
    return row


@bp.get("/sections")
@role_required("instructor")
def sections():
    terms = query("SELECT semester_id,semester_name FROM Semester ORDER BY is_current DESC,start_date DESC")
    term = request.args.get("semester", 0, type=int)
    rows = query(f"""
        SELECT sec.section_id,sec.section_code,sec.status,sec.capacity,
               c.course_code,c.course_name,sem.semester_name,COALESCE(seats.occupied,0) AS occupied,
               COALESCE(seats.studying,0) AS studying,
               COALESCE(seats.graded,0) AS graded,COALESCE(seats.passed,0) AS passed
        FROM Section sec JOIN Course c USING (course_id) JOIN Semester sem USING (semester_id)
        LEFT JOIN ({SEAT_COUNTS}) seats USING (section_id)
        WHERE sec.instructor_id=%s AND (%s=0 OR sec.semester_id=%s)
        ORDER BY sem.start_date DESC,c.course_code,sec.section_code
    """, (current_user.profile_id, term, term))
    return render_template("instructor_sections.html", title="我的课程班", rows=rows, terms=terms, term=term)


@bp.get("/sections/<int:section_id>")
@role_required("instructor")
def roster(section_id):
    section = owned_section(section_id)
    rows = query(GRADE_SQL + " ORDER BY s.student_number", (section_id,))
    for row in rows:
        row["revision"] = grade_revision(row)
    return render_template("instructor_roster.html", title=section["course_name"], section=section, rows=rows)


@bp.post("/sections/<int:section_id>/grades/<int:student_id>")
@role_required("instructor")
def save_grade(section_id, student_id):
    owned_section(section_id)
    try:
        score = fields.decimal(request.form.get("score"), "成绩", 0, 100)
        with mutex(f"grade:{section_id}:{student_id}"):
            row = first(GRADE_SQL + " AND e.student_id=%s", (section_id, student_id))
            if not row:
                abort(404)
            # 页面可能开在多个窗口。命名锁内比较原成绩版本，再交给现有过程校验并写入。
            if request.form.get("revision") != grade_revision(row):
                raise UserError("成绩已被修改，请核对最新成绩后重新提交。")
            procedure("sp_set_grade", current_user.profile_id, student_id, section_id, score)
        flash("成绩已保存，等级和绩点已重新计算。", "success")
    except (UserError, pymysql.MySQLError) as exc:
        notify_error(exc)
    return redirect(url_for("instructor.roster", section_id=section_id))
