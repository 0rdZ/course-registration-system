"""Whitelist of fields editable by academic administrators."""

from dataclasses import dataclass
from datetime import datetime, timedelta

from . import COURSE_TYPES, STATUS, fields
from .db import first, query

DEPARTMENTS = "SELECT department_id,department_name FROM Department ORDER BY department_name"
MAJORS = "SELECT major_id,major_name FROM Major ORDER BY major_name"
COURSES = "SELECT course_id,CONCAT(course_code, ' · ', course_name) FROM Course ORDER BY course_code"
SEMESTERS = "SELECT semester_id,semester_name FROM Semester ORDER BY start_date DESC"
INSTRUCTORS = "SELECT instructor_id,name FROM Instructor ORDER BY name"
SECTIONS = """
    SELECT s.section_id,CONCAT(se.semester_name,' · ',c.course_name,' · ',s.section_code,'班')
    FROM Section s JOIN Course c USING (course_id) JOIN Semester se USING (semester_id)
    ORDER BY se.start_date DESC,c.course_code,s.section_code
"""
SLOTS = """
    SELECT slot_id,CONCAT('星期',day_of_week,' · 第',period_no,'节')
    FROM TimeSlot ORDER BY day_of_week,period_no
"""


@dataclass(frozen=True)
class Field:
    name: str
    label: str
    kind: str = "text"
    length: int = 100
    required: bool = True
    bounds: tuple = (1, 2147483647)
    digits: int = 2
    choices: tuple = ()
    source: str = ""
    default: object = None

    def options(self):
        if self.source:
            return [(str(key), label) for key, label in (row.values() for row in query(self.source))]
        return [(str(key), STATUS.get(key, key)) for key in self.choices]

    def parse(self, raw):
        if self.kind == "select":
            if self.source:
                return fields.integer(raw, self.label)
            if not raw and not self.required:
                return None
            return fields.choice(raw, self.label, tuple(str(item) for item in self.choices))
        if self.kind == "int":
            return fields.integer(raw, self.label, *self.bounds)
        if self.kind == "decimal":
            return fields.decimal(raw, self.label, *self.bounds, digits=self.digits)
        if self.kind in ("date", "datetime-local", "time"):
            return fields.temporal(raw, self.label, self.kind, required=self.required)
        if self.kind == "checkbox":
            return raw == "1"
        return fields.text(raw, self.label, self.length, required=self.required)

    def form_value(self, value):
        if value is None:
            return ""
        if isinstance(value, datetime):
            return value.isoformat(timespec="seconds")
        if isinstance(value, timedelta):
            seconds = int(value.total_seconds())
            return f"{seconds // 3600:02d}:{seconds // 60 % 60:02d}:{seconds % 60:02d}"
        return str(value)


@dataclass(frozen=True)
class Entity:
    table: str
    label: str
    keys: tuple
    fields: tuple
    details: tuple = ()

    def key_values(self, args):
        by_name = {field.name: field for field in self.fields}
        return tuple(by_name[name].parse(args.get(name)) if name in by_name
                     else fields.integer(args.get(name), "编号")
                     for name in self.keys)

    def find(self, keys, lock=False):
        where = " AND ".join(f"`{key}`=%s" for key in self.keys)
        return first(f"SELECT * FROM `{self.table}` WHERE {where}" + (" FOR UPDATE" if lock else ""), keys)


def reference(name, label, source):
    return Field(name, label, "select", source=source)


def choices(name, label, options, default=None, required=True):
    return Field(name, label, "select", choices=options, default=default, required=required)


def status(options):
    return choices("status", "状态", options, default=options[0])


NAME = Field("name", "姓名", length=50)
GENDER = choices("gender", "性别", ("M", "F"), required=False)
CONTACT = Field("contact_info", "联系方式", length=100, required=False)
COURSE_TYPE = choices("course_type", "课程类别", COURSE_TYPES)
COURSE = reference("course_id", "课程", COURSES)
DEPARTMENT = reference("department_id", "院系", DEPARTMENTS)
MAJOR = reference("major_id", "专业", MAJORS)

ENTITIES = {
    "departments": Entity("Department", "院系", ("department_id",), (
        Field("department_name", "院系名称"),
    )),
    "majors": Entity("Major", "专业", ("major_id",), (
        Field("major_name", "专业名称"), DEPARTMENT,
        Field("total_min_credits", "毕业最低学分", "decimal", bounds=(0.1, 9999.9), digits=1, default=160),
    )),
    "courses": Entity("Course", "课程", ("course_id",), (
        Field("course_code", "课程代码", length=20), Field("course_name", "课程名称"),
        Field("credits", "学分", "decimal", bounds=(0.1, 10), digits=1), DEPARTMENT, COURSE_TYPE,
        Field("is_active", "启用", "checkbox", default=True),
    )),
    "semesters": Entity("Semester", "学期", ("semester_id",), (
        Field("academic_year", "学年（例如 2026-2027）", length=9),
        Field("term", "学期编号（1 秋季，2 春季）", "int", bounds=(1, 2)),
        Field("semester_name", "学期名称", length=50),
        Field("start_date", "开始日期", "date"), Field("end_date", "结束日期", "date"),
        Field("registration_start", "选课开始", "datetime-local"),
        Field("registration_end", "选课结束", "datetime-local"),
        Field("is_current", "设为当前学期", "checkbox", default=False),
    )),
    "students": Entity("Student", "学生学籍", ("student_id",), (
        Field("student_number", "学号", length=20), NAME, GENDER,
        Field("date_of_birth", "出生日期", "date", required=False), CONTACT, MAJOR,
        status(("active", "leave", "graduated", "withdrawn")),
    ), (("account_id", "关联账号"),)),
    "instructors": Entity("Instructor", "教师档案", ("instructor_id",), (
        NAME, GENDER, CONTACT, DEPARTMENT, status(("active", "inactive", "pending")),
    ), (("account_id", "关联账号"),)),
    "sections": Entity("Section", "课程班", ("section_id",), (
        COURSE, reference("semester_id", "学期", SEMESTERS), reference("instructor_id", "教师", INSTRUCTORS),
        Field("section_code", "班号", length=10), Field("capacity", "最大容量", "int", default=30),
        status(("draft", "open", "closed", "cancelled")),
    ), (("occupied", "占用人数"),)),
    "slots": Entity("TimeSlot", "节次", ("slot_id",), (
        Field("day_of_week", "星期（1–7）", "int", bounds=(1, 7)),
        Field("period_no", "节次", "int", bounds=(1, 13)),
        Field("start_time", "开始时间", "time"), Field("end_time", "结束时间", "time"),
    )),
    "meetings": Entity("SectionMeeting", "排课", ("section_id", "slot_id"), (
        reference("section_id", "课程班", SECTIONS), reference("slot_id", "节次", SLOTS),
        Field("classroom", "教室", length=50, required=False),
    )),
    "prerequisites": Entity("CoursePrereq", "先修条件", ("course_id", "prereq_course_id"), (
        COURSE, reference("prereq_course_id", "先修课程", COURSES),
        Field("min_grade", "最低成绩", "decimal", bounds=(0, 100), default=60),
    )),
    "curriculum": Entity("CurriculumCourse", "培养方案", ("major_id", "course_id"), (
        MAJOR, COURSE, choices("requirement_type", "修读要求", ("required", "elective"), default="required"),
        Field("recommended_semester", "建议修读学期", "int", bounds=(1, 8)),
    )),
    "degree": Entity("DegreeRequirement", "学位学分", ("major_id", "course_type"), (
        MAJOR, COURSE_TYPE, Field("min_credits", "最低学分", "decimal", bounds=(0, 9999.9), digits=1),
    )),
}

LIST_FILTERS = {
    "majors": ("department_id",),
    "courses": ("department_id", "course_type", "is_active"),
    "semesters": ("term", "is_current"),
    "students": ("major_id", "status"),
    "instructors": ("department_id", "status"),
    "sections": ("semester_id", "course_id", "instructor_id", "status"),
    "slots": ("day_of_week",),
    "meetings": ("section_id", "slot_id"),
    "prerequisites": ("course_id", "prereq_course_id"),
    "curriculum": ("major_id", "course_id", "requirement_type", "recommended_semester"),
    "degree": ("major_id", "course_type"),
}

LIST_CHOICES = {
    "is_active": {"1": "已启用", "0": "已停用"},
    "is_current": {"1": "当前学期", "0": "其他学期"},
    "term": {"1": "秋季", "2": "春季"},
    "day_of_week": {str(i): f"周{day}" for i, day in enumerate("一二三四五六日", 1)},
    "recommended_semester": {str(i): f"第 {i} 学期" for i in range(1, 9)},
}
