-- 90-seed.sql
-- 作用：准备学生、课程、排课等测试数据

USE course_reg;

-- 院系
INSERT INTO Department (
    department_id, department_name
)
VALUES
(1, '计算机学院');

-- 专业
INSERT INTO Major (
    major_id, major_name, department_id, total_min_credits
)
VALUES
(1, '计算机科学与技术', 1, 160);

-- 学期
INSERT INTO Semester (
    semester_id,
    academic_year,
    term,
    semester_name,
    start_date,
    end_date,
    registration_start,
    registration_end,
    is_current
)
VALUES (
    1,
    '2025-2026' ,
    2,
    '2025-2026学年春季学期',
    '2026-03-02',
    '2026-07-10',
    '2026-02-01 00:00:00',
    '2026-02-28 23:59:59',
    FALSE
),
(
    2,
    '2026-2027',
    1,
    '2026-2027学年秋季学期',
    '2026-09-01',
    '2027-01-15',
    DATE_SUB(NOW(), INTERVAL 1 DAY),
    DATE_ADD(NOW(), INTERVAL 7 DAY),
    TRUE
);

-- 上课时间段
INSERT INTO TimeSlot (
    slot_id, day_of_week, period_no, start_time, end_time
)
VALUES 
(1, 1, 1, '08:00:00', '08:45:00'),
(2, 1, 2, '08:55:00', '09:40:00'),
(3, 2, 1, '08:00:00', '08:45:00');

-- 成绩等级与绩点
INSERT INTO GradeScale (
    letter_grade, min_score, max_score, grade_point
)
VALUES 
('A', 90, 100, 4.0),
('B', 80, 89.99, 3.0),
('C', 70, 79.99, 2.0),
('D', 60, 69.99, 1.0),
('F', 0, 59.99, 0.0);

-- 课程
INSERT INTO Course (
    course_id, course_code, course_name, credits, department_id, course_type, is_active
)
VALUES 
(1, 'CS101', '程序设计', 4.0, 1, '专业必修课', TRUE),
(2, 'CS201', '数据结构', 3.0, 1, '专业必修课', TRUE),
(3, 'CS301', '数据库', 3.0, 1, '专业必修课', TRUE);

-- 账号
INSERT INTO Account (
    account_id, username, password_hash, role, status
)
VALUES
(1, 'admin01', 'TEST_ONLY_NOT_A_REAL_HASH', 'admin', 'active'),
(2, 'student01', 'TEST_ONLY_NOT_A_REAL_HASH', 'student', 'active'),
(3, 'student02', 'TEST_ONLY_NOT_A_REAL_HASH', 'student', 'active'),
(4, 'teacher01', 'TEST_ONLY_NOT_A_REAL_HASH', 'instructor', 'active'),
(5, 'teacher02', 'TEST_ONLY_NOT_A_REAL_HASH', 'instructor', 'active');

-- 教师档案
INSERT INTO Instructor (
    instructor_id, name, gender, department_id, status, account_id
)
VALUES
(1, '测试教师甲', 'M', 1, 'active', 4),
(2, '测试教师乙', 'F', 1, 'active', 5);

-- 学生档案
INSERT INTO Student (
    student_id, student_number, name, gender, major_id, status, account_id
)
VALUES
(1, 'TEST001', '测试学生甲', 'M', 1, 'active', 2),
(2, 'TEST002', '测试学生乙', 'F', 1, 'active', 3);

-- 课程班
INSERT INTO Section (
    section_id, course_id, semester_id, instructor_id, section_code, capacity, status
)
VALUES
(1, 1, 2, 1, '01', 2, 'open'),
(2, 2, 2, 1, '01', 1, 'open'),
(3, 3, 2, 2, '01', 2, 'open');

-- 排课表
INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
(1, 1, 'A101'), (2, 2, 'A102'), (3, 3, 'A103');

-- 数据库第二班：用于学生时间冲突测试
INSERT INTO Section (
    section_id, course_id, semester_id,
    instructor_id, section_code, capacity, status
)
VALUES
    (4, 3, 2, 2, '02', 2, 'open');

INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (4, 1, 'A104');

-- 数据库要求先通过程序设计，最低 60 分
INSERT INTO CoursePrereq (
    course_id, prereq_course_id, min_grade
)
VALUES
    (3, 1, 60);

-- 历史学期的程序设计班
INSERT INTO Section (
    section_id, course_id, semester_id,
    instructor_id, section_code, capacity, status
)
VALUES
    (5, 1, 1, 1, '01', 2, 'closed');

-- 历史排课：不同学期使用相同时间段，不构成冲突
INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (5, 1, 'A101');

-- 状态测试专用班：教师乙，周一第 2 节
INSERT INTO Section (
    section_id, course_id, semester_id,
    instructor_id, section_code, capacity, status
)
VALUES
    (6, 2, 2, 2, '02', 2, 'closed');

INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (6, 2, 'A106');

-- 学分上限测试课程
INSERT INTO Course (
    course_id, course_code, course_name, credits,
    department_id, course_type, is_active
)
VALUES
    (4, 'CREDIT01', '学分测试课程一', 10, 1, '专业选修课', TRUE),
    (5, 'CREDIT02', '学分测试课程二', 10, 1, '专业选修课', TRUE),
    (6, 'CREDIT03', '学分测试课程三', 10, 1, '专业选修课', TRUE);

-- 新增周三的三个时间段
INSERT INTO TimeSlot (
    slot_id, day_of_week, period_no, start_time, end_time
)
VALUES
    (4, 3, 1, '08:00:00', '08:45:00'),
    (5, 3, 2, '08:55:00', '09:40:00'),
    (6, 3, 3, '10:00:00', '10:45:00');

-- 当前学期的三个课程班
INSERT INTO Section (
    section_id, course_id, semester_id,
    instructor_id, section_code, capacity, status
)
VALUES
    (7, 4, 2, 1, '01', 2, 'open'),
    (8, 5, 2, 2, '01', 2, 'open'),
    (9, 6, 2, 1, '01', 2, 'open');

INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (7, 4, 'A107'),
    (8, 5, 'A108'),
    (9, 6, 'A109');

-- 超学分测试课程
INSERT INTO Course (
    course_id, course_code, course_name, credits,
    department_id, course_type, is_active
)
VALUES
    (7, 'CREDIT04', '超学分测试课程', 1, 1, '专业选修课', TRUE);

-- 周三第 4 节，与已有课程不冲突
INSERT INTO TimeSlot (
    slot_id, day_of_week, period_no, start_time, end_time
)
VALUES
    (7, 3, 4, '10:55:00', '11:40:00');

INSERT INTO Section (
    section_id, course_id, semester_id,
    instructor_id, section_code, capacity, status
)
VALUES
    (10, 7, 2, 2, '01', 2, 'open');

INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (10, 7, 'A110');

-- 专业 1 的必修课程
INSERT INTO CurriculumCourse (
    major_id, course_id, requirement_type, recommended_semester
)
VALUES
    (1, 1, 'required', 1),
    (1, 2, 'required', 2),
    (1, 3, 'required', 3);

-- 暂时配置两个课程类别，用于小规模测试
INSERT INTO DegreeRequirement (
    major_id, course_type, min_credits
)
VALUES
    (1, '专业必修课', 12),
    (1, '专业选修课', 6);
