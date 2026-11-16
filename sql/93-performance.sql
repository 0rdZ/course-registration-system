-- 93-performance.sql
-- 在 92-bulk-seed.sql 生成的独立测试库中执行，将选课记录扩充至 5 万条并观察查询计划。
USE course_reg;

DELIMITER $$

CREATE PROCEDURE test_assert_enrollment_count(IN p_expected INT)
BEGIN
    DECLARE v_actual INT;
    DECLARE v_message VARCHAR(128);

    SELECT COUNT(*) INTO v_actual FROM Enrollment;
    IF v_actual <> p_expected THEN
        SET v_message = CONCAT('性能测试数据应有 ', p_expected, ' 条选课记录，实际为 ', v_actual);
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_message;
    END IF;
END$$

DELIMITER ;

CALL test_assert_enrollment_count(3000);

-- 固定的复制顺序保留原有成绩和学生选课分布，课堂容量随数据量扩充。
CREATE TEMPORARY TABLE test_copy_numbers (copy_no INT PRIMARY KEY);
INSERT INTO test_copy_numbers (copy_no)
VALUES (1), (2), (3), (4), (5), (6), (7), (8), (9), (10), (11), (12), (13), (14), (15), (16);

INSERT INTO Student (student_id, student_number, name, major_id, status)
SELECT copies.copy_no * 200 + s.student_id,
       CONCAT('PERF', LPAD(copies.copy_no * 200 + s.student_id, 5, '0')),
       CONCAT('性能测试学生', copies.copy_no * 200 + s.student_id),
       s.major_id, s.status
FROM Student s CROSS JOIN test_copy_numbers copies
WHERE s.student_id BETWEEN 1 AND 200
ORDER BY copies.copy_no, s.student_id;

UPDATE Section SET capacity = capacity * 17 ORDER BY section_id;

INSERT INTO Enrollment (
    student_id, section_id, status, final_grade, letter_grade, grade_point,
    attempt_no, enrolled_at, dropped_at, graded_at
)
SELECT copies.copy_no * 200 + e.student_id, e.section_id, e.status, e.final_grade, e.letter_grade,
       e.grade_point, e.attempt_no, e.enrolled_at, e.dropped_at, e.graded_at
FROM Enrollment e CROSS JOIN test_copy_numbers copies
WHERE e.student_id BETWEEN 1 AND 200
ORDER BY copies.copy_no, e.enrollment_id
LIMIT 47000;

DROP TEMPORARY TABLE test_copy_numbers;
CALL test_assert_enrollment_count(50000);
DROP PROCEDURE test_assert_enrollment_count;
SELECT '性能数据验证通过，共 50000 条选课记录' AS result;

ANALYZE TABLE Enrollment;

SELECT '性能查询：按学生和选课状态检索' AS result;
EXPLAIN ANALYZE
SELECT COUNT(*) FROM Enrollment WHERE student_id = 3 AND status = 'enrolling';

SELECT '性能查询：统计课程班已选人数' AS result;
EXPLAIN ANALYZE
SELECT COUNT(*) FROM Enrollment WHERE section_id = 25 AND status = 'enrolling';
