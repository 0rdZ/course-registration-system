-- 05-procedures.sql
-- 用途：创建选课、退课、成绩录入、审批及课表导出的存储过程

USE course_reg;

-- 退课存储过程
DROP PROCEDURE IF EXISTS sp_drop_course;

DELIMITER $$
CREATE PROCEDURE sp_drop_course(
    IN p_student_id INT,
    IN p_section_id INT
)
BEGIN
    DECLARE v_status VARCHAR(20);

    -- 错误处理 
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    -- 退课事务
    START TRANSACTION;

    -- 1. 查询选课记录，并锁定它
    SELECT status
    INTO v_status
    FROM Enrollment e
    WHERE e.student_id = p_student_id
    AND e.section_id = p_section_id
    FOR UPDATE;
    
    -- 2. 检查是否允许退课
    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '退课失败：选课记录不存在';
    END IF;
    IF v_status <> 'enrolling' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '退课失败：当前状态不能退课';
    END IF;

    -- 3. 修改状态，并记录退课时间
    UPDATE Enrollment
    SET status = 'dropped',
        dropped_at = NOW()
    WHERE student_id = p_student_id
    AND section_id = p_section_id;

    COMMIT;
    SELECT '退课成功' AS message;
END$$
DELIMITER ;

-- 选课存储过程
DROP PROCEDURE IF EXISTS sp_enroll_course;

DELIMITER $$

CREATE PROCEDURE sp_enroll_course(
    IN p_student_id INT,
    IN p_section_id INT
)
BEGIN
    DECLARE v_student_status VARCHAR(20);
    DECLARE v_section_status VARCHAR(20);
    DECLARE v_semester_id INT;
    DECLARE v_reg_start DATETIME;
    DECLARE v_reg_end DATETIME;
    DECLARE v_capacity INT;
    DECLARE v_enrolled INT;
    DECLARE v_course_id INT;
    DECLARE v_prereq_msg VARCHAR(128);
    DECLARE v_passed_count INT DEFAULT 0;
    DECLARE v_retake_ok INT DEFAULT 0;
    DECLARE v_planned_credits DECIMAL(5,1);
    DECLARE v_credits DECIMAL(3,1);
    DECLARE v_dropped INT DEFAULT 0;
    DECLARE v_attempt_no INT;

    -- 错误处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;
    -- 1. 锁定该学生记录检查是否在读
    SELECT status
    INTO v_student_status
    FROM Student
    WHERE student_id = p_student_id
    FOR UPDATE;

    -- 如果该学生不存在
    IF v_student_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：该学生不存在';
    END IF;

    -- 如果该学生不在读
    IF v_student_status <> 'active' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：该学生不在读';
    END IF;

    -- 2. 查询并锁定课程班
    SELECT status, capacity, course_id, semester_id
    INTO v_section_status, v_capacity, v_course_id, v_semester_id
    FROM Section
    WHERE section_id = p_section_id
    FOR UPDATE;

    -- 如果课程班不存在
    IF v_section_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：课程班不存在';
    END IF;
    
    -- 如果课程班不开设
    IF v_section_status <> 'open' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：课程班未开设';
    END IF;

    -- 检查是否已经排课
    IF NOT EXISTS (
        SELECT 1
        FROM SectionMeeting
        WHERE section_id = p_section_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：该课程班尚未排课';
    END IF;

    -- 检查是否处于该学期的选课时间窗口
    SELECT registration_start, registration_end
    INTO v_reg_start, v_reg_end
    FROM Semester
    WHERE semester_id = v_semester_id;

    IF NOW() < v_reg_start OR NOW() > v_reg_end THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：不在选课时间窗口';
    END IF;

    -- 检查课程班容量是否已满
    SELECT COUNT(*)
    INTO v_enrolled
    FROM Enrollment
    WHERE section_id = p_section_id AND status IN ('enrolling', 'passed', 'failed');

    IF v_enrolled >= v_capacity THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：课程班容量已满';
    END IF;

    -- 检查同一学生是否在同一学期选择了这门课
    IF EXISTS (
        SELECT 1
        FROM Enrollment e
        JOIN Section sec ON e.section_id = sec.section_id
        WHERE e.student_id = p_student_id
        AND sec.course_id = v_course_id
        AND sec.semester_id = v_semester_id
        AND e.status IN ('enrolling', 'passed', 'failed')
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：同一学期已选该课程';
    END IF;

    -- 检查上课冲突
    IF EXISTS (
        SELECT 1
        FROM SectionMeeting m1
        JOIN SectionMeeting m2 ON m1.slot_id = m2.slot_id
        JOIN Section s1 ON s1.section_id = m1.section_id
        JOIN Section s2 ON s2.section_id = m2.section_id
        JOIN Enrollment e ON e.section_id = m2.section_id
        WHERE m1.section_id = p_section_id
        AND e.student_id = p_student_id
        AND e.status = 'enrolling'
        AND s1.semester_id = s2.semester_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：时间冲突';
    END IF;

    -- 检查先修课程要求
    SET v_prereq_msg = fn_check_prereq(p_student_id, v_course_id);

    IF v_prereq_msg <> 'OK' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_prereq_msg;
    END IF;

    -- 检查重修是否需要审批
    -- 检查是否曾经通过该课程
    SELECT COUNT(*)
    INTO v_passed_count
    FROM Enrollment e
    JOIN Section sec ON e.section_id = sec.section_id
    WHERE e.student_id = p_student_id
    AND sec.course_id = v_course_id
    AND e.status = 'passed';

    -- 如果已通过该课程，则重修需要审批
    IF v_passed_count > 0 THEN 
        SELECT COUNT(*)
        INTO v_retake_ok
        FROM ApprovalRequest ar
        JOIN Student s ON ar.applicant_account_id = s.account_id
        WHERE s.student_id = p_student_id
        AND ar.request_type = 'retake'
        AND ar.course_id = v_course_id
        AND ar.target_semester_id = v_semester_id
        AND ar.status = 'approved';

        IF v_retake_ok = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：重修需管理员审批';
        END IF; 
    END IF;

    -- 获取目标课程学分
    SELECT credits
    INTO v_credits
    FROM Course
    WHERE course_id = v_course_id;

    -- 获取本学期已选学分
    SET v_planned_credits = fn_planned_credits(p_student_id, v_semester_id);

    -- 检查本学期计划学分是否超过 40
    IF v_credits + v_planned_credits > 40 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '选课失败：本学期计划学分超过 40';
    END IF;
    
    -- 3. 写入选课记录
    -- 检查是否曾经退课
    SELECT COUNT(*)
    INTO v_dropped
    FROM Enrollment
    WHERE student_id = p_student_id
    AND section_id = p_section_id
    AND status = 'dropped';

    -- 退课后重选同一课程班：复用原记录
    IF v_dropped > 0 THEN
        UPDATE Enrollment
            SET status = 'enrolling',
                enrolled_at = NOW(),
                dropped_at = NULL,
                final_grade = NULL,
                letter_grade = NULL,
                grade_point = NULL,
                graded_at = NULL
            WHERE student_id = p_student_id
            AND section_id = p_section_id;
    ELSE
        -- 否则插入记录
        -- 记录修读次数
        SELECT COALESCE(MAX(e.attempt_no), 0) + 1
        INTO v_attempt_no
        FROM Enrollment e
        JOIN Section s ON e.section_id = s.section_id
        WHERE e.student_id = p_student_id
        AND s.course_id = v_course_id
        AND e.status IN ('passed', 'failed', 'enrolling');

        -- 插入新的选课记录
        INSERT INTO Enrollment (
            student_id,
            section_id,
            status,
            attempt_no,
            enrolled_at
        ) VALUES (
            p_student_id,
            p_section_id,
            'enrolling',
            v_attempt_no,
            NOW()
        );
    END IF;

    COMMIT;
    SELECT '选课成功' AS message;
END$$

DELIMITER ;

-- 成绩录入存储过程
DROP PROCEDURE IF EXISTS sp_set_grade;

DELIMITER $$
CREATE PROCEDURE sp_set_grade(
    IN p_instructor_id INT,
    IN p_student_id INT,
    IN p_section_id INT,
    IN p_final_grade DECIMAL(5,2)
)
BEGIN
    DECLARE v_owner INT;
    DECLARE v_status VARCHAR(20);
    DECLARE v_letter VARCHAR(2);
    DECLARE v_point DECIMAL(3,2);

    -- 错误处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;
    -- 1. 检查操作是否合法
    -- 检查输入成绩是否合法
    IF p_final_grade < 0 OR p_final_grade > 100 OR p_final_grade IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '成绩录入失败：成绩必须在 0-100 之间';
    END IF;

    -- 检查教师是否负责该教学班
    -- 获取教学班教师 id
    SELECT instructor_id
    INTO v_owner
    FROM Section
    WHERE section_id = p_section_id
    FOR UPDATE;

    -- 教学班不存在
    IF v_owner IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '成绩录入失败：该教学班不存在';
    END IF;

    -- 非教学班教师
    IF p_instructor_id <> v_owner OR p_instructor_id IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '成绩录入失败：非该教学班教师';
    END IF;

    -- 检查学生是否有这个课程班的选课记录
    -- 锁定选课记录
    SELECT status
    INTO v_status
    FROM Enrollment
    WHERE student_id = p_student_id
    AND section_id = p_section_id
    FOR UPDATE;

    -- 检查记录是否存在
    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '成绩录入失败：该学生没有此课程班的选课记录';
    END IF;

    -- 检查选课状态
    IF v_status NOT IN ('enrolling', 'passed', 'failed') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '成绩录入失败：当前状态不能录入成绩';
    END IF;
    
    -- 2. 根据成绩计算绩点等信息
    SET v_letter = fn_letter_grade(p_final_grade);
    SET v_point = fn_grade_point(p_final_grade);

    -- 检查成绩映射是否成功
    IF v_letter IS NULL OR v_point IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '成绩等级未配置，请检查 GradeScale';
    END IF;

    -- 3. 将成绩信息更新到选课记录中
    UPDATE Enrollment
    SET final_grade = p_final_grade,
        letter_grade = v_letter,
        grade_point = v_point,
        graded_at = NOW(),
        status = IF(p_final_grade >= 60, 'passed', 'failed')
    WHERE student_id = p_student_id
    AND section_id = p_section_id;

    COMMIT;
    SELECT '成绩录入成功' AS message;
END$$

DELIMITER ;

-- 审批存储过程
DROP PROCEDURE IF EXISTS sp_decide_request;

DELIMITER $$
CREATE PROCEDURE sp_decide_request(
    IN p_request_id INT,
    IN p_admin_account_id INT,
    IN p_decision VARCHAR(20),
    IN p_note VARCHAR(255)
)
BEGIN
    DECLARE v_role VARCHAR(20);
    DECLARE v_status VARCHAR(20);
    DECLARE v_type VARCHAR(30);
    DECLARE v_admin_account_status VARCHAR(20);
    DECLARE v_applicant INT;

    -- 错误处理
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;
    -- 1. 检查
    -- 检查审批结果是否合法
    IF p_decision IS NULL OR p_decision NOT IN ('approved', 'rejected') THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '审批结果只能是 approved 或 rejected';
    END IF;

    -- 检查账户是否有管理员权限
    -- 获取账户身份
    SELECT role, status
    INTO v_role, v_admin_account_status
    FROM Account
    WHERE account_id = p_admin_account_id;

    -- 账户不存在
    IF v_role IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '该帐户不存在';
    END IF;

    -- 没有管理员权限
    IF v_role <> 'admin' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '该用户没有管理员权限';
    END IF;

    -- 检查管理员账户是否停用
    IF v_admin_account_status <> 'active' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '该管理员账号未启用';
    END IF;

    -- 2. 锁定审批申请
    SELECT status, request_type, applicant_account_id
    INTO v_status, v_type, v_applicant
    FROM ApprovalRequest
    WHERE request_id = p_request_id
    FOR UPDATE;

    -- 检查审批申请是否为空
    IF v_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '申请不存在';
    END IF;

    -- 检查申请是否处理过
    IF v_status <> 'pending' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '该申请已经处理过';
    END IF;

    -- 检查教师档案是否存在
    IF v_type = 'instructor_register' 
    AND p_decision = 'approved' 
    AND NOT EXISTS (SELECT 1 FROM Instructor WHERE account_id = v_applicant) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '教师档案不存在，无法激活';
    END IF;
    
    -- 3. 更新审批记录
    UPDATE ApprovalRequest
    SET status = p_decision,
        decided_by = p_admin_account_id,
        decided_at = NOW(),
        note = p_note
    WHERE request_id = p_request_id;

    -- 激活教师账号
    IF v_type = 'instructor_register' AND p_decision = 'approved' THEN
        UPDATE Account
        SET status = 'active'
        WHERE account_id = v_applicant;
        UPDATE Instructor
        SET status = 'active'
        WHERE account_id = v_applicant;
    ELSEIF v_type = 'instructor_register' AND p_decision = 'rejected' THEN
        UPDATE Account
        SET status = 'disabled'
        WHERE account_id = v_applicant;
        UPDATE Instructor
        SET status = 'inactive'
        WHERE account_id = v_applicant;
    END IF;

    COMMIT;
    SELECT '审批完成' AS message;
END$$

DELIMITER ;

-- 课表导出校验过程
DROP PROCEDURE IF EXISTS sp_export_timetable;

DELIMITER $$
CREATE PROCEDURE sp_export_timetable(
    IN p_student_id INT,
    IN p_semester_id INT
)
BEGIN
    DECLARE v_credits DECIMAL(5,1);

    -- 检查学生是否存在
    IF NOT EXISTS (
        SELECT 1
        FROM Student
        WHERE student_id = p_student_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '学生不存在';
    END IF;

    -- 检查学期是否存在
    IF NOT EXISTS (
        SELECT 1
        FROM Semester
        WHERE semester_id = p_semester_id
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '学期不存在';
    END IF;

    -- 检查学期计划学分是否在范围内
    SET v_credits = fn_planned_credits(p_student_id, p_semester_id);
    IF v_credits < 10 OR v_credits > 40 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '学期计划学分必须在 10-40 之间，无法生成正式课表，也无法导出课表';
    END IF;

    -- 返回指定学生，指定学期课表
    SELECT *
    FROM vw_current_schedule
    WHERE student_id = p_student_id
    AND semester_id = p_semester_id
    ORDER BY day_of_week, period_no;
END$$

DELIMITER ;