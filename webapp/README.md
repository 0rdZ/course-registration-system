# 课程注册与成绩管理 Web 应用

这是课程设计的程序手册。学生、教师和教务管理员通过浏览器操作。Flask 负责身份验证、角色权限和页面交互，MySQL 保留选课、成绩和审批的业务规则。

## 安装与运行

需要 Python 3.10+ 和 MySQL 8.0.18+。以下命令从仓库根目录运行。

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r webapp/requirements.txt
cp webapp/.env.example webapp/.env
python -c 'import secrets; print(secrets.token_hex(32))'
```

在 `webapp/.env` 中填写数据库连接参数，并将上一条命令生成的值填入 `APP_SECRET_KEY`。默认库名为 `course_reg_web`。本地 MySQL 使用 Unix 套接字时，可设置 `APP_DB_SOCKET=/tmp/mysql.sock`。

```bash
python -m flask --app webapp init-demo
python -m flask --app webapp run
```

`init-demo` 提示输入并确认演示密码，然后用现有 SQL 初始化一个新库，并为种子账号写入密码哈希。初始化需要建库和创建 SQL 对象的权限。同名数据库已存在时，命令会退出并保留原库；直接运行第二条命令即可继续使用已初始化的演示库。

在浏览器打开 <http://127.0.0.1:5000>，使用初始化时设置的密码登录。

| 角色 | 演示账号 |
| --- | --- |
| 学生 | `student01`、`student02` |
| 教师 | `teacher01`、`teacher02` |
| 教务管理员 | `admin01` |

如需接入已经安装好的数据库，在 `APP_DB_NAME` 指向该库并配置连接，直接启动服务。账户需要由注册流程创建，或已经拥有有效哈希。原测试种子中的占位哈希不能登录。

### 运行账号权限

演示初始化账号和应用运行账号可以分开。正式运行时，为应用账号授权目标库的 `SELECT` 和 `EXECUTE`，再按下表提供必要的表级或列级写入权限。初始化账号需要保留已有存储过程和视图的定义者权限。HTTPS 环境可设置 `APP_SECURE_COOKIE=1`。

| 对象 | 应用运行账号需要的写权限 |
| --- | --- |
| `Account` | `INSERT`，以及 `last_login_at` 和 `status` 的列级 `UPDATE` |
| `ApprovalRequest` | `INSERT` |
| `Department`、`Major`、`Student`、`Instructor`、`Course`、`Semester` | `INSERT`、`UPDATE`、`DELETE` |
| `Section`、`SectionMeeting`、`TimeSlot`、`CoursePrereq`、`CurriculumCourse`、`DegreeRequirement` | `INSERT`、`UPDATE`、`DELETE` |

选课和成绩写入通过已经定义的存储过程执行。应用运行账号无需直接写入 `Enrollment`。服务器从已登录账号解析学生或教师身份，每次请求核对角色，教师名单与成绩接口还核对课程班归属。

## 操作演示

1. **学生选课。** 用 `student01` 登录，选择秋季学期和程序设计第一班。右侧显示校验结果，确认后可以在「我的课表」退课。选择 4 学分的程序设计和 10 学分的学分测试课程一，可演示 10–40 学分的 CSV 导出限制。若选课窗口已结束，管理员可在「基础数据 → 学期」调整。
2. **教师录入成绩。** 用 `teacher01` 登录，进入程序设计第一班名单并录入成绩。学生重新登录后可查看成绩、GPA、已修课程和培养方案。教师在旧页面提交已经被更新的成绩时，应用会提示重新核对。这个检查对通过 Web 提交的修改生效。
3. **审批教师账号。** 在登录页提交教师注册申请。新账号可以登录查看状态，批准后可进入教师工作台。管理员在「基础数据 → 课程班」分配授课班。教师可维护联系方式等个人字段，院系由管理员维护。
4. **申请重修。** 使用 `student02` 登录，在「重修申请」选择「DEMO-RETAKE · 重修演示课程 / 重修演示学期」并提交。用 `admin01` 登录并批准，再以 `student02` 登录，从「课程选择」切换到重修演示学期，选择该班。初始化已准备好历史通过成绩与目标班。对于旧演示库，运行 `python -m flask --app webapp seed-retake-demo` 补齐这组数据，也可用该命令重新开放演示选课窗口。
5. **管理教学资料。** 管理员可维护院系、专业、课程、学期、学籍、教师、班级、节次、排课、先修和培养要求。列表支持按对应字段筛选，例如培养方案可按专业、课程、修读要求和建议学期组合查询。统计页读取课程通过率和 GPA 分布。数据库外键会阻止删除仍被引用的记录。

Web 的课程班席位包含修读中、已通过和未通过的学生。录分后席位仍被占用，退课才释放席位。此口径用于页面余量、Web 选课和管理员调整容量。直接运行原 SQL 脚本时，原有过程与视图仍按修读中的记录统计容量。

## 验证

运行原有数据库测试可按仓库的数据库设计文档执行。应用集成测试使用同一环境配置，在随机命名的独立 MySQL 库中执行注册审批、选退课、成绩权限、导出和管理功能，并在结束后移除测试库。测试账号需要创建和删除临时库的权限。

```bash
python -m unittest discover -s webapp/tests -v
```

个人报告由成员根据实际分工和贡献分别填写。
