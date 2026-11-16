-- 92-bulk-seed.sql
-- 作用：批量扩充测试数据
-- 执行前需在独立测试库执行 00～06 和 90-seed.sql，选课窗口须处于开放状态。

USE course_reg;

DROP PROCEDURE IF EXISTS sp_seed_bulk_students;

-- 扩充学生数据
DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_students()
BEGIN
    DECLARE v_i INT DEFAULT 3;

    -- 异常处理 
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    WHILE v_i <= 200 DO

        -- 创建学生账户
        INSERT INTO Account (
            account_id, username, password_hash, role, status
        )
        VALUES (
            1000 + v_i,
            CONCAT('student', LPAD(v_i, 3, '0')),
            'TEST_ONLY_NOT_A_REAL_HASH',
            'student',
            'active'
        );

        -- 创建学生档案
        INSERT INTO Student (
            student_id, student_number, name, major_id, status, account_id
        )
        VALUES (
            v_i,
            CONCAT('TEST', LPAD(v_i, 3, '0')),
            CONCAT('测试学生', LPAD(v_i, 3, '0')),
            1,
            'active',
            1000 + v_i
        );

        SET v_i = v_i + 1;

    END WHILE;

    COMMIT;
END$$

DELIMITER ;

CALL sp_seed_bulk_students();

-- 检查是否创建成功
SELECT
    s.student_id,
    s.student_number,
    s.account_id,
    a.username
FROM Student s
JOIN Account a ON a.account_id = s.account_id
WHERE s.student_id BETWEEN 3 AND 200
ORDER BY s.student_id;

-- 检查学生数量和账户数量
SELECT
    (SELECT COUNT(*) FROM Student) AS students,
    (SELECT COUNT(*) FROM Account) AS accounts;

-- 扩充教师数据
DROP PROCEDURE IF EXISTS sp_seed_bulk_teachers;

DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_teachers()
BEGIN
    DECLARE v_i INT DEFAULT 3;

    -- 异常处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    -- 事务
    START TRANSACTION;

    WHILE v_i <= 30 DO
        -- 插入老师账户
        INSERT INTO Account (
            account_id, username, password_hash, role, status
        )
        VALUES (
            2000 + v_i,
            CONCAT('teacher', LPAD(v_i, 2, '0')),
            'TEST_ONLY_NOT_A_REAL_HASH',
            'instructor',
            'active'
        );
        -- 插入教师档案
        INSERT INTO Instructor (
            instructor_id, name, department_id, status, account_id
        )
        VALUES ( 
            v_i,
            CONCAT('测试教师', LPAD(v_i, 2, '0')),
            1,
            'active',
            2000 + v_i
        );
        -- 编号自增
        SET v_i = v_i + 1;
    END WHILE;

    COMMIT;
END$$

DELIMITER ;

-- 执行教师数据扩充
CALL sp_seed_bulk_teachers();

-- 检查教师与账号的对应关系
SELECT
    i.instructor_id,
    i.name,
    i.account_id,
    a.username,
    a.role
FROM Instructor i
JOIN Account a ON a.account_id = i.account_id
WHERE i.instructor_id BETWEEN 3 AND 30
ORDER BY i.instructor_id;

-- 检查总数量
SELECT
    (SELECT COUNT(*) FROM Student) AS students,
    (SELECT COUNT(*) FROM Instructor) AS instructors,
    (SELECT COUNT(*) FROM Account) AS accounts;

-- 扩充课程数据
DROP PROCEDURE IF EXISTS sp_seed_bulk_courses;

DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_courses()
BEGIN
    DECLARE v_i INT DEFAULT 8;

    -- 异常处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    -- 事务
    START TRANSACTION;

    WHILE v_i <= 40 DO
        -- 插入课程
        INSERT INTO Course (
            course_id, course_code, course_name, credits, department_id, course_type, is_active
        )
        VALUES (
            v_i,
            CONCAT('BULK', LPAD(v_i, 3, '0')),
            CONCAT('批量测试课程', LPAD(v_i, 3, '0')),
            2.0 + MOD(v_i, 3),
            1,
            '专业选修课',
            TRUE
        );
        -- 编号自增
        SET v_i = v_i + 1;
    END WHILE;

    COMMIT;
END$$

DELIMITER ;

-- 执行课程数据扩充
CALL sp_seed_bulk_courses();

-- 课程总数：应为 40
SELECT COUNT(*) AS courses
FROM Course;

-- 新增课程的学分分布
SELECT credits, COUNT(*) AS course_count
FROM Course
WHERE course_id BETWEEN 8 AND 40
GROUP BY credits
ORDER BY credits;

-- 扩充历史学期数据
INSERT INTO Semester (
    semester_id, academic_year, term, semester_name,
    start_date, end_date,
    registration_start, registration_end, is_current
)
VALUES
(
    3, '2025-2026', 1, '2025-2026学年秋季学期',
    '2025-09-01', '2026-01-15',
    '2025-08-01 00:00:00', '2025-08-31 23:59:59', FALSE
),
(
    4, '2024-2025', 2, '2024-2025学年春季学期',
    '2025-03-01', '2025-07-10',
    '2025-02-01 00:00:00', '2025-02-28 23:59:59', FALSE
),
(
    5, '2024-2025', 1, '2024-2025学年秋季学期',
    '2024-09-01', '2025-01-15',
    '2024-08-01 00:00:00', '2024-08-31 23:59:59', FALSE
),
(
    6, '2023-2024', 2, '2023-2024学年春季学期',
    '2024-03-01', '2024-07-10',
    '2024-02-01 00:00:00', '2024-02-29 23:59:59', FALSE
),
(
    7, '2023-2024', 1, '2023-2024学年秋季学期',
    '2023-09-01', '2024-01-15',
    '2023-08-01 00:00:00', '2023-08-31 23:59:59', FALSE
),
(
    8, '2022-2023', 2, '2022-2023学年春季学期',
    '2023-03-01', '2023-07-10',
    '2023-02-01 00:00:00', '2023-02-28 23:59:59', FALSE
);

-- 学期总数应为 8，当前学期数量应为 1
SELECT
    COUNT(*) AS semesters,
    SUM(is_current = TRUE) AS current_semesters
FROM Semester;

-- 按时间检查学期排列
SELECT
    semester_id,
    semester_name,
    start_date,
    end_date,
    is_current
FROM Semester
ORDER BY start_date;

-- 扩充课程班
DROP PROCEDURE IF EXISTS sp_seed_bulk_sections;

DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_sections()
BEGIN
    DECLARE v_i INT DEFAULT 11;
    DECLARE v_semester_id INT;

    -- 异常处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    -- 事务
    START TRANSACTION;
    WHILE v_i <= 120 DO
        -- 设置学期id
        SET v_semester_id = 1 + ((v_i - 11) DIV 14);    -- 每14个班换一个学期
        -- 插入课程班
        INSERT INTO Section (
            section_id, course_id, semester_id, instructor_id, section_code, capacity, status
        )
        VALUES (
            v_i,
            8 + MOD(v_i - 11, 33),  -- 循环使用课程 8-40
            v_semester_id,    -- 每14个班换一个学期
            3 + MOD(v_i - 11, 28),  -- 循环使用教师 3-30
            'B01',  -- 课程班编号固定
            60,     -- 课程班容量固定
            IF(v_semester_id = 2, 'open', 'closed')
        );
        SET v_i = v_i + 1;
    END WHILE;
    COMMIT;
END$$

DELIMITER ;

-- 执行课程班扩充
CALL sp_seed_bulk_sections();

-- 课程班总数应为 120
SELECT COUNT(*) AS sections
FROM Section;

-- 新增课程班的学期分布
SELECT semester_id, status, COUNT(*) AS section_count
FROM Section
WHERE section_id BETWEEN 11 AND 120
GROUP BY semester_id, status
ORDER BY semester_id;

-- 补充排课表数据
DROP PROCEDURE IF EXISTS sp_seed_bulk_meetings;
DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_meetings()
BEGIN
    DECLARE v_i INT DEFAULT 11;

    -- 异常处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    -- 事务
    START TRANSACTION;

    WHILE v_i <= 120 DO
        INSERT INTO SectionMeeting (
            section_id, slot_id, classroom
        )
        VALUES (
            v_i,
            1 + MOD(v_i - 11, 7),   -- 循环使用当前的7个时间段
            CONCAT('B', LPAD(v_i, 3, '0')) 
        );
        -- 自增
        SET v_i = v_i + 1;
    END WHILE;
    COMMIT;
END$$

DELIMITER ;

-- 执行排课表扩充
CALL sp_seed_bulk_meetings();

-- 新增排课记录应为 110 条
SELECT COUNT(*) AS new_meetings
FROM SectionMeeting
WHERE section_id BETWEEN 11 AND 120;

-- 检查新增课程班是否恰好各有一条排课记录
-- 预期：返回 0 行
SELECT
    s.section_id,
    COUNT(sm.slot_id) AS meeting_count
FROM Section s
LEFT JOIN SectionMeeting sm
    ON sm.section_id = s.section_id
WHERE s.section_id BETWEEN 11 AND 120
GROUP BY s.section_id
HAVING COUNT(sm.slot_id) <> 1;

-- 补充当前学期的选课记录
DROP PROCEDURE IF EXISTS sp_seed_bulk_current_enrollments;
DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_current_enrollments()
BEGIN
    DECLARE v_i int DEFAULT 3;  -- 学生编号
    DECLARE v_k int;  -- 学生选的第v_k门课
    
    -- 每次调用由 sp_enroll_course 自行提交。若中途失败，重新初始化测试库再运行。
    WHILE v_i <= 200 DO
        SET v_k = 0;
        WHILE v_k <= 3 DO
            CALL sp_enroll_course(v_i, 25 + MOD(v_i - 3 + v_k, 14));
            SET v_k = v_k + 1;
        END WHILE;
        SET v_i = v_i + 1;
    END WHILE;

END$$

DELIMITER ;

-- 执行当前学期选课记录补充
CALL sp_seed_bulk_current_enrollments;

-- 本批记录应为 792 条
SELECT COUNT(*) AS new_enrollments
FROM Enrollment
WHERE student_id BETWEEN 3 AND 200
  AND section_id BETWEEN 25 AND 38;

-- 每名学生应有 4 条在选记录
-- 预期：返回 0 行
SELECT
    s.student_id,
    COUNT(e.enrollment_id) AS enrollment_count
FROM Student s
LEFT JOIN Enrollment e
    ON e.student_id = s.student_id
    AND e.section_id BETWEEN 25 AND 38
    AND e.status = 'enrolling'
WHERE s.student_id BETWEEN 3 AND 200
GROUP BY s.student_id
HAVING COUNT(e.enrollment_id) <> 4;

-- 记录实际总数，用来计算历史数据还需补多少条
SELECT COUNT(*) AS total_enrollments
FROM Enrollment;

-- 补充历史学期的选课记录
DROP PROCEDURE IF EXISTS sp_seed_bulk_history_enrollments;

DELIMITER $$

CREATE PROCEDURE sp_seed_bulk_history_enrollments()
BEGIN
    DECLARE v_student_id INT DEFAULT 3;
    DECLARE v_history_needed INT;
    DECLARE v_needed INT;   -- 当前学生还需要多少条选课记录
    DECLARE v_added INT;    -- 当前学生已经生成多少条
    DECLARE v_scan INT;     -- 已经检查多少个课程班
    DECLARE v_section_id INT;
    DECLARE v_course_id INT;
    DECLARE v_semester_id INT;
    DECLARE v_capacity INT;
    DECLARE v_registration_start DATETIME;
    DECLARE v_end_date DATE;
    DECLARE v_score DECIMAL(5,2);   

    -- 采用 insert 插入新数据，需要异常处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    -- 事务
    START TRANSACTION;

    -- 以实际记录数为基准，均摊还需要生成的历史记录。
    SELECT 3000 - COUNT(*) INTO v_history_needed FROM Enrollment;
    IF v_history_needed < 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '批量测试数据已超过 3000 条选课记录';
    END IF;

    WHILE v_student_id <= 200 DO
        SET v_needed = (v_history_needed DIV 198)
                     + IF(v_student_id - 3 < MOD(v_history_needed, 198), 1, 0);
        SET v_added = 0;
        SET v_scan = 0;

        WHILE v_scan < 110 AND v_added < v_needed DO

            -- 不同学生从不同位置开始检查课程班
            SET v_section_id =
                11 + MOD(v_student_id - 3 + v_scan, 110);
            -- 读取课程班信息
            SELECT
                sec.course_id,
                sec.semester_id,
                sec.capacity,
                sem.registration_start,
                sem.end_date
            INTO
                v_course_id,
                v_semester_id,
                v_capacity,
                v_registration_start,
                v_end_date
            FROM Section sec
            JOIN Semester sem ON sem.semester_id = sec.semester_id
            WHERE sec.section_id = v_section_id;
            -- 检查候选班是否符合条件
            IF v_semester_id <> 2
                -- 没有修读或正在修读同一课程
                AND NOT EXISTS (
                    SELECT 1
                    FROM Enrollment e
                    JOIN Section sec ON sec.section_id = e.section_id
                    WHERE e.student_id = v_student_id
                    AND sec.course_id = v_course_id
                )
                -- 同一学期没有上课时间冲突
                AND NOT EXISTS (
                    SELECT 1
                    FROM Enrollment e
                    JOIN Section sec ON sec.section_id = e.section_id
                    JOIN SectionMeeting existing_meeting 
                        ON existing_meeting.section_id = sec.section_id
                    JOIN SectionMeeting candidate_meeting
                        ON candidate_meeting.slot_id = existing_meeting.slot_id
                        AND candidate_meeting.section_id = v_section_id
                    WHERE e.student_id = v_student_id
                    AND sec.semester_id = v_semester_id
                    AND e.status IN ('enrolling', 'passed', 'failed')
                )
                -- 历史人数未超过容量，已出成绩的学生也计入
                AND (
                    SELECT COUNT(*)
                    FROM Enrollment
                    WHERE section_id = v_section_id
                    AND status IN ('enrolling', 'passed', 'failed')
                ) < v_capacity
            THEN
                -- 生成 50-100 分的确定性测试成绩
                SET v_score = 50 + MOD(v_student_id * 7 + v_section_id * 3, 51);
                -- 符合时插入一条历史记录，并将 v_added 加 1
                INSERT INTO Enrollment (
                    student_id, section_id, status, final_grade, letter_grade, grade_point, attempt_no, enrolled_at, graded_at
                )
                VALUES (
                    v_student_id,
                    v_section_id,
                    IF(v_score >= 60, 'passed', 'failed'),
                    v_score,
                    fn_letter_grade(v_score),
                    fn_grade_point(v_score),
                    1,
                    v_registration_start,
                    TIMESTAMP(v_end_date, '18:00:00')
                );
                SET v_added = v_added + 1;
            END IF;
            SET v_scan = v_scan + 1;

        END WHILE;

        -- 找不到足够的合法课程班，就报错并回滚
        IF v_added < v_needed THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = '历史数据生成失败：无法分配足够的课程班';
        END IF;

        SET v_student_id = v_student_id + 1;

    END WHILE;

    IF (SELECT COUNT(*) FROM Student) <> 200
        OR (SELECT COUNT(*) FROM Instructor) <> 30
        OR (SELECT COUNT(*) FROM Course) <> 40
        OR (SELECT COUNT(*) FROM Semester) <> 8
        OR (SELECT COUNT(*) FROM Section) <> 120
        OR (SELECT COUNT(*) FROM Enrollment) <> 3000
        OR EXISTS (
            SELECT 1
            FROM Student s
            LEFT JOIN Enrollment e
                ON e.student_id = s.student_id AND e.section_id BETWEEN 25 AND 38 AND e.status = 'enrolling'
            WHERE s.student_id BETWEEN 3 AND 200
            GROUP BY s.student_id
            HAVING COUNT(e.enrollment_id) <> 4
        ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '批量测试数据数量不符合预期';
    END IF;
    COMMIT;
END$$

DELIMITER ;

-- 执行历史学期选课记录补充
CALL sp_seed_bulk_history_enrollments();

-- 清理本次使用的辅助存储过程
DROP PROCEDURE sp_seed_bulk_students;
DROP PROCEDURE sp_seed_bulk_teachers;
DROP PROCEDURE sp_seed_bulk_courses;
DROP PROCEDURE sp_seed_bulk_sections;
DROP PROCEDURE sp_seed_bulk_meetings;
DROP PROCEDURE sp_seed_bulk_current_enrollments;
DROP PROCEDURE sp_seed_bulk_history_enrollments;

SELECT '批量数据验证通过，共 3000 条选课记录' AS result;
