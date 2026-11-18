-- 91-tests.sql
-- 在已执行 00～06 和 90-seed.sql 的独立测试库运行。使用默认的遇错即停模式。
USE course_reg;

DELIMITER $$

CREATE PROCEDURE test_assert(IN p_case VARCHAR(80), IN p_ok BOOLEAN)
BEGIN
    DECLARE v_message VARCHAR(128);
    IF p_ok IS NOT TRUE THEN
        SET v_message = CONCAT('测试失败：', p_case);
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = v_message;
    END IF;
END$$

CREATE PROCEDURE test_expect_error(
    IN p_case VARCHAR(80),
    IN p_sql TEXT,
    IN p_expected_message VARCHAR(128)
)
BEGIN
    DECLARE v_count INT;
    DECLARE v_state CHAR(5);
    DECLARE v_errno INT;
    DECLARE v_message VARCHAR(128);

    SET @test_statement = p_sql;
    PREPARE test_statement FROM @test_statement;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
        BEGIN
            GET STACKED DIAGNOSTICS v_count = NUMBER;
            GET STACKED DIAGNOSTICS CONDITION v_count
                v_state = RETURNED_SQLSTATE, v_errno = MYSQL_ERRNO, v_message = MESSAGE_TEXT;
            IF v_state <> '45000' OR v_errno <> 1644
               OR CAST(v_message AS BINARY) <> CAST(p_expected_message AS BINARY) THEN
                RESIGNAL;
            END IF;
        END;

        EXECUTE test_statement;
    END;
    DEALLOCATE PREPARE test_statement;

    CALL test_assert(p_case, v_state = '45000' AND v_errno = 1644);
END$$

CREATE PROCEDURE test_assert_grade_scale()
BEGIN
    IF NOT (
        SELECT COALESCE(
            MIN(min_score) = 0 AND MAX(max_score) = 100
            AND SUM(previous_max IS NOT NULL AND min_score <> previous_max + 0.01) = 0,
            FALSE
        )
        FROM (
            SELECT min_score, max_score,
                   LAG(max_score) OVER (ORDER BY min_score, max_score, letter_grade) AS previous_max
            FROM GradeScale
        ) AS grade_ranges
    ) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'GradeScale 区间有重叠或未连续覆盖 0–100';
    END IF;
END$$

DELIMITER ;

-- 无选课学生的 GPA，以及尚无任何成绩的通过率视图
CALL test_assert('空成绩 GPA 为 0', fn_calculate_gpa(2) = 0);
CALL test_assert('空成绩通过率没有行', (SELECT COUNT(*) FROM vw_course_pass_rate) = 0);

-- 1～4：正常选课、拒绝重复选课、退课、复用退课记录
CALL sp_enroll_course(1, 1);
SELECT enrollment_id INTO @test_enrollment_id
FROM Enrollment WHERE student_id = 1 AND section_id = 1;
CALL test_assert('1. 初次选课', (
    SELECT status = 'enrolling' AND attempt_no = 1 AND final_grade IS NULL
    FROM Enrollment WHERE enrollment_id = @test_enrollment_id
));
CALL test_assert('1. 选课后剩 1 席', (
    SELECT enrolled_count = 1 AND available_seats = 1 FROM vw_section_capacity WHERE section_id = 1
));

CALL test_expect_error('2. 重复选同班', 'CALL sp_enroll_course(1, 1)',
                       '选课失败：同一学期已选该课程');
CALL test_assert('2. 仍有且仅有一条在修记录', (
    SELECT status = 'enrolling' AND enrollment_id = @test_enrollment_id
    FROM Enrollment WHERE student_id = 1 AND section_id = 1
));

CALL sp_drop_course(1, 1);
CALL test_assert('3. 保存退课时间', (
    SELECT status = 'dropped' AND dropped_at IS NOT NULL
    FROM Enrollment WHERE enrollment_id = @test_enrollment_id
));
CALL test_assert('3. 退课释放席位', (
    SELECT enrolled_count = 0 AND available_seats = 2 FROM vw_section_capacity WHERE section_id = 1
));
CALL test_expect_error('3. 已退课程不能再次退课', 'CALL sp_drop_course(1, 1)',
                       '退课失败：当前状态不能退课');

CALL sp_enroll_course(1, 1);
CALL test_assert('4. 重选复用原记录', (
    SELECT enrollment_id = @test_enrollment_id AND status = 'enrolling'
           AND dropped_at IS NULL AND attempt_no = 1
    FROM Enrollment WHERE student_id = 1 AND section_id = 1
));
CALL test_assert('4. 重选占回席位', (
    SELECT enrolled_count = 1 AND available_seats = 1 FROM vw_section_capacity WHERE section_id = 1
));

-- 5：课程班满员
CALL sp_enroll_course(1, 2);
CALL test_expect_error('5. 满员拒绝选课', 'CALL sp_enroll_course(2, 2)',
                       '选课失败：课程班容量已满');
CALL test_assert('5. 只有学生甲占用最后一席', (
    SELECT COUNT(*) = 1 AND MIN(student_id) = 1 AND MIN(status) = 'enrolling'
    FROM Enrollment WHERE section_id = 2
));
CALL test_assert('5. 满员剩 0 席', (
    SELECT capacity = 1 AND enrolled_count = 1 AND available_seats = 0
    FROM vw_section_capacity WHERE section_id = 2
));

-- 6：已有课和目标课各排两节，只有周一第 2 节重叠。
-- 在更早的学期增加学生甲的合格先修成绩，隔离先修校验。
INSERT INTO Enrollment (
    student_id, section_id, status, final_grade, letter_grade, grade_point, enrolled_at, graded_at
) VALUES (1, 5, 'passed', 60, 'D', 1.00, '2026-03-02 09:00:00', '2026-07-10 18:00:00');
INSERT INTO TimeSlot (slot_id, day_of_week, period_no, start_time, end_time)
VALUES (8, 1, 3, '09:50:00', '10:35:00');
DELETE FROM SectionMeeting WHERE (section_id, slot_id) IN ((2, 2), (6, 2));
UPDATE SectionMeeting SET slot_id = 2 WHERE section_id = 4 AND slot_id = 1;
INSERT INTO SectionMeeting (section_id, slot_id, classroom)
VALUES (1, 2, 'A101'), (4, 8, 'A104');
CALL test_assert('6. 已满足先修', fn_check_prereq(1, 3) = 'OK');
CALL test_expect_error('6. 两门课部分节次重叠', 'CALL sp_enroll_course(1, 4)',
                       '选课失败：时间冲突');
CALL test_assert('6. 冲突班没有新增记录', (SELECT COUNT(*) FROM Enrollment WHERE section_id = 4) = 0);
DELETE FROM SectionMeeting WHERE (section_id, slot_id) IN ((1, 2), (4, 8));
UPDATE SectionMeeting SET slot_id = 1 WHERE section_id = 4 AND slot_id = 2;
INSERT INTO SectionMeeting (section_id, slot_id, classroom)
VALUES (2, 2, 'A102'), (6, 2, 'A106');
DELETE FROM TimeSlot WHERE slot_id = 8;
DELETE FROM Enrollment WHERE student_id = 1 AND section_id = 5;

-- 7～8：修改授课教师、新增排课和修改排课触发教师冲突
CALL test_expect_error('7. 修改授课教师冲突', 'UPDATE Section SET instructor_id = 1 WHERE section_id = 4',
                       '教师在同一学期、同一节次不能教授多个课程班');
CALL test_assert('7. 原授课教师仍为教师乙', (SELECT instructor_id = 2 FROM Section WHERE section_id = 4));

CALL test_expect_error('8. 新增排课冲突', 'INSERT INTO SectionMeeting VALUES (2, 1, ''A105'')',
                       '教师在同一学期、同一节次不能教授多个课程班');
CALL test_expect_error('8. 修改排课冲突', 'UPDATE SectionMeeting SET slot_id = 1 WHERE section_id = 2',
                       '教师在同一学期、同一节次不能教授多个课程班');
CALL test_assert('8. 原排课仍为第 2 节 A102', (
    SELECT COUNT(*) = 1 AND MIN(slot_id) = 2 AND MIN(classroom) = 'A102'
    FROM SectionMeeting WHERE section_id = 2
));
CALL test_assert('8. 不同学期同一教师同节次可排课', (
    SELECT COUNT(DISTINCT sec.semester_id) = 2
    FROM Section sec JOIN SectionMeeting sm USING (section_id)
    WHERE sec.section_id IN (1, 5) AND sec.instructor_id = 1 AND sm.slot_id = 1
));

-- 9～11：先修未修、不及格、已通过但低于门槛、恰好达到门槛
-- fn_check_prereq 的第二个参数是课程 ID，sp_enroll_course 的第二个参数是课程班 ID。
CALL test_assert('9. 先修未修', fn_check_prereq(2, 3) = 'CS101(60.00)');
CALL test_expect_error('9. 拒绝缺少先修课程', 'CALL sp_enroll_course(2, 3)', 'CS101(60.00)');

INSERT INTO Enrollment (
    student_id, section_id, status, final_grade, letter_grade, grade_point, enrolled_at, graded_at
) VALUES (2, 5, 'failed', 55, 'F', 0, '2026-03-02 09:00:00', '2026-07-10 18:00:00');
CALL test_assert('10. 55 分未达到 60', fn_check_prereq(2, 3) = 'CS101(60.00)');
CALL test_expect_error('10. 拒绝不及格先修成绩', 'CALL sp_enroll_course(2, 3)', 'CS101(60.00)');

CALL sp_set_grade(1, 2, 5, 70);
UPDATE CoursePrereq SET min_grade = 75 WHERE course_id = 3 AND prereq_course_id = 1;
CALL test_assert('10. 已通过仍需达到指定门槛', fn_check_prereq(2, 3) = 'CS101(75.00)');
CALL test_expect_error('10. 拒绝已通过但低于先修门槛', 'CALL sp_enroll_course(2, 3)', 'CS101(75.00)');
CALL test_assert('9～10. 先修拒绝没有留下记录', (SELECT COUNT(*) FROM Enrollment WHERE section_id = 3) = 0);

UPDATE CoursePrereq SET min_grade = 60 WHERE course_id = 3 AND prereq_course_id = 1;
CALL sp_set_grade(1, 2, 5, 60);
CALL test_assert('11. 恰好达到先修门槛', fn_check_prereq(2, 3) = 'OK');
CALL sp_enroll_course(2, 3);
CALL test_assert('11. 成功选数据库第一班', (
    SELECT status = 'enrolling' AND attempt_no = 1 FROM Enrollment WHERE student_id = 2 AND section_id = 3
));
CALL test_assert('11. 课程班剩 1 席', (
    SELECT enrolled_count = 1 AND available_seats = 1 FROM vw_section_capacity WHERE section_id = 3
));
CALL test_assert('11. 已有选课但没有成绩的学期无通过率', (
    SELECT COUNT(*) = 0 FROM vw_course_pass_rate
    WHERE semester_name = (SELECT semester_name FROM Semester WHERE semester_id = 2)
));
CALL test_expect_error('11. 同课同学期不能再选另一班', 'CALL sp_enroll_course(2, 4)',
                       '选课失败：同一学期已选该课程');
CALL test_assert('11. 另一班没有新增记录', (SELECT COUNT(*) FROM Enrollment WHERE section_id = 4) = 0);

-- 12～15：重修无审批、待审批、批准、重复审批
CALL test_expect_error('12. 未申请重修', 'CALL sp_enroll_course(2, 1)', '选课失败：重修需管理员审批');
INSERT INTO ApprovalRequest (applicant_account_id, request_type, course_id, target_semester_id, status, note)
VALUES (3, 'retake', 1, 2, 'pending', '测试：申请重修程序设计');
SET @test_request_id = LAST_INSERT_ID();

CALL test_expect_error('13. 待审批不能用来选课', 'CALL sp_enroll_course(2, 1)', '选课失败：重修需管理员审批');
CALL test_assert('12～13. 拒绝后没有重修记录', (
    SELECT COUNT(*) = 0 FROM Enrollment WHERE student_id = 2 AND section_id = 1
));

CALL sp_decide_request(@test_request_id, 1, 'approved', '允许重修');
CALL test_assert('14. 记录审批人和时间', (
    SELECT status = 'approved' AND decided_by = 1 AND decided_at IS NOT NULL
    FROM ApprovalRequest WHERE request_id = @test_request_id
));
CALL sp_enroll_course(2, 1);
CALL test_assert('14. 获批后能重修，修读次数为 2', (
    SELECT status = 'enrolling' AND attempt_no = 2 FROM Enrollment WHERE student_id = 2 AND section_id = 1
));
CALL test_assert('14. 重修占用最后一席', (
    SELECT enrolled_count = 2 AND available_seats = 0 FROM vw_section_capacity WHERE section_id = 1
));

CALL test_expect_error('15. 拒绝重复审批',
                       'CALL sp_decide_request(@test_request_id, 1, ''rejected'', ''重新审批'')',
                       '该申请已经处理过');
CALL test_assert('15. 原审批结果保留', (
    SELECT status = 'approved' AND note = '允许重修' FROM ApprovalRequest WHERE request_id = @test_request_id
));

-- 16～19：班级状态、选课窗口、学生状态、未排课
CALL test_expect_error('16. closed', 'CALL sp_enroll_course(2, 6)', '选课失败：课程班未开设');
UPDATE Section SET status = 'draft' WHERE section_id = 6;
CALL test_expect_error('16. draft', 'CALL sp_enroll_course(2, 6)', '选课失败：课程班未开设');
UPDATE Section SET status = 'cancelled' WHERE section_id = 6;
CALL test_expect_error('16. cancelled', 'CALL sp_enroll_course(2, 6)', '选课失败：课程班未开设');
UPDATE Section SET status = 'open' WHERE section_id = 6;

SELECT registration_start, registration_end INTO @test_old_reg_start, @test_old_reg_end
FROM Semester WHERE semester_id = 2;
UPDATE Semester
SET registration_start = NOW() + INTERVAL 1 DAY, registration_end = NOW() + INTERVAL 7 DAY
WHERE semester_id = 2;
CALL test_expect_error('17. 窗口尚未开始', 'CALL sp_enroll_course(2, 6)', '选课失败：不在选课时间窗口');
UPDATE Semester
SET registration_start = NOW() - INTERVAL 7 DAY, registration_end = NOW() - INTERVAL 1 DAY
WHERE semester_id = 2;
CALL test_expect_error('17. 窗口已结束', 'CALL sp_enroll_course(2, 6)', '选课失败：不在选课时间窗口');
UPDATE Semester SET registration_start = @test_old_reg_start, registration_end = @test_old_reg_end
WHERE semester_id = 2;
CALL test_assert('17. 已恢复打开的选课窗口', (
    SELECT NOW() BETWEEN registration_start AND registration_end FROM Semester WHERE semester_id = 2
));

UPDATE Student SET status = 'leave' WHERE student_id = 2;
CALL test_expect_error('18. leave', 'CALL sp_enroll_course(2, 6)', '选课失败：该学生不在读');
UPDATE Student SET status = 'graduated' WHERE student_id = 2;
CALL test_expect_error('18. graduated', 'CALL sp_enroll_course(2, 6)', '选课失败：该学生不在读');
UPDATE Student SET status = 'withdrawn' WHERE student_id = 2;
CALL test_expect_error('18. withdrawn', 'CALL sp_enroll_course(2, 6)', '选课失败：该学生不在读');
UPDATE Student SET status = 'active' WHERE student_id = 2;

DELETE FROM SectionMeeting WHERE section_id = 6 AND slot_id = 2;
CALL test_expect_error('19. 未排课', 'CALL sp_enroll_course(2, 6)', '选课失败：该课程班尚未排课');
CALL test_assert('16～19. 拒绝后没有选课记录', (SELECT COUNT(*) FROM Enrollment WHERE section_id = 6) = 0);
INSERT INTO SectionMeeting (section_id, slot_id, classroom) VALUES (6, 2, 'A106');

-- 20～22：9、10、40、41 学分的导出边界，以及 41 学分的选课校验
UPDATE Course SET credits = 2 WHERE course_id = 2;
CALL sp_enroll_course(2, 6);
CALL test_assert('20. 累计恰好 9 学分', fn_planned_credits(2, 2) = 9);
CALL test_expect_error('20. 9 学分不能导出', 'CALL sp_export_timetable(2, 2)',
                       '学期计划学分必须在 10-40 之间，无法生成正式课表，也无法导出课表');
UPDATE Course SET credits = 3 WHERE course_id = 2;
CALL test_assert('20. 累计恰好 10 学分', fn_planned_credits(2, 2) = 10);
CALL sp_export_timetable(2, 2);

CALL sp_enroll_course(2, 7);
CALL sp_enroll_course(2, 8);
CALL sp_enroll_course(2, 9);
CALL test_assert('21. 累计恰好 40 学分', fn_planned_credits(2, 2) = 40);
CALL sp_export_timetable(2, 2);

CALL test_expect_error('22. 选到 41 学分时被拒绝', 'CALL sp_enroll_course(2, 10)',
                       '选课失败：本学期计划学分超过 40');
CALL test_assert('22. 超学分拒绝没有留下记录', (SELECT COUNT(*) FROM Enrollment WHERE section_id = 10) = 0);
-- 直接构造 41 学分的独立导出前置条件，校验完立即清理。
INSERT INTO Enrollment (student_id, section_id, status) VALUES (2, 10, 'enrolling');
CALL test_assert('22. 构造恰好 41 学分', fn_planned_credits(2, 2) = 41);
CALL test_expect_error('22. 41 学分不能导出', 'CALL sp_export_timetable(2, 2)',
                       '学期计划学分必须在 10-40 之间，无法生成正式课表，也无法导出课表');
DELETE FROM Enrollment WHERE student_id = 2 AND section_id = 10;

-- 23：成绩边界与等级区间完整性
CALL test_assert('23. 各档分数、等级和绩点', (
    SELECT COUNT(*) = 0
    FROM (
        SELECT 0.00 AS score, 'F' AS letter, 0.00 AS points
        UNION ALL SELECT 59.00, 'F', 0.00
        UNION ALL SELECT 59.99, 'F', 0.00
        UNION ALL SELECT 60.00, 'D', 1.00
        UNION ALL SELECT 69.99, 'D', 1.00
        UNION ALL SELECT 70.00, 'C', 2.00
        UNION ALL SELECT 79.99, 'C', 2.00
        UNION ALL SELECT 80.00, 'B', 3.00
        UNION ALL SELECT 89.00, 'B', 3.00
        UNION ALL SELECT 89.99, 'B', 3.00
        UNION ALL SELECT 90.00, 'A', 4.00
        UNION ALL SELECT 100.00, 'A', 4.00
    ) AS scores
    WHERE NOT (fn_letter_grade(score) <=> letter) OR NOT (fn_grade_point(score) <=> points)
));
CALL test_assert_grade_scale();
INSERT INTO GradeScale (letter_grade, min_score, max_score, grade_point) VALUES ('X', 59, 61, 1.00);
CALL test_expect_error('23. 检出重叠区间', 'CALL test_assert_grade_scale()',
                       'GradeScale 区间有重叠或未连续覆盖 0–100');
DELETE FROM GradeScale WHERE letter_grade = 'X';
CALL test_assert_grade_scale();

-- 24～26：正常录入成绩、教师权限、非法成绩
CALL sp_set_grade(1, 2, 1, 90);
SELECT graded_at INTO @test_graded_at FROM Enrollment WHERE student_id = 2 AND section_id = 1;
CALL test_assert('24. 录入 90 分后在修学分为 36', fn_planned_credits(2, 2) = 36);

CALL test_expect_error('25. 非授课教师', 'CALL sp_set_grade(2, 2, 1, 50)', '成绩录入失败：非该教学班教师');
CALL test_expect_error('26. 负数', 'CALL sp_set_grade(1, 2, 1, -1)', '成绩录入失败：成绩必须在 0-100 之间');
CALL test_expect_error('26. 超过 100', 'CALL sp_set_grade(1, 2, 1, 101)', '成绩录入失败：成绩必须在 0-100 之间');
CALL test_expect_error('26. NULL', 'CALL sp_set_grade(1, 2, 1, NULL)', '成绩录入失败：成绩必须在 0-100 之间');
CALL test_assert('24～26. 成绩、绩点、状态与录入时间正确', (
    SELECT final_grade = 90 AND letter_grade = 'A' AND grade_point = 4.00
           AND status = 'passed' AND graded_at = @test_graded_at
    FROM Enrollment WHERE student_id = 2 AND section_id = 1
));

-- 27～29：加权 GPA、重修取最佳成绩、成绩单保留全部修读历史
CALL sp_set_grade(2, 2, 6, 80);
CALL sp_set_grade(2, 2, 3, 70);
CALL test_assert('27. 按学分加权且重修去重', (
    SELECT credits_counted = 10 AND credits_earned = 10 AND gpa = 3.10 FROM vw_student_gpa WHERE student_id = 2
));
CALL test_assert('27. GPA 函数返回 3.10', fn_calculate_gpa(2) = 3.10);

CALL sp_set_grade(1, 2, 1, 55);
CALL test_assert('28. 重修记录变为不及格', (
    SELECT status = 'failed' AND final_grade = 55 AND letter_grade = 'F' AND grade_point = 0
    FROM Enrollment WHERE student_id = 2 AND section_id = 1
));
CALL test_assert('28. 仍按历史 60 分计算 GPA 1.90', (
    SELECT credits_counted = 10 AND credits_earned = 10 AND gpa = 1.90 FROM vw_student_gpa WHERE student_id = 2
));
CALL test_assert('28. GPA 函数返回 1.90', fn_calculate_gpa(2) = 1.90);
CALL test_assert('28. 已修视图保留历史最佳成绩', (
    SELECT COUNT(*) = 1 AND MIN(final_grade) = 60 AND MIN(retake_flag) = '已通过'
    FROM vw_student_completed_courses WHERE student_id = 2 AND course_id = 1
));

CALL test_assert('29. 成绩单保留通过和失败的两次修读', (
    SELECT COUNT(*) = 2
           AND SUM(attempt_no = 1 AND status = 'passed' AND final_grade = 60) = 1
           AND SUM(attempt_no = 2 AND status = 'failed' AND final_grade = 55) = 1
    FROM vw_student_transcript WHERE student_id = 2 AND course_code = 'CS101'
));
CALL sp_set_grade(1, 2, 1, 90);

-- 30～32：在修课表、未完成必修课、学位进度
CALL test_assert('30. 只显示三门仍在修读的课', (
    SELECT COUNT(*) = 3 AND COUNT(DISTINCT section_id) = 3 AND SUM(section_id IN (7, 8, 9)) = 3
    FROM vw_current_schedule WHERE student_id = 2
));
CALL test_assert('31. 学生乙完成全部三门必修课', (
    SELECT COUNT(*) = 0 FROM vw_missing_required_courses WHERE student_id = 2
));
CALL test_assert('31. 学生甲仍缺三门必修课', (
    SELECT COUNT(*) = 3 AND COUNT(DISTINCT course_id) = 3 AND SUM(course_id IN (1, 2, 3)) = 3
    FROM vw_missing_required_courses WHERE student_id = 1
));
CALL test_assert('32. 必修学分去重，未评分选修学分不计入', (
    SELECT COUNT(*) = 2
        AND SUM(course_type = '专业必修课' AND earned_credits = 10 AND remaining_credits = 2) = 1
        AND SUM(course_type = '专业选修课' AND earned_credits = 0 AND remaining_credits = 6) = 1
    FROM vw_degree_progress WHERE student_id = 2
));

-- 33～36：通过率、GPA 分布、重修标记、先修关系
CALL sp_set_grade(1, 1, 2, 50);
CALL test_assert('33. 两个数据结构班合计一人通过', (
    SELECT COUNT(*) = 1 AND MIN(total_students) = 2 AND MIN(passed_students) = 1 AND MIN(pass_rate) = 0.5000
    FROM vw_course_pass_rate WHERE course_code = 'CS201'
));
CALL test_assert('33. 程序设计按学期分别统计', (
    SELECT COUNT(*) = 2 AND COUNT(DISTINCT semester_name) = 2
           AND SUM(total_students = 1 AND passed_students = 1 AND pass_rate = 1.0000) = 2
    FROM vw_course_pass_rate WHERE course_code = 'CS101'
));

CALL test_assert('34. 两位学生分别落入最低档和最高档', (
    SELECT COUNT(*) = 2
        AND SUM(gpa_bucket = '0.0-0.99' AND student_count = 1) = 1
        AND SUM(gpa_bucket = '3.0-4.0' AND student_count = 1) = 1
    FROM vw_gpa_distribution
));
CALL test_assert('35. 不及格需要重修，已通过取最佳成绩', (
    SELECT COUNT(*) = 2
        AND SUM(student_id = 1 AND course_id = 2 AND final_grade = 50 AND retake_flag = '需要重修') = 1
        AND SUM(student_id = 2 AND course_id = 1 AND final_grade = 90 AND retake_flag = '已通过') = 1
    FROM vw_student_completed_courses WHERE (student_id, course_id) IN ((1, 2), (2, 1))
));
CALL test_assert('36. 数据库先修程序设计至少 60 分', (
    SELECT COUNT(*) = 1
           AND SUM(course_code = 'CS301' AND prereq_course_code = 'CS101' AND min_grade = 60) = 1
    FROM vw_course_prereq
));

-- 不同节次编号也不能占用重叠的钟点；首尾相接可用。
CALL test_expect_error('新增重叠节次',
    'INSERT INTO TimeSlot (day_of_week,period_no,start_time,end_time) VALUES (1,13,''08:30'',''09:00'')',
    '同一天的节次时间不能重叠');
CALL test_expect_error('修改节次造成重叠',
    'UPDATE TimeSlot SET start_time=''08:30'' WHERE slot_id=2', '同一天的节次时间不能重叠');
UPDATE TimeSlot SET start_time='08:45' WHERE slot_id=2;

-- 容量为一：不及格与及格均保留席位。
CALL test_assert('不及格仍占席', (SELECT available_seats=0 FROM vw_section_capacity WHERE section_id=2));
CALL test_expect_error('不及格后仍满员', 'CALL sp_enroll_course(2,2)', '选课失败：课程班容量已满');
CALL sp_set_grade(1,1,2,80);
CALL test_assert('及格仍占席', (SELECT available_seats=0 FROM vw_section_capacity WHERE section_id=2));
CALL test_expect_error('及格后仍满员', 'CALL sp_enroll_course(2,2)', '选课失败：课程班容量已满');

DROP PROCEDURE test_assert_grade_scale;
DROP PROCEDURE test_expect_error;
DROP PROCEDURE test_assert;
SELECT '小规模功能用例全部通过' AS result;
