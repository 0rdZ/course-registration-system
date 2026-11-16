"""Run the database tests in disposable MySQL schemas."""

import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from getpass import getpass
from pathlib import Path
import sys
from threading import Barrier
from uuid import uuid4

import pymysql


SQL_DIR = Path(__file__).resolve().parents[1] / "sql"
SETUP_SCRIPTS = (
    "01-schema.sql", "02-indexes.sql", "03-views.sql", "04-functions.sql",
    "05-procedures.sql", "06-triggers.sql", "90-seed.sql",
)
CAPACITY_ERROR = (1644, "选课失败：课程班容量已满")


def sql_statements(path):
    """Read the project's line-terminated SQL statements and DELIMITER directives."""
    delimiter = ";"
    pending = []
    for number, raw_line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = raw_line.strip()
        if not line or line.startswith("--"):
            continue
        if not pending and line.startswith("DELIMITER "):
            delimiter = line.split()[1]
            continue
        if not pending and line == "USE course_reg;":
            # The caller has already selected a disposable database.
            continue
        if not pending:
            start = number
        if line.endswith(delimiter):
            pending.append(raw_line.rstrip()[:-len(delimiter)])
            yield start, "\n".join(pending)
            pending.clear()
        else:
            pending.append(raw_line)
    if pending:
        raise RuntimeError(f"{path.name}:{start}: SQL 语句缺少结束符 {delimiter}")


def run_script(connection, name):
    with connection.cursor() as cursor:
        for line, statement in sql_statements(SQL_DIR / name):
            try:
                cursor.execute(statement)
                while True:
                    if cursor.description and cursor.description[0][0].lower() in ("result", "explain"):
                        for row in cursor.fetchall():
                            print(row[0].rstrip())
                    if not cursor.nextset():
                        break
            except pymysql.MySQLError as error:
                raise RuntimeError(f"{name}:{line}: {error}") from error


@contextmanager
def test_database(connection):
    name = f"course_reg_test_{uuid4().hex}"
    with connection.cursor() as cursor:
        cursor.execute(f"CREATE DATABASE `{name}` CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci")
        try:
            connection.select_db(name)
            for script in SETUP_SCRIPTS:
                run_script(connection, script)
            yield name
        finally:
            cursor.execute(f"DROP DATABASE `{name}`")


def unlocked_enroll(connection, cursor, start, student_id):
    # 测试对照：两个事务都读到容量后再写入，复现没有课程班锁的竞态。
    connection.begin()
    cursor.execute("""
        SELECT COUNT(*) FROM Enrollment WHERE section_id = 2 AND status = 'enrolling'
    """)
    enrolled, = cursor.fetchone()
    start.wait(timeout=10)
    if enrolled != 0:
        raise RuntimeError(f"无锁对照：学生 {student_id} 读到的占用人数为 {enrolled}，预期为 0")
    cursor.execute("""
        INSERT INTO Enrollment (student_id, section_id, status) VALUES (%s, 2, 'enrolling')
    """, (student_id,))
    connection.commit()
    return "成功"


def race(connection, options, database, locked):
    start = Barrier(2)

    def enroll(student_id):
        with pymysql.connect(database=database, **options) as worker, worker.cursor() as cursor:
            cursor.execute("SET SESSION TRANSACTION ISOLATION LEVEL REPEATABLE READ")
            if not locked:
                return unlocked_enroll(worker, cursor, start, student_id)

            start.wait(timeout=10)
            try:
                cursor.execute("CALL sp_enroll_course(%s, 2)", (student_id,))
                return "成功"
            except pymysql.MySQLError as error:
                if error.args == CAPACITY_ERROR:
                    return "满员"
                raise

    with ThreadPoolExecutor(max_workers=2) as workers:
        outcomes = list(workers.map(enroll, (1, 2)))

    with connection.cursor() as cursor:
        cursor.execute("""
            SELECT enrolled_count, available_seats FROM vw_section_capacity WHERE section_id = 2
        """)
        counts = cursor.fetchone()
        cursor.execute("DELETE FROM Enrollment WHERE section_id = 2")

    expected = (["成功", "满员"], (1, 0)) if locked else (["成功", "成功"], (2, -1))
    label = "并发抢最后一席" if locked else "无锁对照"
    if (sorted(outcomes), counts) != expected:
        raise RuntimeError(f"{label}：结果 {outcomes}，人数和剩余席位 {counts}，预期 {expected}")


def run_tests(options):
    with pymysql.connect(**options) as connection:
        with test_database(connection) as database:
            run_script(connection, "99-smoke.sql")
            for _ in range(5):
                race(connection, options, database, locked=True)
            print("并发抢最后一席通过，5 轮均为一人成功、一人满员")
            race(connection, options, database, locked=False)
            print("无锁对照通过，复现两人同时读到空位并超选")
            run_script(connection, "91-tests.sql")

        with test_database(connection):
            run_script(connection, "92-bulk-seed.sql")
            run_script(connection, "93-performance.sql")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default="localhost")
    parser.add_argument("--port", type=int, default=3306)
    parser.add_argument("--socket", help="Local MySQL Unix socket path")
    parser.add_argument("--user", default="root")
    parser.add_argument("--ask-password", action="store_true", help="Prompt for the MySQL password")
    args = parser.parse_args()

    try:
        run_tests({
            "host": args.host,
            "port": args.port,
            "unix_socket": args.socket,
            "user": args.user,
            "password": getpass("MySQL password: ") if args.ask_password else "",
            "charset": "utf8mb4",
            "autocommit": True,
            "connect_timeout": 10,
            "read_timeout": 60,
            "write_timeout": 30,
        })
    except (RuntimeError, pymysql.MySQLError) as error:
        print(error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
