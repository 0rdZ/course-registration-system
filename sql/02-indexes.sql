-- 02-indexes.sql
-- 创建常用查询索引
USE course_reg;

-- Enrollment
-- 查询学生当前选课
CREATE INDEX idx_enrollment_student_status
ON Enrollment (student_id, status);

-- 查询课程班的容量统计
CREATE INDEX idx_enrollment_section_status
ON Enrollment (section_id, status);

-- Account
-- 按角色/状态筛选
CREATE INDEX idx_account_role_status
ON Account (role, status);

-- Student
-- 按专业/学籍查询
CREATE INDEX idx_student_major_status
ON Student (major_id, status);

-- Course
-- 院系/类型查询
CREATE INDEX idx_course_dept_type
ON Course (department_id, course_type);

-- Section
-- 学期开课查询
CREATE INDEX idx_section_semester_course
ON Section (semester_id, course_id);

-- 教师课表查询
CREATE INDEX idx_section_instructor_semester
ON Section (instructor_id, semester_id);

-- ApprovalRequest
-- 待审批列表
CREATE INDEX idx_approval_status
ON ApprovalRequest (status, request_type);

-- 选课时查重修审批
CREATE INDEX idx_approval_course_sem
ON ApprovalRequest (course_id, target_semester_id, status);

-- GradeScale
-- 分数 -> 等级查找
CREATE INDEX idx_gradescale_range
ON GradeScale (min_score, max_score);


