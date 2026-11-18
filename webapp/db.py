"""Database connections and transaction boundaries for the web application."""

from contextlib import contextmanager
from hashlib import sha256

import pymysql
from flask import current_app, g, flash


PROCEDURES = {
    "sp_enroll_course", "sp_drop_course", "sp_set_grade",
    "sp_decide_request", "sp_export_timetable",
}


class UserError(Exception):
    """A validation error intended for display in the UI."""


def connect(database=True, dict_rows=True):
    cfg = current_app.config
    return pymysql.connect(
        host=cfg["DB_HOST"], port=cfg["DB_PORT"], unix_socket=cfg["DB_SOCKET"],
        user=cfg["DB_USER"], password=cfg["DB_PASSWORD"],
        database=cfg["DB_NAME"] if database else None, charset="utf8mb4",
        cursorclass=pymysql.cursors.DictCursor if dict_rows else pymysql.cursors.Cursor,
        autocommit=True, connect_timeout=5, read_timeout=20, write_timeout=20,
    )


def db():
    if "mysql" not in g:
        g.mysql = connect()
    return g.mysql


def close_db(_error):
    connection = g.pop("mysql", None)
    if connection is not None:
        connection.close()


def query(sql, args=()):
    with db().cursor() as cursor:
        cursor.execute(sql, args)
        return cursor.fetchall()


def first(sql, args=()):
    with db().cursor() as cursor:
        cursor.execute(sql, args)
        return cursor.fetchone()


def write(sql, args=()):
    with db().cursor() as cursor:
        cursor.execute(sql, args)
        return cursor.lastrowid


@contextmanager
def atomic():
    # 仅用于应用自行执行的多条 DML。已有存储过程自行提交，不能放在这里。
    connection = db()
    connection.begin()
    try:
        yield
        connection.commit()
    except BaseException:
        connection.rollback()
        raise


@contextmanager
def mutex(key):
    # MySQL 命名锁跨事务有效，适用于调用内部会 COMMIT 的存储过程。
    name = sha256(f'{current_app.config["DB_NAME"]}:{key}'.encode()).hexdigest()
    acquired = first("SELECT GET_LOCK(%s, 5) AS acquired", (name,))
    if acquired["acquired"] != 1:
        raise UserError("另一条操作正在处理，请稍后再试。")
    try:
        yield
    finally:
        first("SELECT RELEASE_LOCK(%s) AS released", (name,))


def procedure(name, *args):
    if name not in PROCEDURES:
        raise ValueError(f"Unknown procedure {name}")
    placeholders = ", ".join(["%s"] * len(args))
    with db().cursor() as cursor:
        cursor.execute(f"CALL {name}({placeholders})", args)
        rows = cursor.fetchall() if cursor.description else ()
        # PyMySQL 的 CALL 会保留额外结果集。清掉它们后可在同一连接继续查询。
        while cursor.nextset():
            pass
    return rows


def notify_error(exc):
    if isinstance(exc, UserError):
        flash(str(exc), "error")
        return
    code = exc.args[0] if exc.args else None
    messages = {
        1062: "已有相同的编号或记录，请核对后重试。",
        1142: "Web 应用连接 MySQL 的账号缺少此操作所需的权限，请检查数据库账号授权。",
        1143: "Web 应用连接 MySQL 的账号缺少字段写入权限，请检查数据库账号授权。",
        1290: "数据库当前处于只读模式，无法保存修改。",
        1205: "这条记录正在被处理，请稍后重试。",
        1213: "发生并发更新，请刷新后重试。",
        1451: "这条记录仍被其他数据引用，无法删除。",
        1452: "关联的数据已发生变化，请重新选择。",
        3819: "输入不符合数据库约束，请检查各字段。",
    }
    if code == 1644:
        flash(exc.args[1], "error")
    elif code in messages:
        flash(messages[code], "error")
    else:
        current_app.logger.exception("Database operation failed")
        flash("数据库操作失败，请稍后重试。", "error")
