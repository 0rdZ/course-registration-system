# 大学课程注册与成绩管理系统

本项目为数据库课程设计，使用 MySQL 8.0 管理学籍、开课、修读与成绩数据，使用 Flask 提供学生、教师和教务管理员三类操作入口。系统在提交选课时校验先修成绩、时间冲突、班级容量和计划学分，并保留跨学期的修读与成绩记录。

## 运行环境

| 项目 | 要求 |
| --- | --- |
| 操作系统 | Windows、macOS 或 Linux |
| Python | 3.10 或更高版本 |
| 数据库 | MySQL 8.0.18 或更高版本，服务已启动 |
| 浏览器 | 用于访问本机 Web 页面 |

## 本地启动

以下命令都在包含本 README、`webapp` 和 `tests` 的项目根目录执行。首次运行依次完成第 1–3 步。再次运行时，保持 MySQL 服务开启，直接执行第 3 步的 Web 启动命令。

### 1. 按操作系统安装依赖

**Windows（PowerShell）**

在文件资源管理器打开项目根目录，在地址栏输入 `powershell` 并回车。命令直接调用虚拟环境中的 Python。如果系统只有 `python` 命令，可将第一行的 `py -3` 换为 `python`，并确认其版本为 3.10 或更高。

```powershell
py -3 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r webapp/requirements.txt
if (!(Test-Path webapp/.env)) { Copy-Item webapp/.env.example webapp/.env }
notepad webapp/.env
```

**macOS 和 Linux（终端）**

进入项目根目录后执行以下命令，然后用文本编辑器打开 `webapp/.env`。

```bash
python3 -m venv .venv
.venv/bin/python -m pip install -r webapp/requirements.txt
test -f webapp/.env || cp webapp/.env.example webapp/.env
```

### 2. 填写 MySQL 连接信息

在 `webapp/.env` 中将 `APP_DB_USER` 和 `APP_DB_PASSWORD` 填为本机已有的 MySQL 用户名和密码，保存文件。默认连接 `127.0.0.1:3306`，演示库名为 `course_reg_web`。如果 MySQL 使用其他端口，修改 `APP_DB_PORT`。macOS 或 Linux 使用 Unix 套接字时，可填写 `APP_DB_SOCKET`。

例如，本机使用 `root` 账号时可按下面的格式填写，将 `your_mysql_password` 替换为实际密码。

```dotenv
APP_DB_NAME=course_reg_web
APP_DB_HOST=127.0.0.1
APP_DB_PORT=3306
APP_DB_USER=root
APP_DB_PASSWORD="your_mysql_password"
APP_SECRET_KEY=
APP_SECURE_COOKIE=0
```

`APP_SECRET_KEY` 是 Flask 的会话签名密钥，本机验收可留空。应用启动时会自动生成，重启后重新登录即可。

### 3. 初始化演示库并启动

**首次运行**时，依次执行对应平台的两行命令。`init-demo` 会建库并导入数据，MySQL 账号需要建库及创建表、视图、函数、存储过程和触发器的权限。按提示输入两次自选的 **网页演示密码**（8–128 个字符，输入时不回显），供五个演示账号共用。

**Windows（PowerShell）**

```powershell
.\.venv\Scripts\python.exe -m flask --app webapp init-demo
.\.venv\Scripts\python.exe -m flask --app webapp run
```

**macOS 和 Linux**

```bash
.venv/bin/python -m flask --app webapp init-demo
.venv/bin/python -m flask --app webapp run
```

初始化成功后再执行启动命令。保持终端打开，访问 [本机教务系统](http://127.0.0.1:5000)，用下列账号和初始化时设置的网页演示密码登录。

| 角色 | 演示账号 |
| --- | --- |
| 学生 | `student01`、`student02` |
| 教师 | `teacher01`、`teacher02` |
| 教务管理员 | `admin01` |

MySQL 密码用于应用连接数据库，网页演示密码用于浏览器登录。请记录初始化时自行设置的网页演示密码。

按 `Ctrl+C` 停止服务。**再次启动**时，只执行本平台最后一行（以 `webapp run` 结尾）。如果想从头演示并保留已有数据，将 `APP_DB_NAME` 改为新的库名（例如 `course_reg_demo2`），再执行初始化和启动两行命令。

## 演示验收

以下顺序以新初始化的演示库为起点。

| 登录账号 | 操作 | 预期结果 |
| --- | --- | --- |
| 学生 `student01` | 在秋季学期选择「程序设计」01 班，再选择「学分测试课程一」 | 计划学分为 4 时可预览草稿，增至 14 后可导出正式课表 `timetable.csv` |
| 教师 `teacher01`，再切回 `student01` | 在「程序设计」的「名单与成绩」中为测试学生甲录入 92.50 分，再打开学生成绩单 | 成绩单显示 A、课程绩点 4.00，可导出 `transcript.csv` |
| 学生 `student02` → 管理员 `admin01` → 学生 `student02` | 提交「重修演示课程」的申请，在「审批中心」批准，再进入「重修演示学期」选课 | 审批授予目标学期的重修资格，学生提交选课后生成新的修读记录 |
| 教师 `teacher02` | 查看授课班列表，与 `teacher01` 的列表对照 | 两个账号分别显示各自的授课班 |
| 管理员 `admin01` | 查看「成绩统计」及「教务管理 → 基础数据」 | 可查看按学期汇总的通过率、GPA 分布及课程班设置 |

## 自动化测试

先完成“本地启动”的第 1、2 步并保持 MySQL 服务运行。在项目根目录依次执行对应平台的两条测试命令。测试自行创建随机命名的临时数据库，并在正常结束时清理，因此 MySQL 账号还需要删库权限。Web 集成测试通过 Flask 测试客户端运行，可直接执行。

**Windows（PowerShell）**

```powershell
.\.venv\Scripts\python.exe -m unittest discover -s webapp/tests -v
.\.venv\Scripts\python.exe tests/run.py --host 127.0.0.1 --port 3306 --user root --ask-password
```

**macOS 和 Linux**

```bash
.venv/bin/python -m unittest discover -s webapp/tests -v
.venv/bin/python tests/run.py --host 127.0.0.1 --port 3306 --user root --ask-password
```

1. **Web 集成测试**读取 `webapp/.env` 的连接配置，自行准备测试账号，覆盖注册审批、角色权限、选退课、录分和导出。末尾显示 `OK` 即通过。
2. **数据库测试**从命令行读取连接参数。请将第二条命令的主机、端口和 `root` 换成本机实际值，在 `MySQL password:` 提示处输入该 MySQL 用户的密码。使用 Unix 套接字时可加上 `--socket` 和套接字路径。测试覆盖业务规则、并发抢最后一个名额和 50,000 条选课记录的查询计划。测试结束后立即检查退出码，PowerShell 输入 `$LASTEXITCODE`，macOS 或 Linux 输入 `echo $?`，结果为 `0` 即通过。

两项测试使用各自的临时数据库。数据库测试的连接参数需要单独填写，`webapp/.env` 中的连接配置供 Web 应用及 Web 集成测试使用。

## 常见问题

| 现象 | 处理方法 |
| --- | --- |
| 提示无法连接 MySQL，或出现 `2003` 错误 | 确认 MySQL 服务已启动，核对主机和端口 |
| 出现 `Access denied` 或 `1045` 错误 | 核对 MySQL 用户名、密码及该账号允许连接的主机 |
| 初始化提示数据库已存在 | 已初始化的演示库可直接启动 Web 应用。需要全新数据时，将 `APP_DB_NAME` 改为新的、以 `course_reg_` 开头的库名，再初始化 |
| 提示缺少 `flask`、`pymysql` 等模块 | 在项目根目录重新执行本平台的依赖安装命令，并使用 `.venv` 中的 Python 启动 |
| 默认的 `5000` 端口被占用 | 在 Web 启动命令末尾加 `--port 5001`，然后访问 `http://127.0.0.1:5001` |

## 手工重建数据库

`sql/00-reset.sql` 用于手工重建固定名称的 `course_reg` 数据库，执行会删除该库的既有数据。演示和自动化测试均可通过上面的命令完成。
