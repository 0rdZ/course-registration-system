"""Integration regressions against a freshly initialized MySQL database."""

import re
import unittest
from datetime import datetime, timedelta
from unittest.mock import patch
from uuid import uuid4

from webapp import create_app
from webapp.admin_data import ENTITIES
from webapp.db import connect, first


PASSWORD = "Fixture-Pass-2026"
CSRF = re.compile(r'name="csrf_token" value="([^"]+)"')
REVISION = re.compile(r'name="revision" value="([^"]+)"')


class WebFlows(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        name = f"course_reg_webtest_{uuid4().hex}"
        cls.app = create_app({"TESTING": True, "DB_NAME": name, "SECRET_KEY": "test-session"})
        result = cls.app.test_cli_runner().invoke(
            args=["init-demo"], input=f"{PASSWORD}\n{PASSWORD}\n",
        )
        if result.exit_code:
            raise RuntimeError(f"Cannot initialize test database: {result.output}") from result.exception
        cls.addClassCleanup(cls.drop_test_db, name)

    @classmethod
    def drop_test_db(cls, name):
        with cls.app.app_context(), connect(database=False) as connection, connection.cursor() as cursor:
            cursor.execute(f"DROP DATABASE `{name}`")

    def login(self, username):
        client = self.app.test_client()
        token = self.token(client, "/login")
        response = client.post("/login", data={"csrf_token": token, "username": username, "password": PASSWORD})
        self.assertEqual(response.status_code, 302, response.get_data(as_text=True))
        return client, response.location

    def token(self, client, url):
        response = client.get(url)
        html = response.get_data(as_text=True)
        self.assertEqual(response.status_code, 200, html)
        match = CSRF.search(html)
        self.assertIsNotNone(match, f"No CSRF token on {url}")
        return match.group(1)

    def submit(self, client, url, token_page, **data):
        data["csrf_token"] = self.token(client, token_page)
        return client.post(url, data=data, follow_redirects=True)

    def value(self, sql, *args):
        with self.app.app_context():
            return first(sql, args)

    def expect(self, response, fragment, status=200):
        self.assertEqual(response.status_code, status, response.get_data(as_text=True))
        self.assertIn(fragment, response.get_data(as_text=True))

    def test_admin_data_and_prerequisite_cycle(self):
        admin, location = self.login("admin01")
        self.assertEqual(location, "/admin/")
        self.expect(admin.get("/admin/"), "基础数据")
        for slug in ENTITIES:
            new = f"/admin/data/{slug}/new"
            self.expect(admin.get(f"/admin/data/{slug}"), f'href="{new}"')
            self.expect(admin.get(new), f'action="{new}"')
        self.expect(self.submit(admin, "/admin/data/departments/new", "/admin/data/departments/new",
                                department_name="自动化验收学院"), "院系已保存")
        row = self.value("SELECT department_id FROM Department WHERE department_name=%s", "自动化验收学院")
        key = row["department_id"]
        edit = f"/admin/data/departments/edit?department_id={key}"
        self.expect(admin.get(edit), "自动化验收学院")
        self.expect(self.submit(admin, edit, edit, department_name="自动化验收学院二"), "院系已保存")
        self.expect(self.submit(admin, f"/admin/data/departments/delete?department_id={key}",
                                "/admin/data/departments"), "院系已删除")
        self.expect(self.submit(admin, "/admin/data/prerequisites/new", "/admin/data/prerequisites/new",
                                course_id=1, prereq_course_id=3, min_grade=60), "先修条件会形成循环")
        self.assertIsNone(self.value("SELECT * FROM CoursePrereq WHERE course_id=1 AND prereq_course_id=3"))
        self.expect(admin.get("/admin/statistics"), "GPA 分布")
        filtered = admin.get("/admin/data/curriculum?major_id=1&requirement_type=required&recommended_semester=3")
        self.expect(filtered, "共 1 条")
        table = filtered.get_data(as_text=True).split("<tbody>", 1)[1].split("</tbody>", 1)[0]
        self.assertIn("CS301", table)
        self.assertNotIn("CS101", table)
        with patch("webapp.admin.PAGE_SIZE", 1):
            self.expect(admin.get("/admin/data/curriculum?requirement_type=required"),
                        "page=2&amp;requirement_type=required")

    def test_student_course_grade_export_and_retake(self):
        learner, location = self.login("student01")
        self.assertEqual(location, "/student/courses")
        admin, _ = self.login("admin01")
        section = "/admin/data/sections/edit?section_id=1"
        self.expect(self.submit(admin, section, section, course_id=1, semester_id=2,
                                instructor_id=1, section_code="01", capacity=1, status="open"), "课程班已保存")
        catalog = "/student/courses"
        self.expect(learner.get(catalog), "课表")
        self.expect(learner.get(catalog + "?section=3"), "待满足的先修课程 CS101")
        self.assertEqual(learner.post("/student/courses/1/enroll").status_code, 400)
        self.assertEqual(learner.get("/admin/").status_code, 403)
        self.expect(self.submit(learner, "/student/courses/3/enroll", catalog), "CS101(60.00)")
        self.expect(self.submit(learner, "/student/courses/1/enroll", catalog), "选课成功")
        draft = learner.get("/student/schedule").get_data(as_text=True)
        self.assertIn("程序设计", draft)
        self.assertIn("无法生成正式课表", draft)
        self.assertNotIn('class="timetable"', draft)
        self.assertNotIn("导出 CSV", draft)
        self.expect(learner.get(catalog), "选课草稿")
        self.expect(learner.get("/student/schedule/export/2", follow_redirects=True), "无法导出课表")
        self.expect(self.submit(learner, "/student/courses/7/enroll", catalog), "选课成功")
        self.expect(learner.get("/student/schedule"), 'class="timetable"')
        download = learner.get("/student/schedule/export/2")
        self.expect(download, "CS101")
        self.assertIn("timetable.csv", download.headers["Content-Disposition"])
        self.expect(self.submit(learner, "/student/schedule/7/drop", "/student/schedule"), "已退课")

        teacher, _ = self.login("teacher01")
        teacher2, _ = self.login("teacher02")
        roster = "/instructor/sections/1"
        grade = roster + "/grades/1"
        self.assertEqual(teacher2.get(roster).status_code, 404)
        self.assertEqual(teacher2.post(grade, data={
            "csrf_token": self.token(teacher2, "/instructor/sections"), "score": 10,
        }).status_code, 404)
        page = teacher.get(roster).get_data(as_text=True)
        revision = REVISION.search(page).group(1)
        self.expect(self.submit(teacher, grade, roster, score="92.50", revision=revision), "成绩已保存")
        self.expect(self.submit(teacher, grade, roster, score="50", revision=revision), "成绩已被修改")
        learner2, _ = self.login("student02")
        self.expect(learner2.get(catalog + "?section=1"), "该课程班已满")
        self.expect(self.submit(learner2, "/student/courses/1/enroll", catalog), "课程班容量已满")
        self.expect(teacher.get("/instructor/sections"), "1 / 1<small>修读中 0 人")
        fresh_revision = REVISION.search(teacher.get(roster).get_data(as_text=True)).group(1)
        self.assertEqual(learner.post(grade, data={
            "csrf_token": self.token(learner, catalog), "score": 0, "revision": fresh_revision,
        }).status_code, 403)
        self.expect(learner.get("/student/transcript"), "92.50")
        self.expect(learner.get("/student/transcript/export"), "92.50")
        self.expect(learner.get("/student/transcript"), "4.00")
        self.expect(learner.get("/student/degree"), "未完成必修课")

        semester_form = "/admin/data/semesters/new"
        now = datetime.now().replace(microsecond=0)
        self.expect(self.submit(
            admin, semester_form, semester_form, academic_year="2026-2027", term=2,
            semester_name="自动化验收春季", start_date="2027-03-01", end_date="2027-07-01",
            registration_start=(now - timedelta(days=1)).isoformat(),
            registration_end=(now + timedelta(days=1)).isoformat(),
        ), "学期已保存")
        semester_id = self.value("SELECT semester_id FROM Semester WHERE semester_name=%s",
                                 "自动化验收春季")["semester_id"]
        sections = "/admin/data/sections/new"
        self.expect(self.submit(admin, sections, sections, course_id=1, semester_id=semester_id,
                                instructor_id=1, section_code="T01", capacity=2, status="open"), "课程班已保存")
        section_id = self.value("SELECT section_id FROM Section WHERE semester_id=%s", semester_id)["section_id"]
        meetings = "/admin/data/meetings/new"
        self.expect(self.submit(admin, meetings, meetings, section_id=section_id, slot_id=1,
                                classroom="T-101"), "排课已保存")
        self.expect(self.submit(learner, f"/student/courses/{section_id}/enroll", catalog), "重修需管理员审批")
        retakes = "/student/retakes"
        self.expect(self.submit(learner, retakes, retakes, target=f"1:{semester_id}",
                                note="复习专业基础"), "重修申请已提交")
        self.expect(self.submit(learner, retakes, retakes, target=f"1:{semester_id}"),
                    "已有待审或已批准的申请")
        request_id = self.value("SELECT request_id FROM ApprovalRequest WHERE course_id=1 AND request_type='retake'")["request_id"]
        self.expect(self.submit(admin, f"/admin/approvals/{request_id}", "/admin/approvals",
                                decision="approved"), "审批结果已保存")
        self.expect(self.submit(learner, f"/student/courses/{section_id}/enroll", catalog), "选课成功")

    def test_retake_demo_and_repeatable_seed(self):
        # 初始化时自动准备，旧演示库也可以重复执行该命令补齐数据。
        result = self.app.test_cli_runner().invoke(args=["seed-retake-demo"])
        self.assertEqual(result.exit_code, 0, result.output)
        demo = self.value("""
            SELECT c.course_id,sec.semester_id,sec.section_id
            FROM Course c JOIN Section sec USING (course_id)
            WHERE c.course_code='DEMO-RETAKE' AND sec.section_code='DEMO-R'
        """)
        count = self.value("SELECT COUNT(*) AS total FROM Semester WHERE semester_name='重修演示学期'")
        self.assertEqual(count["total"], 1)
        student, _ = self.login("student02")
        admin, _ = self.login("admin01")
        page = "/student/retakes"
        self.expect(student.get(page), "DEMO-RETAKE · 重修演示课程 / 重修演示学期")
        value = f'{demo["course_id"]}:{demo["semester_id"]}'
        self.expect(self.submit(student, page, page, target=value), "重修申请已提交")
        request_id = self.value("SELECT request_id FROM ApprovalRequest WHERE course_id=%s", demo["course_id"])["request_id"]
        self.expect(self.submit(admin, f"/admin/approvals/{request_id}", "/admin/approvals",
                                decision="approved"), "审批结果已保存")
        self.expect(self.submit(student, f'/student/courses/{demo["section_id"]}/enroll', "/student/courses"),
                    "选课成功")

    def test_registration_approval_and_profile_permissions(self):
        visitor = self.app.test_client()
        self.assertEqual(visitor.get("/student/courses").status_code, 302)
        register = "/register/instructor"
        self.expect(self.submit(visitor, register, register, username="new_teacher", password=PASSWORD,
                                name="新教师", department_id=1), "申请已提交")
        teacher, location = self.login("new_teacher")
        self.assertEqual(location, "/approval-status")
        self.assertEqual(teacher.get("/instructor/sections").location, "/approval-status")
        admin, _ = self.login("admin01")
        request_id = self.value("""
            SELECT r.request_id FROM ApprovalRequest r JOIN Account a
            ON a.account_id=r.applicant_account_id WHERE a.username=%s
        """, "new_teacher")["request_id"]
        self.expect(self.submit(admin, f"/admin/approvals/{request_id}", "/admin/approvals",
                                decision="approved", note="审核通过"), "审批结果已保存")
        self.expect(teacher.get("/instructor/sections"), "我的课程班")
        self.expect(self.submit(teacher, "/profile", "/profile", name="新教师已更新", gender="",
                                contact_info="teacher@example.test", department_id=99999), "资料已保存")
        row = self.value("""
            SELECT i.department_id FROM Instructor i JOIN Account a USING (account_id)
            WHERE a.username=%s
        """, "new_teacher")
        self.assertEqual(row["department_id"], 1)

        register = "/register/student"
        student = self.app.test_client()
        self.expect(self.submit(student, register, register, username="new_student", password=PASSWORD,
                                name="新学生", student_number="TESTNEW", major_id=1), "注册成功")
        learner, _ = self.login("new_student")
        self.expect(self.submit(learner, "/profile", "/profile", contact_info="student@example.test",
                                name="不可修改的姓名"), "资料已保存")
        self.expect(learner.get("/profile"), "新学生")
        token = self.token(learner, "/profile")
        self.assertEqual(learner.post("/logout", data={"csrf_token": token}).status_code, 302)
        self.assertEqual(learner.get("/student/transcript").status_code, 302)
