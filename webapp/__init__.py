"""Flask application factory."""

import os
import secrets
from pathlib import Path

import pymysql
from dotenv import load_dotenv
from flask import Flask, redirect, render_template, url_for
from flask_login import LoginManager, current_user
from flask_wtf.csrf import CSRFError, CSRFProtect

from .db import close_db


login_manager = LoginManager()
login_manager.login_view = "auth.login"
login_manager.login_message = "请先登录。"
login_manager.login_message_category = "info"
csrf = CSRFProtect()

DAYS = ("周一", "周二", "周三", "周四", "周五", "周六", "周日")
COURSE_TYPES = ("通识必修课", "专业必修课", "专业选修课", "全校选修课", "实践课")
STATUS = {
    "student": "学生", "instructor": "教师", "admin": "管理员",
    "active": "在用", "pending": "待审批", "disabled": "已停用", "inactive": "已停用",
    "leave": "休学", "graduated": "毕业", "withdrawn": "退学",
    "draft": "草稿", "open": "开放", "closed": "关闭", "cancelled": "取消",
    "enrolling": "修读中", "dropped": "已退课", "passed": "已通过", "failed": "未通过",
    "approved": "已批准", "rejected": "已驳回",
    "instructor_register": "教师注册", "retake": "重修申请",
    "required": "必修", "elective": "选修", "M": "男", "F": "女",
}


def create_app(config=None):
    load_dotenv(Path(__file__).with_name(".env"))
    app = Flask(__name__)
    app.config.from_mapping(
        SECRET_KEY=os.getenv("APP_SECRET_KEY") or secrets.token_hex(32),
        SESSION_COOKIE_HTTPONLY=True, SESSION_COOKIE_SAMESITE="Lax",
        SESSION_COOKIE_SECURE=os.getenv("APP_SECURE_COOKIE") == "1",
        MAX_CONTENT_LENGTH=64 * 1024,
        DB_NAME=os.getenv("APP_DB_NAME", "course_reg_web"),
        DB_HOST=os.getenv("APP_DB_HOST", "127.0.0.1"),
        DB_PORT=int(os.getenv("APP_DB_PORT", "3306")),
        DB_SOCKET=os.getenv("APP_DB_SOCKET") or None,
        DB_USER=os.getenv("APP_DB_USER", "root"),
        DB_PASSWORD=os.getenv("APP_DB_PASSWORD", ""),
    )
    if config:
        app.config.update(config)

    from . import admin, auth, demo, instructor, student

    login_manager.init_app(app)
    login_manager.user_loader(auth.load_user)
    csrf.init_app(app)
    app.teardown_appcontext(close_db)
    for module in (auth, student, instructor, admin):
        app.register_blueprint(module.bp)
    app.cli.add_command(demo.init_demo)
    app.cli.add_command(demo.seed_retake_demo)

    @app.get("/")
    def index():
        if not current_user.is_authenticated:
            return redirect(url_for("auth.login"))
        return redirect(auth.home_url(current_user))

    @app.context_processor
    def labels():
        return {"days": DAYS, "status_labels": STATUS}

    @app.errorhandler(CSRFError)
    def csrf_error(_exc):
        return render_template("error.html", title="表单已失效", detail="请返回页面刷新后重新提交。"), 400

    @app.errorhandler(403)
    @app.errorhandler(404)
    def http_error(exc):
        detail = "当前账号没有访问该页面的权限。" if exc.code == 403 else "该页面或记录不存在。"
        return render_template("error.html", title="无法访问", detail=detail), exc.code

    @app.errorhandler(pymysql.MySQLError)
    def db_error(exc):
        app.logger.error("MySQL request failed", exc_info=exc)
        # 数据库断开时，错误页不能再次尝试从数据库加载当前账号。
        return render_template("unavailable.html"), 503

    return app
