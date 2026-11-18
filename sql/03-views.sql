-- 03-views.sql
-- 创建常用查询视图

USE course_reg;

-- 学生成绩单视图
CREATE OR REPLACE VIEW vw_student_transcript AS
SELECT
    s.student_id,
    s.student_number,
    s.name AS student_name,
    m.major_name,
    sem.semester_name,
    c.course_code,
    c.course_name,
    c.credits,
    c.course_type,
    sec.section_code,
    i.name AS instructor_name,
    e.final_grade,
    e.letter_grade,
    e.grade_point,
    e.status,
    e.attempt_no
FROM Student s
JOIN Enrollment e ON s.student_id = e.student_id
JOIN Section sec ON e.section_id = sec.section_id
JOIN Course c ON sec.course_id = c.course_id
JOIN Semester sem ON sec.semester_id = sem.semester_id
JOIN Instructor i ON sec.instructor_id = i.instructor_id
JOIN Major m ON s.major_id = m.major_id;

-- 学生已修课程视图
CREATE OR REPLACE VIEW vw_student_completed_courses AS
SELECT
    ranked.student_id,
    ranked.student_name,
    ranked.course_id,
    ranked.course_code,
    ranked.course_name,
    ranked.credits,
    ranked.semester_name,
    ranked.final_grade,
    ranked.letter_grade,
    ranked.grade_point,
    ranked.attempt_no,
    ranked.status,
    -- 重修标记
    CASE
        WHEN ranked.has_passed = 1 THEN '已通过'
        ELSE '需要重修'
    END AS retake_flag
FROM (
    SELECT
        s.student_id,
        s.name AS student_name,
        c.course_id,
        c.course_code,
        c.course_name,
        c.credits,
        sem.semester_name,
        e.final_grade,
        e.letter_grade,
        e.grade_point,
        e.attempt_no,
        e.status,
        -- 只要一条记录通过，则该门课程通过
        MAX(CASE WHEN e.status = 'passed' THEN 1 ELSE 0 END)
            OVER (PARTITION BY e.student_id, sec.course_id) AS has_passed,
        -- 按绩点、成绩、id 给课程记录编号，每门课程只取第一条
        ROW_NUMBER() OVER (
            PARTITION BY e.student_id, sec.course_id
            ORDER BY e.grade_point DESC, e.final_grade DESC, e.enrollment_id DESC
        ) AS rn
    FROM Student s
    JOIN Enrollment e ON s.student_id = e.student_id
    JOIN Section sec ON e.section_id = sec.section_id
    JOIN Course c ON sec.course_id = c.course_id
    JOIN Semester sem ON sec.semester_id = sem.semester_id
    WHERE e.status IN ('passed', 'failed')
) AS ranked
WHERE ranked.rn = 1;

-- 当前课表视图
CREATE OR REPLACE VIEW vw_current_schedule AS
SELECT
    s.student_id,
    sem.semester_id,
    sem.semester_name,
    c.course_code,
    c.course_name,
    c.credits,
    sec.section_id,
    sec.section_code,
    i.name AS instructor_name,
    ts.day_of_week,
    ts.period_no,
    ts.start_time,
    ts.end_time,
    sm.classroom
FROM Student s
JOIN Enrollment e ON s.student_id = e.student_id AND e.status = 'enrolling'
JOIN Section sec ON e.section_id = sec.section_id
JOIN SectionMeeting sm ON sec.section_id = sm.section_id
JOIN TimeSlot ts ON sm.slot_id = ts.slot_id
JOIN Course c ON sec.course_id = c.course_id
JOIN Semester sem ON sec.semester_id = sem.semester_id
JOIN Instructor i ON sec.instructor_id = i.instructor_id;

-- 学生 GPA 视图
CREATE OR REPLACE VIEW vw_student_gpa AS
SELECT
    ranked.student_id,
    SUM(ranked.credits) AS credits_counted,
    SUM(CASE WHEN ranked.status = 'passed' THEN ranked.credits ELSE 0 END) AS credits_earned,
    ROUND(
        SUM(ranked.grade_point * ranked.credits) / NULLIF(SUM(ranked.credits), 0),
        2
    ) AS gpa
FROM (
    SELECT
        e.student_id,
        sec.course_id,
        c.credits,
        e.grade_point, 
        e.status,
        ROW_NUMBER() OVER (
            PARTITION BY e.student_id, sec.course_id
            ORDER BY e.grade_point DESC, e.final_grade DESC, e.enrollment_id DESC
        ) AS rn
    FROM Enrollment e
    JOIN Section sec ON e.section_id = sec.section_id
    JOIN Course c ON sec.course_id = c.course_id
    WHERE e.status IN ('passed', 'failed') AND e.grade_point IS NOT NULL
) AS ranked
WHERE ranked.rn = 1
GROUP BY ranked.student_id;

-- 学位进度视图
CREATE OR REPLACE VIEW vw_degree_progress AS
SELECT
    s.student_id,
    s.major_id,
    m.major_name,
    dr.course_type,
    dr.min_credits AS required_credits,
    COALESCE(SUM(CASE WHEN ranked.rn = 1 AND ranked.status = 'passed' 
                        THEN ranked.credits ELSE 0 END), 0) AS earned_credits,
    GREATEST(
        dr.min_credits - COALESCE(SUM(CASE WHEN ranked.rn = 1 AND ranked.status = 'passed'
                                            THEN ranked.credits ELSE 0 END), 0),
        0
    ) AS remaining_credits
FROM Student s
JOIN Major m ON s.major_id = m.major_id
JOIN DegreeRequirement dr ON dr.major_id = m.major_id
LEFT JOIN (
    SELECT
        e.student_id,
        sec.section_id,
        c.credits,
        c.course_type,
        e.status,
        ROW_NUMBER() OVER (
            PARTITION BY e.student_id, sec.course_id
            ORDER BY e.grade_point DESC, e.final_grade DESC, e.enrollment_id DESC
        ) AS rn
    FROM Enrollment e
    JOIN Section sec ON e.section_id = sec.section_id
    JOIN Course c ON sec.course_id = c.course_id
    WHERE e.status IN ('passed', 'failed')
)   AS ranked
    ON ranked.student_id = s.student_id
    AND ranked.course_type = dr.course_type
    AND ranked.rn = 1
GROUP BY s.student_id, s.major_id, m.major_name, dr.course_type, dr.min_credits; 

-- 未完成必修课视图
CREATE OR REPLACE VIEW vw_missing_required_courses AS
SELECT
    s.student_id,
    s.student_number,
    s.name AS student_name,
    c.course_id,
    c.course_code,
    c.course_name,
    cc.recommended_semester
FROM Student s
JOIN CurriculumCourse cc ON s.major_id = cc.major_id AND cc.requirement_type = 'required'
JOIN Course c ON cc.course_id = c.course_id
WHERE NOT EXISTS (
    SELECT 1
    FROM Enrollment e
    JOIN Section sec ON e.section_id = sec.section_id
    WHERE e.student_id = s.student_id
        AND sec.course_id = c.course_id
        AND e.status = 'passed' 
);

-- 课程先修要求视图
CREATE OR REPLACE VIEW vw_course_prereq AS
SELECT
    c.course_id,
    c.course_code,
    c.course_name,
    pc.course_id AS prereq_course_id,
    pc.course_code AS prereq_course_code,
    pc.course_name AS prereq_course_name,
    cp.min_grade
FROM CoursePrereq cp
JOIN Course c ON cp.course_id = c.course_id
JOIN Course pc ON cp.prereq_course_id = pc.course_id;

-- 课程通过率视图
CREATE OR REPLACE VIEW vw_course_pass_rate AS
SELECT
    c.course_code,
    c.course_name,
    sem.semester_name,
    COUNT(*) AS total_students,
    SUM(CASE WHEN e.status = 'passed' THEN 1 ELSE 0 END) AS passed_students,
    ROUND(
        SUM(CASE WHEN e.status = 'passed' THEN 1 ELSE 0 END) / COUNT(*),
        4
    ) AS pass_rate
FROM Course c
JOIN Section sec ON c.course_id = sec.course_id
JOIN Semester sem ON sec.semester_id = sem.semester_id
JOIN Enrollment e ON sec.section_id = e.section_id
WHERE e.status IN ('passed', 'failed')
GROUP BY c.course_code, c.course_name, sem.semester_name, sem.semester_id;

-- GPA 分布视图
CREATE OR REPLACE VIEW vw_gpa_distribution AS
SELECT
    CASE
        WHEN gpa < 1 THEN '0.0-0.99'
        WHEN gpa < 2 THEN '1.0-1.99'
        WHEN gpa < 3 THEN '2.0-2.99'
        ELSE '3.0-4.0'
    END AS gpa_bucket,
    COUNT(*) AS student_count
FROM vw_student_gpa
GROUP BY gpa_bucket;

-- 课程班容量视图
CREATE OR REPLACE VIEW vw_section_capacity AS
SELECT
    sec.section_id,
    c.course_code,
    c.course_name,
    sem.semester_name,
    sec.section_code,
    sec.capacity,
    COUNT(e.enrollment_id) AS enrolled_count,
    sec.capacity - COUNT(e.enrollment_id) AS available_seats
FROM Section sec
JOIN Course c ON sec.course_id = c.course_id
JOIN Semester sem ON sec.semester_id = sem.semester_id
LEFT JOIN Enrollment e 
    ON e.section_id = sec.section_id
    AND e.status IN ('enrolling', 'passed', 'failed')
GROUP BY sec.section_id, c.course_code, c.course_name, sem.semester_name, sec.section_code, sec.capacity;


