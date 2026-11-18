"""Student course selection, timetable, records and retake requests."""

import csv
from io import StringIO

import pymysql
from flask import Blueprint, Response, abort, flash, redirect, render_template, request, url_for
from flask_login import current_user

from . import COURSE_TYPES, fields
from .auth import role_required
from .db import UserError, atomic, first, notify_error, procedure, query, write
from .seats import OCCUPIES_SEAT, SEAT_COUNTS, seat_lock

bp = Blueprint("student", __name__, url_prefix="/student")
PAGE_SIZE = 15
SCHEDULE_SQL = """
    SELECT * FROM vw_current_schedule WHERE student_id=%s AND semester_id=%s
    ORDER BY day_of_week,period_no,course_code,section_id
"""
TRANSCRIPT_SQL = """
    SELECT * FROM vw_student_transcript WHERE student_id=%s AND status IN ('passed','failed')
    ORDER BY semester_name DESC,course_code,attempt_no
"""
CATALOG_SQL = f"""
    FROM Section sec JOIN Course c USING (course_id)
    JOIN Instructor i USING (instructor_id)
    LEFT JOIN ({SEAT_COUNTS}) seats USING (section_id)
    WHERE sec.semester_id=%s AND sec.status IN ('open','closed') AND c.is_active=TRUE
      AND (%s='' OR LOCATE(%s,c.course_code)>0 OR LOCATE(%s,c.course_name)>0)
      AND (%s='' OR c.course_type=%s)
"""
RETAKE_TARGETS_SQL = """
    FROM Enrollment e
    JOIN Section completed ON completed.section_id=e.section_id
    JOIN Semester prior ON prior.semester_id=completed.semester_id
    JOIN Course c ON c.course_id=completed.course_id
    JOIN Section offered ON offered.course_id=c.course_id AND offered.status IN ('open','draft')
    JOIN Semester target ON target.semester_id=offered.semester_id
        AND target.start_date>prior.start_date
    WHERE e.student_id=%s AND e.status='passed'
      AND c.is_active=TRUE AND target.registration_end>=NOW()
"""


def semesters():
    options = query("""
        SELECT *, (NOW() BETWEEN registration_start AND registration_end) AS registration_open
        FROM Semester ORDER BY is_current DESC,start_date DESC,semester_id DESC
    """)
    requested = request.args.get("semester", type=int)
    selected = next((row for row in options if row["semester_id"] == requested), None)
    if not selected and options:
        selected = options[0]
    return selected, options


def grid(schedule, preview=()):
    cells = {}
    for meeting in schedule:
        cells.setdefault((meeting["period_no"], meeting["day_of_week"]), []).append(meeting)
    for meeting in preview:
        cells.setdefault((meeting["period_no"], meeting["day_of_week"]), []).append({**meeting, "preview": True})
    return {
        "days": range(1, max((5, *(day for _, day in cells))) + 1),
        "periods": range(1, max((3, *(period for period, _ in cells))) + 1),
        "cells": cells,
    }


def section_meetings(section_ids):
    if not section_ids:
        return {}
    marks = ",".join(["%s"] * len(section_ids))
    meetings = query(f"""
        SELECT sm.section_id,sm.classroom,ts.day_of_week,ts.period_no,ts.start_time,ts.end_time
        FROM SectionMeeting sm JOIN TimeSlot ts USING (slot_id)
        WHERE sm.section_id IN ({marks})
        ORDER BY ts.day_of_week,ts.period_no
    """, tuple(section_ids))
    grouped = {}
    for item in meetings:
        grouped.setdefault(item["section_id"], []).append(item)
    return grouped


def eligibility(section, semester, schedule, selected_meetings, credits):
    student_id = current_user.profile_id
    rules = first("""
        SELECT
            fn_check_prereq(s.student_id,%s) AS prereq,
            s.status AS student_status,
            EXISTS (
                SELECT 1 FROM Enrollment e JOIN Section sec USING (section_id)
                WHERE e.student_id=s.student_id AND sec.course_id=%s AND sec.semester_id=%s
                  AND e.status IN ('enrolling','passed','failed')
            ) AS duplicate_course,
            EXISTS (
                SELECT 1 FROM Enrollment e JOIN Section sec USING (section_id)
                WHERE e.student_id=s.student_id AND sec.course_id=%s AND e.status='passed'
            ) AND NOT EXISTS (
                SELECT 1 FROM ApprovalRequest ar
                WHERE ar.applicant_account_id=s.account_id AND ar.request_type='retake'
                  AND ar.course_id=%s AND ar.target_semester_id=%s AND ar.status='approved'
            ) AS needs_retake
        FROM Student s WHERE s.student_id=%s
    """, (section["course_id"], section["course_id"], semester["semester_id"],
          section["course_id"], section["course_id"], semester["semester_id"], student_id))
    taken = {(m["day_of_week"], m["period_no"]) for m in schedule}
    overlap = taken.intersection((m["day_of_week"], m["period_no"]) for m in selected_meetings)
    total = credits + section["credits"]
    checks = [
        (rules["prereq"] == "OK", "先修条件已满足" if rules["prereq"] == "OK" else f'待满足的先修课程 {rules["prereq"]}'),
        (bool(selected_meetings) and not overlap, "目标班尚未排课" if not selected_meetings else
         "与当前课表时间冲突" if overlap else "与当前课表无冲突"),
        (total <= 40, f"选课后 {total:g} / 40 学分"),
    ]
    blockers = [
        message for blocked, message in (
            (rules["student_status"] != "active", "当前学籍状态不可选课。"),
            (not semester["registration_open"], "当前不在选课时间窗口。"),
            (section["status"] != "open", "该课程班未开放。"),
            (section["available_seats"] <= 0, "该课程班已满。"),
            (rules["duplicate_course"], "本学期已有该课程的修读记录。"),
            (rules["needs_retake"], "已通过的课程须先获批重修。"),
        ) if blocked
    ]
    # 预览用于及时反馈。容量与资格以提交时数据库事务的检查结果为准。
    return checks, blockers


@bp.get("/courses")
@role_required("student")
def catalog():
    semester, options = semesters()
    if not semester:
        return render_template("catalog.html", title="课程选择", semester=None, semesters=options)
    student_id = current_user.profile_id
    semester_id = semester["semester_id"]
    search = request.args.get("q", "").strip()[:100]
    course_type = request.args.get("category", "")
    course_type = course_type if course_type in COURSE_TYPES else ""
    args = (semester_id, search, search, search, course_type, course_type)
    total = first(f"SELECT COUNT(*) AS total {CATALOG_SQL}", args)["total"]
    pages = max(1, (total + PAGE_SIZE - 1) // PAGE_SIZE)
    page = max(1, min(request.args.get("page", 1, type=int), pages))
    rows = query(f"""
        SELECT sec.section_id,sec.section_code,sec.course_id,sec.status,
               c.course_code,c.course_name,c.credits,c.course_type,i.name AS instructor_name,
               sec.capacity,GREATEST(0,sec.capacity-COALESCE(seats.occupied,0)) AS available_seats,
               (SELECT e.status FROM Enrollment e WHERE e.student_id=%s AND e.section_id=sec.section_id) AS enrollment_status
        {CATALOG_SQL}
        ORDER BY CASE c.course_type WHEN '通识必修课' THEN 0 WHEN '专业必修课' THEN 1 ELSE 2 END,
                 c.course_code,sec.section_code,sec.section_id
        LIMIT %s OFFSET %s
    """, (student_id, *args, PAGE_SIZE, (page - 1) * PAGE_SIZE))
    selected_id = request.args.get("section", type=int)
    selected = next((row for row in rows if row["section_id"] == selected_id), rows[0] if rows else None)
    meetings = section_meetings([row["section_id"] for row in rows])
    credits = first("SELECT fn_planned_credits(%s,%s) AS credits", (student_id, semester_id))["credits"]
    schedule = query(SCHEDULE_SQL, (student_id, semester_id))
    checks, blockers, preview = [], [], []
    if selected:
        selected_meetings = meetings.get(selected["section_id"], ())
        checks, blockers = eligibility(selected, semester, schedule, selected_meetings, credits)
        if selected["enrollment_status"] != "enrolling":
            preview = [{**item, "course_name": selected["course_name"]} for item in selected_meetings]
    return render_template(
        "catalog.html", title="课程选择", semester=semester, semesters=options, rows=rows,
        courses_types=COURSE_TYPES, search=search, category=course_type, selected=selected,
        meetings=meetings, checks=checks, blockers=blockers, grid=grid(schedule, preview),
        can_enroll=bool(selected and all(ok for ok, _ in checks) and not blockers),
        credits=credits, page=page, pages=pages, total=total,
    )


@bp.post("/courses/<int:section_id>/enroll")
@role_required("student")
def enroll(section_id):
    section = first("SELECT semester_id FROM Section WHERE section_id=%s", (section_id,))
    if not section:
        abort(404)
    try:
        with seat_lock(section_id):
            available = first(f"""
                SELECT sec.capacity,c.is_active,(
                    SELECT COUNT(*) FROM Enrollment WHERE section_id=sec.section_id AND {OCCUPIES_SEAT}
                ) AS occupied
                FROM Section sec JOIN Course c USING (course_id) WHERE section_id=%s
            """, (section_id,))
            if not available:
                abort(404)
            if not available["is_active"]:
                raise UserError("该课程已停开。")
            if available["occupied"] >= available["capacity"]:
                raise UserError("选课失败：课程班容量已满")
            procedure("sp_enroll_course", current_user.profile_id, section_id)
        flash("选课成功，课表已更新。", "success")
    except (UserError, pymysql.MySQLError) as exc:
        notify_error(exc)
    return redirect(url_for("student.catalog", semester=section["semester_id"], section=section_id,
                            q=request.form.get("q", "")[:100], category=request.form.get("category", "")[:30],
                            page=request.form.get("page", "1")[:10]))


@bp.post("/schedule/<int:section_id>/drop")
@role_required("student")
def drop(section_id):
    row = first("SELECT semester_id FROM Section WHERE section_id=%s", (section_id,))
    if not row:
        abort(404)
    try:
        with seat_lock(section_id):
            procedure("sp_drop_course", current_user.profile_id, section_id)
        flash("已退课。", "success")
    except (UserError, pymysql.MySQLError) as exc:
        notify_error(exc)
    return redirect(url_for("student.schedule", semester=row["semester_id"]))


@bp.get("/schedule")
@role_required("student")
def schedule():
    semester, options = semesters()
    if not semester:
        return render_template("schedule.html", title="我的课表", semester=None, semesters=options)
    args = (current_user.profile_id, semester["semester_id"])
    schedule_error = None
    try:
        official_grid = grid(procedure("sp_export_timetable", *args))
    except pymysql.MySQLError as exc:
        if exc.args[0] != 1644:
            raise
        schedule_error = exc.args[1]
        official_grid = None
    enrollments = query("""
        SELECT c.course_code,c.course_name,c.credits,sec.section_code,sec.section_id,
               i.name AS instructor_name,e.status,
               EXISTS(SELECT 1 FROM SectionMeeting sm WHERE sm.section_id=sec.section_id) AS scheduled
        FROM Enrollment e JOIN Section sec USING (section_id) JOIN Course c USING (course_id)
        JOIN Instructor i USING (instructor_id)
        WHERE e.student_id=%s AND sec.semester_id=%s AND e.status IN ('enrolling','dropped')
        ORDER BY e.status='enrolling' DESC,c.course_code
    """, args)
    credits = first("SELECT fn_planned_credits(%s,%s) AS credits", args)["credits"]
    return render_template("schedule.html", title="我的课表", semester=semester, semesters=options,
                           grid=official_grid, schedule_error=schedule_error,
                           enrollments=enrollments, credits=credits)


def download(filename, columns, rows):
    buffer = StringIO()
    buffer.write("\ufeff")
    writer = csv.writer(buffer)
    writer.writerow(label for _, label in columns)
    for row in rows:
        values = []
        for key, _ in columns:
            value = row[key]
            if key == "day_of_week":
                value = ("周一", "周二", "周三", "周四", "周五", "周六", "周日")[value - 1]
            if isinstance(value, str) and value.lstrip().startswith(("=", "+", "-", "@")):
                value = "'" + value  # 防止表格软件把用户填写的文本当作公式。
            values.append(value)
        writer.writerow(values)
    return Response(buffer.getvalue(), content_type="text/csv; charset=utf-8",
                    headers={"Content-Disposition": f'attachment; filename="{filename}"',
                             "Cache-Control": "no-store"})


@bp.get("/schedule/export/<int:semester_id>")
@role_required("student")
def export_schedule(semester_id):
    try:
        rows = procedure("sp_export_timetable", current_user.profile_id, semester_id)
    except pymysql.MySQLError as exc:
        notify_error(exc)
        return redirect(url_for("student.schedule", semester=semester_id))
    return download("timetable.csv", (
        ("semester_name", "学期"), ("course_code", "课程代码"), ("course_name", "课程"),
        ("credits", "学分"), ("instructor_name", "教师"), ("day_of_week", "星期"),
        ("period_no", "节次"), ("start_time", "开始"), ("end_time", "结束"), ("classroom", "教室"),
    ), rows)


@bp.get("/transcript")
@role_required("student")
def transcript():
    student_id = current_user.profile_id
    rows = query(TRANSCRIPT_SQL, (student_id,))
    completed = query("""
        SELECT * FROM vw_student_completed_courses WHERE student_id=%s ORDER BY course_code
    """, (student_id,))
    gpa = first("SELECT fn_calculate_gpa(%s) AS gpa", (student_id,))["gpa"]
    return render_template("transcript.html", title="成绩单", rows=rows, completed=completed, gpa=gpa)


@bp.get("/transcript/export")
@role_required("student")
def export_transcript():
    rows = query(TRANSCRIPT_SQL, (current_user.profile_id,))
    return download("transcript.csv", (
        ("semester_name", "学期"), ("course_code", "课程代码"), ("course_name", "课程"),
        ("credits", "学分"), ("final_grade", "成绩"), ("letter_grade", "等级"),
        ("grade_point", "绩点"), ("attempt_no", "修读次数"),
    ), rows)


@bp.get("/degree")
@role_required("student")
def degree():
    args = (current_user.profile_id,)
    program = first("""
        SELECT m.major_name,m.total_min_credits,d.department_name FROM Student s
        JOIN Major m USING (major_id) JOIN Department d ON m.department_id=d.department_id
        WHERE s.student_id=%s
    """, args)
    progress = query("SELECT * FROM vw_degree_progress WHERE student_id=%s ORDER BY course_type", args)
    missing = query("""
        SELECT * FROM vw_missing_required_courses WHERE student_id=%s ORDER BY recommended_semester,course_code
    """, args)
    curriculum = query("""
        SELECT c.course_code,c.course_name,c.credits,c.course_type,cc.requirement_type,cc.recommended_semester
        FROM Student s JOIN CurriculumCourse cc USING (major_id) JOIN Course c USING (course_id)
        WHERE s.student_id=%s ORDER BY cc.recommended_semester,c.course_code
    """, args)
    semesters_with_dates = query("""
        SELECT semester_name,registration_start,registration_end
        FROM Semester WHERE registration_end>=NOW() ORDER BY is_current DESC,registration_start
    """)
    return render_template("degree.html", title="培养方案", program=program, progress=progress,
                           missing=missing, curriculum=curriculum, registration=semesters_with_dates)


@bp.route("/retakes", methods=("GET", "POST"))
@role_required("student")
def retakes():
    student_id, account_id = current_user.profile_id, current_user.account_id
    if request.method == "POST":
        try:
            course, _, semester = request.form.get("target", "").partition(":")
            course_id = fields.integer(course, "课程")
            semester_id = fields.integer(semester, "学期")
            note = fields.text(request.form.get("note"), "原因", 255, required=False)
            with atomic():
                # 同一个学生的重修申请和选课共用 Student 行锁，避免并发重复提交。
                student = first("SELECT status FROM Student WHERE student_id=%s FOR UPDATE", (student_id,))
                if not student or student["status"] != "active":
                    raise UserError("当前学籍状态不可申请重修。")
                if not first(f"""
                    SELECT 1 {RETAKE_TARGETS_SQL}
                    AND c.course_id=%s AND target.semester_id=%s
                    LIMIT 1
                """, (student_id, course_id, semester_id)):
                    raise UserError("请选择已通过且在后续学期开班的课程。")
                if first("""
                    SELECT 1 FROM ApprovalRequest
                    WHERE applicant_account_id=%s AND request_type='retake' AND course_id=%s
                    AND target_semester_id=%s AND status IN ('pending','approved') LIMIT 1
                """, (account_id, course_id, semester_id)):
                    raise UserError("该课程与学期已有待审或已批准的申请。")
                write("""
                    INSERT INTO ApprovalRequest
                        (applicant_account_id,request_type,course_id,target_semester_id,note)
                    VALUES (%s,'retake',%s,%s,%s)
                """, (account_id, course_id, semester_id, note))
            flash("重修申请已提交。", "success")
            return redirect(url_for("student.retakes"))
        except (UserError, pymysql.MySQLError) as exc:
            notify_error(exc)
    targets = query(f"""
        SELECT DISTINCT c.course_id,c.course_code,c.course_name,target.semester_id,
                        target.semester_name,target.start_date
        {RETAKE_TARGETS_SQL} ORDER BY c.course_code,target.start_date
    """, (student_id,))
    history = query("""
        SELECT ar.*,c.course_code,c.course_name,sem.semester_name
        FROM ApprovalRequest ar JOIN Course c USING (course_id)
        JOIN Semester sem ON sem.semester_id=ar.target_semester_id
        WHERE ar.applicant_account_id=%s AND ar.request_type='retake' ORDER BY ar.request_id DESC
    """, (account_id,))
    return render_template("retakes.html", title="重修申请", targets=targets, history=history)
