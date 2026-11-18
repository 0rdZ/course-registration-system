"""Bootstrap a separate, fresh demo database using the project's original SQL."""

from pathlib import Path
from runpy import run_path
import re

import click
import pymysql
from flask import current_app
from flask.cli import with_appcontext
from werkzeug.security import generate_password_hash

from .db import UserError, atomic, connect, first, mutex, query, write

DEMO_COURSE = "DEMO-RETAKE"
DEMO_TERM = "重修演示学期"


def prepare_retake_demo():
    # 独立的课程、班级和目标学期，不覆盖用户已经录入的成绩或审批。
    with mutex("demo:retake"), atomic():
        student = first("""
            SELECT s.student_id FROM Student s JOIN Account a USING (account_id)
            WHERE a.username='student02' AND s.student_number='TEST002' AND a.role='student'
              AND a.status='active' AND s.status='active'
        """)
        teacher = first("""
            SELECT i.instructor_id,i.department_id FROM Instructor i JOIN Account a USING (account_id)
            WHERE a.username='teacher02' AND a.role='instructor' AND i.status='active'
        """)
        history = first("""
            SELECT semester_id,end_date FROM Semester WHERE academic_year='2025-2026' AND term=2
        """)
        if not (student and teacher and history):
            raise UserError("缺少 student02、teacher02 或历史学期，请在包含原始种子数据的演示库运行。")

        course = first("SELECT course_id,course_name,is_active FROM Course WHERE course_code=%s", (DEMO_COURSE,))
        if course and (course["course_name"] != "重修演示课程" or not course["is_active"]):
            raise UserError("演示课程代码 DEMO-RETAKE 已被占用或停用。")
        target = first("""
            SELECT sem.semester_id
            FROM Semester sem JOIN Section sec USING (semester_id) JOIN Course c USING (course_id)
            WHERE sem.semester_name=%s AND sec.section_code='DEMO-R' AND c.course_code=%s
        """, (DEMO_TERM, DEMO_COURSE))
        if target:
            target_id = target["semester_id"]
            write("""
                UPDATE Semester SET registration_start=NOW()-INTERVAL 1 DAY,registration_end=NOW()+INTERVAL 7 DAY
                WHERE semester_id=%s AND NOW() NOT BETWEEN registration_start AND registration_end
            """, (target_id,))
        else:
            used = {row["academic_year"] for row in query("SELECT academic_year FROM Semester WHERE term=1")}
            year = max(first("SELECT YEAR(CURDATE()) AS year")["year"], history["end_date"].year) + 1
            while f"{year}-{year + 1}" in used:
                year += 1
            target_id = write("""
                INSERT INTO Semester
                    (academic_year,term,semester_name,start_date,end_date,registration_start,registration_end)
                VALUES (%s,1,%s,%s,%s,NOW()-INTERVAL 1 DAY,NOW()+INTERVAL 7 DAY)
            """, (f"{year}-{year + 1}", DEMO_TERM, f"{year}-09-01", f"{year + 1}-01-15"))

        course_id = course["course_id"] if course else write("""
            INSERT INTO Course (course_code,course_name,credits,department_id,course_type)
            VALUES (%s,'重修演示课程',3,%s,'专业选修课')
        """, (DEMO_COURSE, teacher["department_id"]))

        historical_section_id = ensure_demo_section(
            course_id, history["semester_id"], teacher["instructor_id"], "DEMO-H", "closed")
        ensure_demo_section(course_id, target_id, teacher["instructor_id"], "DEMO-R", "open")
        if not first("SELECT 1 FROM Enrollment WHERE student_id=%s AND section_id=%s",
                     (student["student_id"], historical_section_id)):
            write("""
                INSERT INTO Enrollment (student_id,section_id,status,final_grade,letter_grade,grade_point,
                                        attempt_no,enrolled_at,graded_at)
                SELECT %s,%s,'passed',85,fn_letter_grade(85),fn_grade_point(85),1,
                       registration_start,TIMESTAMP(end_date,'18:00:00')
                FROM Semester WHERE semester_id=%s
            """, (student["student_id"], historical_section_id, history["semester_id"]))


def ensure_demo_section(course_id, semester_id, instructor_id, code, status):
    row = first("""
        SELECT section_id FROM Section WHERE course_id=%s AND semester_id=%s AND section_code=%s
    """, (course_id, semester_id, code))
    if row:
        return row["section_id"]
    slot = first("""
        SELECT ts.slot_id FROM TimeSlot ts WHERE NOT EXISTS (
            SELECT 1 FROM SectionMeeting sm JOIN Section sec USING (section_id)
            WHERE sm.slot_id=ts.slot_id AND sec.instructor_id=%s AND sec.semester_id=%s
        ) ORDER BY ts.day_of_week DESC,ts.period_no DESC LIMIT 1
    """, (instructor_id, semester_id))
    if not slot:
        raise UserError("演示教师没有空闲节次，请先在后台新增节次。")
    section_id = write("""
        INSERT INTO Section (course_id,semester_id,instructor_id,section_code,capacity,status)
        VALUES (%s,%s,%s,%s,30,%s)
    """, (course_id, semester_id, instructor_id, code, status))
    write("INSERT INTO SectionMeeting (section_id,slot_id,classroom) VALUES (%s,%s,'演示教室')",
          (section_id, slot["slot_id"]))
    return section_id


@click.command("seed-retake-demo")
@with_appcontext
def seed_retake_demo():
    """Add the student02 retake example to an existing demo database."""
    if not re.fullmatch(r"course_reg_[A-Za-z0-9_]{1,48}", current_app.config["DB_NAME"]):
        raise click.ClickException("请将数据库连接指向演示库，例如 course_reg_web。")
    try:
        prepare_retake_demo()
    except (UserError, pymysql.MySQLError) as exc:
        raise click.ClickException(str(exc)) from exc
    click.echo("重修演示已就绪：student02 → 重修申请 → DEMO-RETAKE / 重修演示学期。")


@click.command("init-demo")
@click.option("--password", prompt="演示账号密码", hide_input=True, confirmation_prompt=True)
@with_appcontext
def init_demo(password):
    """Create a new demo database and initialize the five demo accounts."""
    name = current_app.config["DB_NAME"]
    if not re.fullmatch(r"course_reg_[A-Za-z0-9_]{1,48}", name):
        raise click.ClickException("演示库名须以 course_reg_ 开头，例如 course_reg_web。")
    if not 8 <= len(password) <= 128:
        raise click.ClickException("演示密码长度须为 8–128 个字符。")

    # 复用数据库测试的安装顺序和 DELIMITER 解析，不执行原有的 DROP DATABASE 脚本。
    repository = Path(__file__).resolve().parents[1]
    loader = run_path(str(repository / "tests" / "run.py"))
    try:
        with connect(database=False, dict_rows=False) as connection:
            with connection.cursor() as cursor:
                cursor.execute(f"CREATE DATABASE `{name}` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci")
                try:
                    connection.select_db(name)
                    for script in loader["SETUP_SCRIPTS"]:
                        loader["run_script"](connection, script)
                    cursor.execute("""
                        UPDATE Account SET password_hash=%s
                        WHERE password_hash='TEST_ONLY_NOT_A_REAL_HASH'
                    """, (generate_password_hash(password),))
                    prepare_retake_demo()
                except Exception:
                    # 只清理本次命令刚创建成功的数据库。CREATE 遇到同名数据库时不会走到这里。
                    cursor.execute(f"DROP DATABASE `{name}`")
                    raise
    except pymysql.MySQLError as exc:
        if exc.args[0] == 1007:
            raise click.ClickException(f"数据库 {name} 已存在，请配置另一个演示库名。") from exc
        raise click.ClickException(str(exc)) from exc
    except (UserError, RuntimeError) as exc:
        raise click.ClickException(str(exc)) from exc

    click.echo(f"演示库 {name} 初始化完成。账号：admin01、student01、student02、teacher01、teacher02。")
