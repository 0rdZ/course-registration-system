"""Shared input validation for both HTML forms and forged requests."""

from datetime import date, datetime, time
from decimal import Decimal, InvalidOperation

from .db import UserError


def text(raw, label, length, required=True):
    value = (raw or "").strip()
    if not value and required:
        raise UserError(f"请输入{label}。")
    if len(value) > length:
        raise UserError(f"{label}最多 {length} 个字符。")
    return value or None


def integer(raw, label, minimum=1, maximum=2147483647):
    if raw is None or not str(raw).isascii() or not str(raw).isdigit() or len(str(raw)) > 10:
        raise UserError(f"请选择有效的{label}。")
    value = int(raw)
    if not minimum <= value <= maximum:
        raise UserError(f"{label}必须在 {minimum} 到 {maximum} 之间。")
    return value


def decimal(raw, label, minimum, maximum, digits=2):
    try:
        value = Decimal(raw or "")
    except InvalidOperation as exc:
        raise UserError(f"请输入有效的{label}。") from exc
    if not value.is_finite() or not Decimal(str(minimum)) <= value <= Decimal(str(maximum)):
        raise UserError(f"{label}必须在 {minimum} 到 {maximum} 之间。")
    if value.as_tuple().exponent < -digits:
        raise UserError(f"{label}最多保留 {digits} 位小数。")
    return value


def choice(raw, label, options):
    if raw not in options:
        raise UserError(f"请选择有效的{label}。")
    return raw


def temporal(raw, label, kind, required=True):
    if not raw and not required:
        return None
    parser = {"date": date, "datetime-local": datetime, "time": time}[kind]
    try:
        result = parser.fromisoformat(raw or "")
        if getattr(result, "tzinfo", None) is not None:
            raise ValueError("Expected local date/time")
        return result
    except ValueError as exc:
        raise UserError(f"请输入有效的{label}。") from exc
