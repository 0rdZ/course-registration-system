-- 91-tests.sql
-- 作用：小规模功能测试与结果核验
-- 在新建的空测试库中执行 00～06、90-seed.sql

USE course_reg;

-- 测试1: 学生甲选课程序设计
CALL sp_enroll_course(1, 1);
-- 检查
SELECT
    student_id,
    section_id,
    status,
    final_grade,
    attempt_no
FROM Enrollment
WHERE student_id = 1
AND section_id = 1;

SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 1;

-- 测试2: 重复选择同一个课程班
-- 预期: 拒绝选课
CALL sp_enroll_course(1, 1);
-- 检查选课记录数量
SELECT COUNT(*) AS record_count
FROM Enrollment
WHERE student_id = 1
AND section_id = 1;

-- 测试3: 正常退课
CALL sp_drop_course(1, 1);
-- 检查选课记录
SELECT
    enrollment_id,
    student_id,
    section_id,
    status,
    dropped_at,
    attempt_no
FROM Enrollment
WHERE student_id = 1
AND section_id = 1;
-- 检查剩余名额
SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 1;

-- 测试4: 退课后重新选课是否复用原记录
CALL sp_enroll_course(1, 1);

-- 检查记录是否恢复
SELECT
    enrollment_id,
    student_id,
    section_id,
    status,
    dropped_at,
    attempt_no
FROM Enrollment
WHERE student_id = 1
AND section_id = 1;

-- 检查名额
SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 1;

-- 测试5: 课程班2满员
-- 学生1选课程班2唯一名额
CALL sp_enroll_course(1, 2);
-- 学生2选课程班2提示课程班满员
CALL sp_enroll_course(2, 2);

-- 检查课程班2的选课记录，预期：仅有学生甲一行记录，状态为 enrolling
SELECT student_id, section_id, status
FROM Enrollment
WHERE section_id = 2;

-- 检查课程班2的容量，预期：容量 1，已选 1，剩余 0
SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 2;

-- 测试 6：学生上课时间冲突
-- 前置条件：学生 1 已选课程班 1，占用 slot_id = 1
-- 课程班 4 也占用 slot_id = 1
-- 预期：因时间冲突拒绝选课

CALL sp_enroll_course(1, 4);

-- 预期：0，没有留下选课记录
SELECT COUNT(*) AS record_count
FROM Enrollment
WHERE student_id = 1
  AND section_id = 4;

-- 预期：容量 2，已选 0，剩余 2
SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 4;

-- 测试 7：修改授课教师时发生时间冲突
-- 前置条件：课程班 1、4 同学期、同时间段
-- 预期：触发器拒绝修改，提示教师授课时间冲突

UPDATE Section
SET instructor_id = 1
WHERE section_id = 4;

-- 预期：instructor_id 仍为 2
SELECT section_id, instructor_id
FROM Section
WHERE section_id = 4;

-- 测试 8：新增排课时发生教师时间冲突
-- 前置条件：课程班 1、2 都由教师 1 授课，属于同一学期
-- 课程班 1 已占用 slot_id = 1
-- 预期：触发器拒绝插入，提示教师授课时间冲突

INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (2, 1, 'A105');

-- 预期：只保留原来的排课，即 slot_id = 2、classroom = A102
SELECT section_id, slot_id, classroom
FROM SectionMeeting
WHERE section_id = 2;

-- 测试 9：未修先修课程，拒绝选课
-- 前置条件：学生 2 没有程序设计的合格成绩

-- 预期：返回缺少 CS101 的信息，而不是 OK
SELECT fn_check_prereq(2, 3) AS prereq_result;

-- 预期：提示先修条件不满足
-- 参数 3 是数据库第一班的 section_id
CALL sp_enroll_course(2, 3);

-- 预期：0，没有留下选课记录
SELECT COUNT(*) AS record_count
FROM Enrollment
WHERE student_id = 2
  AND section_id = 3;

-- 学生乙的历史成绩：程序设计 55 分，不及格
INSERT INTO Enrollment (
    student_id, section_id, status,
    final_grade, letter_grade, grade_point,
    attempt_no, enrolled_at, graded_at
)
VALUES (
    2, 5, 'failed',
    55, fn_letter_grade(55), fn_grade_point(55),
    1, '2026-03-02 09:00:00', '2026-07-10 18:00:00'
);

-- 测试 10：先修课程成绩不足
-- 前置条件：学生 2 的程序设计成绩为 55，要求至少 60
-- 预期：仍然指出缺少合格的 CS101 成绩

SELECT fn_check_prereq(2, 3) AS prereq_result;

-- 预期：因先修成绩不足，拒绝选课
CALL sp_enroll_course(2, 3);

-- 预期：0
SELECT COUNT(*) AS record_count
FROM Enrollment
WHERE student_id = 2
  AND section_id = 3;

-- 测试 11：先修成绩恰好达到门槛
-- 调整测试数据：55 分改为 60 分，成绩状态同步修改
UPDATE Enrollment
SET final_grade = 60,
    letter_grade = fn_letter_grade(60),
    grade_point = fn_grade_point(60),
    status = 'passed'
WHERE student_id = 2
  AND section_id = 5;

-- 预期：OK
SELECT fn_check_prereq(2, 3) AS prereq_result;

-- 预期：学生乙成功选择数据库第一班
CALL sp_enroll_course(2, 3);

-- 预期：一行记录，status = enrolling，attempt_no = 1
SELECT student_id, section_id, status, attempt_no
FROM Enrollment
WHERE student_id = 2
  AND section_id = 3;

-- 预期：容量 2，已选 1，剩余 1
SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 3;

-- 测试 12：已通过课程，未经审批不能重修
-- 前置条件：学生 2 已通过程序设计，且没有获批的重修申请
-- 预期：拒绝选课，提示需要重修审批

CALL sp_enroll_course(2, 1);

-- 预期：0，没有新增当前学期的选课记录
SELECT COUNT(*) AS record_count
FROM Enrollment
WHERE student_id = 2
  AND section_id = 1;

-- 预期：容量 2，已选 1，剩余 1
SELECT section_id, capacity, enrolled_count, available_seats
FROM vw_section_capacity
WHERE section_id = 1;

-- 测试 13：待审批的重修申请不能用于选课
-- 学生乙 student_id = 2，对应 account_id = 3
-- 申请重修课程 1，目标学期为 2

INSERT INTO ApprovalRequest (
    applicant_account_id,
    request_type,
    course_id,
    target_semester_id,
    status,
    note
)
VALUES (
    3,
    'retake',
    1,
    2,
    'pending',
    '测试：申请重修程序设计'
);

-- 查看申请，并记下 request_id
SELECT request_id, applicant_account_id,
       course_id, target_semester_id, status
FROM ApprovalRequest
WHERE applicant_account_id = 3
  AND course_id = 1
  AND target_semester_id = 2;

-- 审批未通过选课，仍被拒绝
CALL sp_enroll_course(2, 1);

-- 检查是否有选课记录，预期0
SELECT COUNT(*) AS record_count
FROM Enrollment
WHERE student_id = 2
  AND section_id = 1;

-- 测试14: 审核后重新选课
CALL sp_decide_request(1, 1, 'approved', '允许重修');

-- 确认申请已变为 approved
SELECT *
FROM ApprovalRequest
WHERE request_id = 1;

-- 审批通过后，重新选课
CALL sp_enroll_course(2, 1);

-- 查看是否有选课记录
SELECT *
FROM Enrollment
WHERE student_id = 2
  AND section_id = 1;

-- 查看课程班容量
SELECT *
FROM vw_section_capacity
WHERE section_id = 1;

-- 测试15: 已审批的申请不能重复审批
-- 申请1已被审批
CALL sp_decide_request(1, 1, 'rejected', '重新审批');
-- 检查审批1是否被修改
SELECT *
FROM ApprovalRequest
WHERE request_id = 1;

-- 测试16: 课程班非开放状态下禁止选课
-- 16.1 closed
CALL sp_enroll_course(2, 6);
-- 16.2 draft
UPDATE Section SET status = 'draft' WHERE section_id = 6;
CALL sp_enroll_course(2, 6);
-- 16.3 cancelled
UPDATE Section SET status = 'cancelled' WHERE section_id = 6;
CALL sp_enroll_course(2, 6);

-- 检查三次选课都没留下记录
SELECT *
FROM Enrollment
WHERE section_id = 6;

-- 开放该课程
UPDATE Section SET status = 'open' WHERE section_id = 6;

-- 检查课程容量
SELECT *
FROM vw_section_capacity
WHERE section_id = 6;

-- 测试 17：选课窗口检查
-- 保存原始时间，测试后恢复
SELECT registration_start, registration_end
INTO @test_old_reg_start, @test_old_reg_end
FROM Semester
WHERE semester_id = 2;

-- 窗口从明天开始
UPDATE Semester
SET registration_start = DATE_ADD(NOW(), INTERVAL 1 DAY),
    registration_end = DATE_ADD(NOW(), INTERVAL 7 DAY)
WHERE semester_id = 2;

-- 不在选课时间内选课被拒绝
CALL sp_enroll_course(2, 6);

-- 模拟选课窗口已经结束
UPDATE Semester
SET registration_start = DATE_SUB(NOW(), INTERVAL 7 DAY),
    registration_end = DATE_SUB(NOW(), INTERVAL 1 DAY)
WHERE semester_id = 2;

-- 预期：因不在选课时间内而拒绝
CALL sp_enroll_course(2, 6);

-- 恢复窗口，保证后续测试能正常进行
UPDATE Semester
SET registration_start = @test_old_reg_start,
    registration_end = @test_old_reg_end
WHERE semester_id = 2;

-- 两次失败均未留下选课记录
SELECT *
FROM Enrollment
WHERE student_id = 2
  AND section_id = 6;

-- 原窗口已恢复且当前允许选课
SELECT NOW() BETWEEN registration_start AND registration_end
       AS registration_open
FROM Semester
WHERE semester_id = 2;

-- 测试18: 非正常学籍禁止选课
-- 18.1 leave
UPDATE Student SET status = 'leave' WHERE student_id = 2;
CALL sp_enroll_course(2, 6);
-- 18.2 graduated
UPDATE Student SET status = 'graduated' WHERE student_id = 2;
CALL sp_enroll_course(2, 6);
-- 18.3 withdrawn
UPDATE Student SET status = 'withdrawn' WHERE student_id = 2;
CALL sp_enroll_course(2, 6);

-- 恢复正常学籍，供之后测试使用
UPDATE Student SET status = 'active' WHERE student_id = 2;
-- 检查学籍是否恢复
SELECT *
FROM Student
WHERE student_id = 2;
-- 选课失败没有留下任何记录
SELECT *
FROM Enrollment
WHERE student_id = 2
AND section_id = 6;

-- 测试 19：未排课的课程班禁止选课
-- 课程班 6 当前为 open，但本次暂时移除排课
DELETE FROM SectionMeeting
WHERE section_id = 6
  AND slot_id = 2;

-- 预期：没有结果
SELECT *
FROM SectionMeeting
WHERE section_id = 6;

-- 预期：提示课程班尚未排课，拒绝选课
CALL sp_enroll_course(2, 6);

-- 检查是否留下选课记录
SELECT *
FROM Enrollment
WHERE student_id = 2
AND section_id = 6;

-- 恢复原来排课
INSERT INTO SectionMeeting (
    section_id, slot_id, classroom
)
VALUES
    (6, 2, 'A106');

-- 检查是否恢复
SELECT *
FROM SectionMeeting
WHERE section_id = 6;

-- 测试20: 课表导出的最低学分限制
-- 学生2当前选课学分
SELECT fn_planned_credits(2, 2) AS planned_credits;
-- 学分不够，拒绝导出课表
CALL sp_export_timetable(2, 2);
-- 再选一门课，达到10学分
CALL sp_enroll_course(2, 6);
-- 查看学生2当前学分
SELECT fn_planned_credits(2, 2) AS planned_credits;
-- 再次导出课表
CALL sp_export_timetable(2, 2);

-- 测试21: 恰好40学分时仍允许导出课表
CALL sp_enroll_course(2, 7);
CALL sp_enroll_course(2, 8);
CALL sp_enroll_course(2, 9);

-- 查看学分
SELECT fn_planned_credits(2, 2) AS planned_credits;
-- 导出课表
CALL sp_export_timetable(2, 2);

-- 测试22: 超过40学分，拒绝选课
SELECT fn_planned_credits(2, 2) AS planned_credits;
CALL sp_enroll_course(2, 10);
-- 检查是否新增选课记录
SELECT *
FROM Enrollment
WHERE section_id = 10
AND student_id = 2;
-- 检查容量
SELECT *
FROM vw_section_capacity
WHERE section_id = 10;

-- 测试 23：成绩等级与绩点的边界
-- 只读测试，不修改现有成绩

SELECT
    score,
    fn_letter_grade(score) AS letter_grade,
    fn_grade_point(score) AS grade_point
FROM (
    SELECT 0.00 AS score
    UNION ALL SELECT 59.99
    UNION ALL SELECT 60.00
    UNION ALL SELECT 69.99
    UNION ALL SELECT 70.00
    UNION ALL SELECT 79.99
    UNION ALL SELECT 80.00
    UNION ALL SELECT 89.99
    UNION ALL SELECT 90.00
    UNION ALL SELECT 100.00
) AS test_scores
ORDER BY score;

SHOW CREATE PROCEDURE course_reg.sp_set_grade;

-- 测试 24：授课教师正常录入成绩
-- 教师 1 给学生 2 在课程班 1 的选课记录录入 90 分
CALL sp_set_grade(1, 2, 1, 90);

-- 检查成绩及派生字段
SELECT *
FROM Enrollment
WHERE student_id = 2
AND section_id = 1;
-- 检查课程通过后本学期的计划学分：36
SELECT fn_planned_credits(2, 2) AS planned_credits;

-- 测试 25：非授课教师不能修改成绩
-- 课程班 1 由教师 1 负责, 教师 2 录入分数
CALL sp_set_grade(2, 2, 1, 50);

-- 测试 26：非法成绩不能写入
-- 26.1：负数，预期拒绝
CALL sp_set_grade(1, 2, 1, -1);
-- 26.2：超过 100，预期拒绝
CALL sp_set_grade(1, 2, 1, 101);
-- 26.3：NULL，预期拒绝
CALL sp_set_grade(1, 2, 1, NULL);

-- 检查原成绩是否被修改
SELECT *
FROM Enrollment
WHERE section_id = 1
AND student_id = 2;

-- 测试 27：加权 GPA 与重修去重
-- 教师乙给数据结构第二班录入 80 分
CALL sp_set_grade(2, 2, 6, 80);
-- 教师乙给数据库第一班录入 70 分
CALL sp_set_grade(2, 2, 3, 70);
-- 预期：credits_counted = 10、credits_earned = 10、gpa = 3.10
SELECT *
FROM vw_student_gpa
WHERE student_id = 2;

-- 测试 28：重修成绩降低，仍取历史最佳成绩
CALL sp_set_grade(1, 2, 1, 55);
-- 预期：当前重修记录变为 failed、55、F、0.00
SELECT status, final_grade, letter_grade, grade_point
FROM Enrollment
WHERE student_id = 2
AND section_id = 1;

SELECT *
FROM vw_student_gpa
WHERE student_id = 2;

SELECT fn_calculate_gpa(2) AS gpa;

-- 恢复成绩，供后续视图测试使用
CALL sp_set_grade(1, 2, 1, 90);

-- 预期：3.10
SELECT fn_calculate_gpa(2) AS gpa;

-- 测试 29：成绩单保留各次修读历史
-- 只查看学生乙已经评分的记录
SELECT *
FROM vw_student_transcript
WHERE student_id = 2
AND status IN ('passed', 'failed')
ORDER BY course_code, attempt_no;

-- 测试 30：当前课表仅显示正在修读的课程
SELECT *
FROM vw_current_schedule
WHERE student_id = 2;

-- 测试 31：未完成必修课
-- 学生乙已通过三门必修课，预期：没有结果
SELECT *
FROM vw_missing_required_courses
WHERE student_id = 2;

-- 学生甲尚未通过任何课程，预期：三门都列出
SELECT *
FROM vw_missing_required_courses
WHERE student_id = 1;

-- 测试 32：学位学分进度
SELECT *
FROM vw_degree_progress
WHERE student_id = 2;

-- 测试 33：课程通过率
-- 教师甲给学生甲的数据结构班录入 50 分
CALL sp_set_grade(1, 1, 2, 50);

SELECT *
FROM vw_course_pass_rate;

-- 测试 34：GPA 分布
-- 先核对两名学生的 GPA
SELECT student_id, gpa
FROM vw_student_gpa
ORDER BY student_id;

SELECT *
FROM vw_gpa_distribution;

-- 测试 35：最佳成绩与重修标记
SELECT
    student_id,
    course_name,
    final_grade,
    retake_flag
FROM vw_student_completed_courses
WHERE student_id IN (1, 2)
ORDER BY student_id, course_id;

-- 测试 36：先修关系展示
SELECT *
FROM vw_course_prereq;
