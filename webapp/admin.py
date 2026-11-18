"""Academic administration, approvals, statistics and validated data maintenance."""

from contextlib import nullcontext
import re

import pymysql
from flask import Blueprint, abort, flash, redirect, render_template, request, url_for
from flask_login import current_user

from . import fields
from .admin_data import ENTITIES, LIST_CHOICES, LIST_FILTERS
from .auth import role_required
from .db import UserError, atomic, first, mutex, notify_error, procedure, query, write
from .seats import OCCUPIES_SEAT, SEAT_COUNTS, seat_lock

bp = Blueprint("admin", __name__, url_prefix="/admin")
PAGE_SIZE = 25
APPROVAL_SQL = """
    SELECT ar.*,a.username,COALESCE(s.name,i.name,a.username) AS applicant,
           c.course_name,sem.semester_name,admin.username AS decision_by
    FROM ApprovalRequest ar JOIN Account a ON a.account_id=ar.applicant_account_id
    LEFT JOIN Student s ON s.account_id=a.account_id
    LEFT JOIN Instructor i ON i.account_id=a.account_id
    LEFT JOIN Course c ON c.course_id=ar.course_id
    LEFT JOIN Semester sem ON sem.semester_id=ar.target_semester_id
    LEFT JOIN Account admin ON admin.account_id=ar.decided_by
"""


@bp.get("/")
@role_required("admin")
def dashboard():
    totals = first("""
        SELECT (SELECT COUNT(*) FROM Student) AS students,
               (SELECT COUNT(*) FROM Instructor WHERE status='active') AS instructors,
               (SELECT COUNT(*) FROM Section WHERE status='open') AS sections,
               (SELECT COUNT(*) FROM ApprovalRequest WHERE status='pending') AS pending
    """)
    return render_template(
        "admin_dashboard.html", title="教务管理", totals=totals, entities=ENTITIES,
        latest=query(APPROVAL_SQL + " WHERE ar.status='pending' ORDER BY ar.created_at,ar.request_id LIMIT 6"),
    )


@bp.get("/approvals")
@role_required("admin")
def approvals():
    status = request.args.get("status", "pending")
    if status not in ("pending", "approved", "rejected", "all"):
        status = "pending"
    rows = query(APPROVAL_SQL + """
        WHERE (%s='all' OR ar.status=%s)
        ORDER BY ar.status<>'pending', ar.created_at DESC,ar.request_id DESC
    """, (status, status))
    return render_template("admin_approvals.html", title="审批中心", rows=rows, status=status)


@bp.post("/approvals/<int:request_id>")
@role_required("admin")
def decide(request_id):
    try:
        decision = fields.choice(request.form.get("decision"), "审批结果", ("approved", "rejected"))
        note = fields.text(request.form.get("note"), "审批备注", 255, required=False)
        procedure("sp_decide_request", request_id, current_user.account_id, decision, note)
        flash("审批结果已保存。", "success")
    except (UserError, pymysql.MySQLError) as exc:
        notify_error(exc)
    return redirect(url_for("admin.approvals"))


@bp.get("/statistics")
@role_required("admin")
def statistics():
    rates = query("SELECT * FROM vw_course_pass_rate ORDER BY semester_name DESC,course_code")
    buckets = query("SELECT * FROM vw_gpa_distribution ORDER BY gpa_bucket")
    return render_template("admin_statistics.html", title="成绩统计", rates=rates, buckets=buckets,
                           maximum=max((row["student_count"] for row in buckets), default=1))


def get_entity(slug):
    entity = ENTITIES.get(slug)
    if not entity:
        abort(404)
    return entity


def route_keys(entity, row):
    return {key: row[key] for key in entity.keys}


@bp.get("/data/<slug>")
@role_required("admin")
def records(slug):
    entity = get_entity(slug)
    # 表名和字段名只来自代码中的白名单。表单值与搜索词始终参数化。
    search = request.args.get("q", "").strip()[:100]
    searchable = [field for field in entity.fields if field.kind == "text"]
    clauses, args = [], []
    if search and searchable:
        match = " OR ".join(f"LOCATE(%s,`{field.name}`)>0" for field in searchable)
        clauses.append(f"({match})")
        args.extend([search] * len(searchable))
    options = {field.name: dict(field.options()) for field in entity.fields if field.kind == "select"}
    field_names = {field.name: field for field in entity.fields}
    filters, active_filters = [], {}
    for name in LIST_FILTERS.get(slug, ()):
        field = field_names[name]
        values = options[name] if name in options else LIST_CHOICES[name]
        selected = request.args.get(name, "")
        if selected in values:
            clauses.append(f"`{name}`=%s")
            args.append(int(selected) if field.source or field.kind != "select" else selected)
            active_filters[name] = selected
        filters.append((name, field.label.split("（")[0], values, active_filters.get(name, "")))
    where = " WHERE " + " AND ".join(clauses) if clauses else ""
    total = first(f"SELECT COUNT(*) AS count FROM `{entity.table}`{where}", tuple(args))["count"]
    pages = max(1, (total + PAGE_SIZE - 1) // PAGE_SIZE)
    page = max(1, min(request.args.get("page", 1, type=int), pages))
    order = ", ".join(f"`{key}`" for key in entity.keys)
    select_columns = f"`{entity.table}`.*"
    joins = ""
    if slug == "sections":
        select_columns += ", COALESCE(seats.occupied,0) AS occupied"
        joins = f" LEFT JOIN ({SEAT_COUNTS}) seats USING (section_id)"
    rows = query(f"""
        SELECT {select_columns} FROM `{entity.table}`{joins}{where} ORDER BY {order} LIMIT %s OFFSET %s
    """, (*args, PAGE_SIZE, (page - 1) * PAGE_SIZE))
    entries = [(row, route_keys(entity, row)) for row in rows]
    return render_template(
        "admin_records.html", title=entity.label, entity=entity, entities=ENTITIES, slug=slug,
        entries=entries, options=options, page=page, pages=pages, total=total,
        search=search, searchable=searchable, filters=filters, active_filters=active_filters,
    )


def ensure_no_prereq_cycle(course, prereq):
    graph = {}
    for edge in query("SELECT course_id,prereq_course_id FROM CoursePrereq"):
        graph.setdefault(edge["course_id"], []).append(edge["prereq_course_id"])
    pending = [prereq]
    seen = set()
    while pending:
        node = pending.pop()
        if node == course:
            raise UserError("该先修条件会形成循环。")
        if node not in seen:
            seen.add(node)
            pending.extend(graph.get(node, ()))


def before_save(slug, values, old):
    if slug == "prerequisites":
        ensure_no_prereq_cycle(values["course_id"], values["prereq_course_id"])
    elif slug == "semesters":
        if not re.fullmatch(r"\d{4}-\d{4}", values["academic_year"], flags=re.ASCII):
            raise UserError("学年格式应为 2026-2027。")
        start, end = (int(part) for part in values["academic_year"].split("-"))
        if end != start + 1:
            raise UserError("学年必须跨连续两年。")
        if values["start_date"] >= values["end_date"] or values["registration_start"] > values["registration_end"]:
            raise UserError("请核对学期和选课窗口的开始、结束时间。")
        if values["is_current"]:
            write("UPDATE Semester SET is_current=FALSE WHERE is_current=TRUE")
    elif slug == "sections":
        if not old or old["instructor_id"] != values["instructor_id"]:
            teacher = first("SELECT status FROM Instructor WHERE instructor_id=%s FOR UPDATE", (values["instructor_id"],))
            if not teacher or teacher["status"] != "active":
                raise UserError("请选择已启用的教师。")
        if old:
            counts = first(f"""
                SELECT COUNT(*) AS total,COALESCE(SUM({OCCUPIES_SEAT}),0) AS occupied
                FROM Enrollment WHERE section_id=%s
            """, (old["section_id"],))
            if counts["occupied"] > values["capacity"]:
                raise UserError("最大容量不能小于已占用席位数（含已评分学生）。")
            if counts["total"] and any(values[key] != old[key] for key in ("course_id", "semester_id")):
                raise UserError("已有选退课记录的课程班不能更换课程或学期。")
    elif slug == "instructors" and old and old["account_id"] and old["status"] != values["status"]:
        if "pending" in (old["status"], values["status"]):
            raise UserError("待审批账号须在审批中心处理。")
        write("UPDATE Account SET status=%s WHERE account_id=%s",
              ("active" if values["status"] == "active" else "disabled", old["account_id"]))


def maintenance_lock(slug):
    # 排课相关更新及先修图写入按组串行，保留现有触发器作为校验入口。
    family = {
        "sections": "schedule", "meetings": "schedule", "slots": "schedule",
        "prerequisites": "prerequisites", "semesters": "semesters",
    }.get(slug)
    return mutex(f"admin:{family}") if family else nullcontext()


@bp.route("/data/<slug>/new", methods=("GET", "POST"))
@role_required("admin")
def create_record(slug):
    return record_form(slug, editing=False)


@bp.route("/data/<slug>/edit", methods=("GET", "POST"))
@role_required("admin")
def edit_record(slug):
    return record_form(slug, editing=True)


def record_form(slug, editing):
    entity = get_entity(slug)
    keys, original = (), None
    if editing:
        try:
            keys = entity.key_values(request.args)
        except UserError:
            abort(404)
        original = entity.find(keys)
        if not original:
            abort(404)
    editable = [field for field in entity.fields if not editing or field.name not in entity.keys]
    if request.method == "POST":
        try:
            submitted = {field.name: field.parse(request.form.get(field.name)) for field in editable}
            where = " AND ".join(f"`{key}`=%s" for key in entity.keys)
            capacity_lock = seat_lock(keys[0]) if editing and slug == "sections" else nullcontext()
            with maintenance_lock(slug), capacity_lock, atomic():
                old = entity.find(keys, lock=True) if editing else None
                if editing and not old:
                    abort(404)
                values = {**(old or {}), **submitted}
                before_save(slug, values, old)
                if editing:
                    assignments = ", ".join(f"`{name}`=%s" for name in submitted)
                    write(f"UPDATE `{entity.table}` SET {assignments} WHERE {where}", (*submitted.values(), *keys))
                else:
                    names = ", ".join(f"`{name}`" for name in submitted)
                    marks = ", ".join(["%s"] * len(submitted))
                    write(f"INSERT INTO `{entity.table}` ({names}) VALUES ({marks})", tuple(submitted.values()))
            flash(f"{entity.label}已保存。", "success")
            return redirect(url_for("admin.records", slug=slug))
        except (UserError, pymysql.MySQLError) as exc:
            notify_error(exc)
    controls = []
    for field in editable:
        if request.method == "POST":
            value = request.form.get(field.name, "")
        else:
            raw = original[field.name] if editing else field.default
            value = ("1" if raw else "") if field.kind == "checkbox" else field.form_value(raw)
        controls.append((field, field.options(), value))
    endpoint = "admin.edit_record" if editing else "admin.create_record"
    action = url_for(endpoint, slug=slug, **(route_keys(entity, original) if editing else {}))
    return render_template("admin_record.html", title=("编辑" if editing else "新增") + entity.label,
                           entity=entity, slug=slug, controls=controls, action=action)


@bp.post("/data/<slug>/delete")
@role_required("admin")
def delete_record(slug):
    entity = get_entity(slug)
    try:
        keys = entity.key_values(request.args)
        with maintenance_lock(slug), atomic():
            row = entity.find(keys, lock=True)
            if not row:
                abort(404)
            if row.get("account_id") is not None and slug in ("students", "instructors"):
                raise UserError("这份档案关联了登录账号，请通过状态字段维护。")
            where = " AND ".join(f"`{key}`=%s" for key in entity.keys)
            write(f"DELETE FROM `{entity.table}` WHERE {where}", keys)
        flash(f"{entity.label}已删除。", "success")
    except (UserError, pymysql.MySQLError) as exc:
        notify_error(exc)
    return redirect(url_for("admin.records", slug=slug))
