-- 04-functions.sql
-- 业务查询函数

USE course_reg;

-- 成绩转等级函数
DROP FUNCTION IF EXISTS fn_letter_grade;

DELIMITER $$

CREATE FUNCTION fn_letter_grade(p_score DECIMAL(5,2))
RETURNS VARCHAR(2)
READS SQL DATA
BEGIN
    DECLARE v_letter VARCHAR(2);
    
    SELECT gs.letter_grade
    INTO v_letter
    FROM GradeScale gs
    WHERE p_score BETWEEN gs.min_score AND gs.max_score
    LIMIT 1;

    RETURN v_letter;
END$$

DELIMITER ;

-- 成绩转绩点函数
DROP FUNCTION IF EXISTS fn_grade_point;

DELIMITER $$

CREATE FUNCTION fn_grade_point(p_score DECIMAL(5,2))
RETURNS DECIMAL(3,2)
READS SQL DATA
BEGIN
    DECLARE v_point DECIMAL(3,2);

    SELECT gs.grade_point
    INTO v_point
    FROM GradeScale gs
    WHERE p_score BETWEEN gs.min_score AND gs.max_score
    LIMIT 1;

    RETURN v_point;
END$$

DELIMITER ;

-- 先修课程校验函数
DROP FUNCTION IF EXISTS fn_check_prereq;

DELIMITER $$

CREATE FUNCTION fn_check_prereq(p_student_id INT, p_course_id INT)
RETURNS VARCHAR(128)
READS SQL DATA
BEGIN
    DECLARE v_missing VARCHAR(128);

    SELECT GROUP_CONCAT(
        CONCAT(c.course_code, '(', cp.min_grade, ')')
        ORDER BY c.course_code SEPARATOR ','
    )
    INTO v_missing
    FROM CoursePrereq cp
    JOIN Course c ON cp.prereq_course_id = c.course_id
    WHERE cp.course_id = p_course_id
    AND NOT EXISTS (
        SELECT 1
        From Enrollment e
        JOIN Section sec ON e.section_id = sec.section_id
        WHERE e.student_id = p_student_id
        AND sec.course_id = cp.prereq_course_id
        AND e.status = 'passed'
        AND e.final_grade >= cp.min_grade
    );

    RETURN COALESCE(v_missing, 'OK');
END$$

DELIMITER ;

-- 学期计划学分
DROP FUNCTION IF EXISTS fn_planned_credits;

DELIMITER $$

CREATE FUNCTION fn_planned_credits(p_student_id INT, p_semester_id INT)
RETURNS DECIMAL(5,1)
READS SQL DATA
BEGIN
    DECLARE v_credits DECIMAL(5,1);

    SELECT COALESCE(SUM(c.credits), 0)
    INTO v_credits
    FROM Enrollment e
    JOIN Section sec ON e.section_id = sec.section_id
    JOIN Course c ON sec.course_id = c.course_id
    WHERE e.student_id = p_student_id
    AND sec.semester_id = p_semester_id
    AND e.status = 'enrolling';

    RETURN v_credits;
END$$

DELIMITER ;

-- GPA 计算函数
DROP FUNCTION IF EXISTS fn_calculate_gpa;

DELIMITER $$

CREATE FUNCTION fn_calculate_gpa(p_student_id INT)
RETURNS DECIMAL(3,2)
READS SQL DATA
BEGIN
    DECLARE v_gpa DECIMAL(3,2);

    SELECT gpa
    INTO v_gpa
    FROM vw_student_gpa
    WHERE student_id = p_student_id;

    RETURN COALESCE(v_gpa, 0);
END$$

DELIMITER ;
