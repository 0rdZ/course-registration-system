-- 01-schema.sql
-- 用途：创建课程注册表的表结构

USE course_reg;

CREATE TABLE Department (
    department_id INT PRIMARY KEY AUTO_INCREMENT,
    department_name VARCHAR(100) NOT NULL UNIQUE
);

CREATE TABLE Major (
    major_id INT PRIMARY KEY AUTO_INCREMENT,
    major_name VARCHAR(100) NOT NULL,   -- 同院系专业不可同名，不同院系专业可同名
    -- 外键
    department_id INT NOT NULL,
    total_min_credits DECIMAL(5,1) NOT NULL DEFAULT 160,
    CHECK (total_min_credits >= 0),     -- 毕业最低学分

    FOREIGN KEY (department_id) REFERENCES Department(department_id),
    UNIQUE (major_name, department_id)  -- 同院系专业不可同名
);

CREATE TABLE Account (
    account_id INT PRIMARY KEY AUTO_INCREMENT,
    username VARCHAR(50) NOT NULL UNIQUE,
    password_hash VARCHAR(255) NOT NULL,
    -- 角色：学生、教师、管理员
    role VARCHAR(20) NOT NULL,
    CHECK (role IN ('student', 'instructor', 'admin')),
    -- 账户状态：active、disabled、pending, 默认 active
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    CHECK (status IN ('active', 'disabled', 'pending')),
    -- 创建时间
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    -- 最后登陆时间
    last_login_at DATETIME NULL
);

CREATE TABLE Student (
    -- 学生 id
    student_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 学号
    student_number VARCHAR(20) NOT NULL UNIQUE,
    -- 姓名
    name VARCHAR(50) NOT NULL,
    -- 性别
    gender CHAR(1) NULL CHECK (gender IN ('M', 'F')),
    -- 出生日期
    date_of_birth DATE NULL,
    -- 联系方式
    contact_info VARCHAR(100) NULL,
    -- 外键：专业 id
    major_id INT NOT NULL,
    FOREIGN KEY (major_id) REFERENCES Major(major_id),
    -- 学籍状态
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    CHECK (status IN ('active', 'leave', 'graduated', 'withdrawn')),
    -- 外键：账户 id，允许先建档后开户
    account_id INT NULL UNIQUE,
    FOREIGN KEY (account_id) REFERENCES Account(account_id)
);

CREATE TABLE Instructor (
    -- 教师 id
    instructor_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 姓名
    name VARCHAR(50) NOT NULL,
    -- 性别
    gender CHAR(1) NULL CHECK (gender IN ('M', 'F')),
    -- 联系方式
    contact_info VARCHAR(100) NULL,
    -- 外键：学院 id
    department_id INT NOT NULL,
    FOREIGN KEY (department_id) REFERENCES Department(department_id),
    -- 状态
    status VARCHAR(20) NOT NULL DEFAULT 'pending',
    CHECK (status IN ('active', 'inactive', 'pending')),
    -- 外键：账户 id，允许先建档后开户
    account_id INT NULL UNIQUE,
    FOREIGN KEY (account_id) REFERENCES Account(account_id)
);

CREATE TABLE Course (
    -- 课程 id
    course_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 课程代码
    course_code VARCHAR(20) NOT NULL UNIQUE,
    -- 课程名称
    course_name VARCHAR(100) NOT NULL,
    -- 学分
    credits DECIMAL(3,1) NOT NULL CHECK (credits > 0 AND credits <= 10),
    -- 外键：开课学院 id
    department_id INT NOT NULL,
    FOREIGN KEY (department_id) REFERENCES Department(department_id),
    -- 课程类型
    course_type VARCHAR(30) NOT NULL,
    CHECK (course_type IN ('通识必修课', '专业必修课', '专业选修课', '全校选修课', '实践课')),
    -- 课程状态
    is_active BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE Semester (
    -- 学期 id
    semester_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 学年
    academic_year VARCHAR(9) NOT NULL,
    -- 学期
    term TINYINT NOT NULL CHECK (term IN (1, 2)), -- 1: 秋季学期, 2: 春季学期
    -- 学期名称
    semester_name VARCHAR(50) NOT NULL,
    -- 开始日期
    start_date DATE NOT NULL,
    -- 结束日期
    end_date DATE NOT NULL,
    -- 选课开始时间
    registration_start DATETIME NOT NULL,
    -- 选课结束时间
    registration_end DATETIME NOT NULL,
    -- 是否当前学期
    is_current BOOLEAN NOT NULL DEFAULT FALSE,
    -- 唯一约束：同一学年学期不能重复
    UNIQUE (academic_year, term),
    -- 检查约束：结束日期必须晚于开始日期
    CHECK (start_date < end_date AND registration_start <= registration_end),
    CHECK (is_current IN (0, 1))
);

-- 节次，单节一行
CREATE TABLE TimeSlot (
    -- 节次 id
    slot_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 星期几
    day_of_week TINYINT NOT NULL CHECK (day_of_week BETWEEN 1 AND 7),
    -- 第几节
    period_no TINYINT NOT NULL CHECK (period_no BETWEEN 1 AND 13),
    -- 开始时间
    start_time TIME NOT NULL,
    -- 结束时间
    end_time TIME NOT NULL,
    -- 唯一约束
    UNIQUE (day_of_week, period_no),
    -- 检查约束：结束时间必须晚于开始时间
    CHECK (start_time < end_time)
);

-- 课程班
CREATE TABLE Section (
    -- 课程班 id
    section_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 外键：课程 id
    course_id INT NOT NULL,
    FOREIGN KEY (course_id) REFERENCES Course(course_id),
    -- 外键：学期 id
    semester_id INT NOT NULL,
    FOREIGN KEY (semester_id) REFERENCES Semester(semester_id),
    -- 外键：教师 id
    instructor_id INT NOT NULL,
    FOREIGN KEY (instructor_id) REFERENCES Instructor(instructor_id),
    -- 班号
    section_code VARCHAR(10) NOT NULL,
    -- 最大容量
    capacity INT NOT NULL CHECK (capacity > 0),
    -- 课程班状态
    status VARCHAR(20) NOT NULL DEFAULT 'open',
    CHECK (status IN ('draft', 'open', 'closed', 'cancelled')),
    -- 唯一约束：同一学期同一课程班号不能重复
    UNIQUE (course_id, semester_id, section_code)
);

-- 上课安排：不支持周次
CREATE TABLE SectionMeeting (
    -- 外键：课程班 id，课程班被删除后，上课安排也会被删除
    section_id INT NOT NULL,
    FOREIGN KEY (section_id) REFERENCES Section(section_id) ON DELETE CASCADE,
    -- 外键：节次 id
    slot_id INT NOT NULL,
    FOREIGN KEY (slot_id) REFERENCES TimeSlot(slot_id),
    -- 上课地点
    classroom VARCHAR(50) NULL,
    -- 主键：课程班 id + 节次 id
    PRIMARY KEY (section_id, slot_id)
);

-- 成绩等级与绩点
CREATE TABLE GradeScale (
    -- 成绩等级
    letter_grade VARCHAR(2) PRIMARY KEY,
    -- 分数下限
    min_score DECIMAL(5,2) NOT NULL CHECK (min_score BETWEEN 0 AND 100),
    -- 分数上限
    max_score DECIMAL(5,2) NOT NULL CHECK (max_score BETWEEN 0 AND 100),
    -- 绩点
    grade_point DECIMAL(3,2) NOT NULL CHECK (grade_point BETWEEN 0 AND 4),
    -- 检查约束：分数下限必须小于分数上限
    CHECK (min_score < max_score)    
);

-- 选课记录
CREATE TABLE Enrollment (
    -- 选课记录 id
    enrollment_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 外键：学生 id
    student_id INT NOT NULL,
    FOREIGN KEY (student_id) REFERENCES Student(student_id),
    -- 外键：课程班 id
    section_id INT NOT NULL,
    FOREIGN KEY (section_id) REFERENCES Section(section_id),
    -- 选课状态
    status VARCHAR(20) NOT NULL CHECK (status IN ('enrolling', 'dropped', 'passed', 'failed')),
    -- 成绩
    final_grade DECIMAL(5,2) NULL CHECK(final_grade BETWEEN 0 AND 100),
    -- 字母等级
    letter_grade VARCHAR(2) NULL,
    FOREIGN KEY (letter_grade) REFERENCES GradeScale(letter_grade),
    -- 课程绩点
    grade_point DECIMAL(3,2) NULL CHECK (grade_point BETWEEN 0 AND 4),
    -- 同一课程第几次修读
    attempt_no INT NOT NULL DEFAULT 1 CHECK (attempt_no > 0),
    -- 选课时间
    enrolled_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    -- 退课时间
    dropped_at DATETIME NULL,
    -- 成绩录入时间
    graded_at DATETIME NULL,
    -- 约束: 防止同一学生重复选同一课程班
    UNIQUE (student_id, section_id),
    -- 约束：保证‘已/未通过’有最终成绩，其他状态没有成绩
    CHECK ((status IN ('passed', 'failed') AND final_grade IS NOT NULL AND letter_grade IS NOT NULL AND grade_point IS NOT NULL) OR
            (status IN ('enrolling', 'dropped') AND final_grade IS NULL AND letter_grade IS NULL AND grade_point IS NULL))
);

-- 课程先修要求
CREATE TABLE CoursePrereq (
    -- 目标课程
    course_id INT NOT NULL,
    FOREIGN KEY (course_id) REFERENCES Course(course_id) ON DELETE CASCADE,
    -- 先修课程
    prereq_course_id INT NOT NULL,
    FOREIGN KEY (prereq_course_id) REFERENCES Course(course_id) ON DELETE CASCADE,
    -- 先修最低成绩
    min_grade DECIMAL(5,2) NOT NULL DEFAULT 60 CHECK (min_grade BETWEEN 0 AND 100),
    -- 主键
    PRIMARY KEY(course_id, prereq_course_id),
    -- 约束：目标课程不能和先修课程相同
    CHECK (course_id <> prereq_course_id)
);

-- 培养方案课程
CREATE TABLE CurriculumCourse (
    -- 专业
    major_id INT NOT NULL,
    FOREIGN KEY (major_id) REFERENCES Major(major_id) ON DELETE CASCADE,
    -- 课程
    course_id INT NOT NULL,
    FOREIGN KEY (course_id) REFERENCES Course(course_id),
    -- 必修/选修
    requirement_type VARCHAR(10) NOT NULL CHECK (requirement_type IN ('required', 'elective')),
    -- 建议修读学期
    recommended_semester TINYINT NOT NULL CHECK (recommended_semester BETWEEN 1 AND 8),
    -- 主键
    PRIMARY KEY (major_id, course_id)
);

-- 学位学分要求
CREATE TABLE DegreeRequirement (
    -- 专业
    major_id INT NOT NULL,
    FOREIGN KEY (major_id) REFERENCES Major(major_id) ON DELETE CASCADE,
    -- 课程类别
    course_type VARCHAR(30) NOT NULL CHECK (course_type IN ('通识必修课', '专业必修课', '专业选修课', '全校选修课', '实践课')),
    -- 该类最低学分
    min_credits DECIMAL(5,1) NOT NULL CHECK (min_credits >= 0),
    -- 主键
    PRIMARY KEY (major_id, course_type)
);

-- 审批申请
CREATE TABLE ApprovalRequest (
    -- 申请 ID
    request_id INT PRIMARY KEY AUTO_INCREMENT,
    -- 申请人账户
    applicant_account_id INT NOT NULL,
    FOREIGN KEY (applicant_account_id) REFERENCES Account(account_id),
    -- 申请类型
    request_type VARCHAR(30) NOT NULL CHECK (request_type IN ('instructor_register', 'retake')),
    -- 重修课程（仅 retake）
    course_id INT NULL,
    FOREIGN KEY (course_id) REFERENCES Course(course_id),
    -- 目标学期（仅 retake）
    target_semester_id INT NULL,
    FOREIGN KEY (target_semester_id) REFERENCES Semester(semester_id),
    -- 审批状态
    status VARCHAR(20) NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    -- 审批人
    decided_by INT NULL,
    FOREIGN KEY (decided_by) REFERENCES Account(account_id),
    -- 审批时间
    decided_at DATETIME NULL,
    -- 审批备注
    note VARCHAR(255) NULL,
    -- 申请时间
    created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
    -- 类型一致约束：instructor_register, retake 
    CHECK ((request_type='instructor_register' AND course_id IS NULL AND target_semester_id IS NULL) OR
            (request_type='retake' AND course_id IS NOT NULL AND target_semester_id IS NOT NULL)),
    -- 状态一致约束
    CHECK ((status='pending' AND decided_by IS NULL AND decided_at IS NULL) OR
            (status IN ('approved', 'rejected') AND decided_by IS NOT NULL AND decided_at IS NOT NULL))
);





