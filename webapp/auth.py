"""Login, registration and role/ownership rules."""

from dataclasses import dataclass
from functools import wraps

import pymysql
from flask import Blueprint, abort, flash, redirect, render_template, request, session, url_for
from flask_login import UserMixin, current_user, login_required, login_user, logout_user
from werkzeug.security import check_password_hash, generate_password_hash

from . import fields
from .db import UserError, atomic, first, notify_error, query, write

bp = Blueprint("auth", __name__)


@dataclass
class User(UserMixin):
    account_id: int
    username: str
    role: str
    status: str
    profile_id: int | None
    name: str

    def get_id(self):
        return str(self.account_id)


def load_user(account_id):
    row = first("""
        SELECT a.account_id, a.username, a.role, a.status,
               CASE a.role WHEN 'student' THEN s.student_id
                           WHEN 'instructor' THEN i.instructor_id END AS profile_id,
               COALESCE(s.name, i.name, a.username) AS name
        FROM Account a
        LEFT JOIN Student s ON s.account_id = a.account_id AND a.role = 'student'
        LEFT JOIN Instructor i ON i.account_id = a.account_id AND a.role = 'instructor'
        WHERE a.account_id = %s
          AND (
            (a.role = 'admin' AND a.status = 'active')
            OR (a.role = 'student' AND a.status = 'active' AND s.student_id IS NOT NULL)
            OR (a.role = 'instructor' AND (
                (a.status = 'active' AND i.status = 'active')
                OR (a.status = 'pending' AND i.status = 'pending')
            ))
          )
    """, (account_id,))
    return User(**row) if row else None


def home_url(user):
    if user.status == "pending":
        return url_for("auth.pending")
    endpoint = {"student": "student.catalog", "instructor": "instructor.sections", "admin": "admin.dashboard"}
    return url_for(endpoint[user.role])


def role_required(*roles):
    def decorator(view):
        @wraps(view)
        @login_required
        def protected(*args, **kwargs):
            # 服务端以当前账号与档案为准，角色和对象 ID 不由表单决定。
            if current_user.status == "pending":
                return redirect(url_for("auth.pending"))
            if current_user.role not in roles:
                abort(403)
            return view(*args, **kwargs)
        return protected
    return decorator


@bp.route("/login", methods=("GET", "POST"))
def login():
    if current_user.is_authenticated:
        return redirect(home_url(current_user))
    if request.method == "POST":
        username = (request.form.get("username") or "").strip()
        password = request.form.get("password") or ""
        row = first("SELECT account_id, password_hash, status FROM Account WHERE username = %s", (username,))
        if row and len(password) <= 128 and check_password_hash(row["password_hash"], password):
            user = load_user(row["account_id"])
            if user:
                write("UPDATE Account SET last_login_at = NOW() WHERE account_id = %s", (user.account_id,))
                session.clear()
                login_user(user)
                return redirect(home_url(user))
            flash("账号尚不可用，请联系教务管理员。", "error")
        else:
            flash("账号或密码不正确。", "error")
    return render_template("login.html", title="登录")


@bp.post("/logout")
@login_required
def logout():
    logout_user()
    session.clear()
    return redirect(url_for("auth.login"))


@bp.get("/approval-status")
@login_required
def pending():
    if current_user.status != "pending":
        return redirect(home_url(current_user))
    return render_template("pending.html", title="教师注册待审批")


@bp.route("/register/<role>", methods=("GET", "POST"))
def register(role):
    if role not in ("student", "instructor"):
        abort(404)
    if current_user.is_authenticated:
        return redirect(home_url(current_user))
    majors = query("""
        SELECT m.major_id, CONCAT(d.department_name, ' · ', m.major_name) AS label
        FROM Major m JOIN Department d USING (department_id) ORDER BY label
    """) if role == "student" else ()
    departments = query("SELECT department_id, department_name FROM Department ORDER BY department_name") if role == "instructor" else ()
    if request.method == "POST":
        try:
            username = fields.text(request.form.get("username"), "账号", 50)
            name = fields.text(request.form.get("name"), "姓名", 50)
            contact = fields.text(request.form.get("contact_info"), "联系方式", 100, required=False)
            gender = fields.choice(request.form.get("gender", ""), "性别", ("", "M", "F")) or None
            password = request.form.get("password", "")
            if not 8 <= len(password) <= 128:
                raise UserError("密码长度须为 8–128 个字符。")
            passwd_hash = generate_password_hash(password)
            with atomic():
                pending_role = role == "instructor"
                account_id = write(
                    "INSERT INTO Account (username,password_hash,role,status) VALUES (%s,%s,%s,%s)",
                    (username, passwd_hash, role, "pending" if pending_role else "active"),
                )
                # 注册所需的账号、档案和审批记录在同一个事务创建，避免半成品。
                if pending_role:
                    department_id = fields.integer(request.form.get("department_id"), "院系")
                    write("""
                        INSERT INTO Instructor (name,gender,contact_info,department_id,status,account_id)
                        VALUES (%s,%s,%s,%s,'pending',%s)
                    """, (name, gender, contact, department_id, account_id))
                    write("""
                        INSERT INTO ApprovalRequest (applicant_account_id,request_type)
                        VALUES (%s,'instructor_register')
                    """, (account_id,))
                else:
                    student_number = fields.text(request.form.get("student_number"), "学号", 20)
                    major_id = fields.integer(request.form.get("major_id"), "专业")
                    dob = fields.temporal(request.form.get("date_of_birth"), "出生日期", "date", required=False)
                    write("""
                        INSERT INTO Student (name,student_number,gender,date_of_birth,contact_info,major_id,account_id)
                        VALUES (%s,%s,%s,%s,%s,%s,%s)
                    """, (name, student_number, gender, dob, contact, major_id, account_id))
            flash("申请已提交，可登录查看审批状态。" if pending_role else "注册成功，请登录。", "success")
            return redirect(url_for("auth.login"))
        except (UserError, pymysql.MySQLError) as exc:
            notify_error(exc)
    return render_template("register.html", title=f"{'学生' if role == 'student' else '教师'}注册",
                           role=role, majors=majors, departments=departments)


@bp.route("/profile", methods=("GET", "POST"))
@role_required("student", "instructor")
def profile():
    student = current_user.role == "student"
    profile_id = current_user.profile_id
    if request.method == "POST":
        try:
            contact = fields.text(request.form.get("contact_info"), "联系方式", 100, required=False)
            if student:
                write("UPDATE Student SET contact_info = %s WHERE student_id = %s", (contact, profile_id))
            else:
                # 教师只能维护个人字段。院系由管理员维护，POST 额外字段不参与写入。
                name = fields.text(request.form.get("name"), "姓名", 50)
                gender = fields.choice(request.form.get("gender", ""), "性别", ("", "M", "F")) or None
                write("UPDATE Instructor SET name=%s, gender=%s, contact_info=%s WHERE instructor_id=%s",
                      (name, gender, contact, profile_id))
            flash("资料已保存。", "success")
            return redirect(url_for("auth.profile"))
        except (UserError, pymysql.MySQLError) as exc:
            notify_error(exc)
    if student:
        person = first("""
            SELECT s.*, m.major_name, d.department_name FROM Student s
            JOIN Major m USING (major_id) JOIN Department d ON d.department_id=m.department_id
            WHERE s.student_id=%s
        """, (profile_id,))
    else:
        person = first("""
            SELECT i.*, d.department_name FROM Instructor i JOIN Department d USING (department_id)
            WHERE i.instructor_id=%s
        """, (profile_id,))
    return render_template("profile.html", title="个人资料", person=person, student=student)
