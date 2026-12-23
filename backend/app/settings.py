"""配置模型：默认值、深合并、类型归一、校验（TAS 7.2 / PRD 4.9）。

三条约定：
1. 默认值只在 `backend/config/default.json`，代码里不再写第二份；
2. 配置按顶层段存储，PUT 支持局部提交（深合并），不会把未提交的段清空；
3. 校验分离「阻断错误」与「告警」：数据源目录暂时不可见只告警，不拦截保存
   （用户可能先配路径再插外置盘，PRD DATA-009 要求显示异常而非拒绝保存）。
"""

from __future__ import annotations

import copy
import json
from datetime import datetime
from pathlib import Path
from typing import Any

from app.paths import DEFAULT_CONFIG_PATH

# 改这些键需要重启进程才能生效（TAS 5.1 端口不得写死、需冲突检测）。
RESTART_REQUIRED_FIELDS = frozenset({"service.port", "service.host", "logging.max_bytes", "logging.backup_count"})

PATH_FIELDS: dict[str, str] = {
    "workspace.vault_path": "Obsidian Vault",
    "workspace.notes_dir": "笔记目录",
    "workspace.content_dir": "文案目录",
    "workspace.inspiration_dir": "灵感目录",
    "workspace.material_dir": "素材目录",
}

LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})


def load_defaults(path: Path | None = None) -> dict[str, Any]:
    target = path or DEFAULT_CONFIG_PATH
    with open(target, "r", encoding="utf-8") as handle:
        data = json.load(handle)
    if not isinstance(data, dict):
        raise ValueError(f"默认配置必须是 JSON 对象：{target}")
    return data


def deep_merge(base: dict[str, Any], patch: dict[str, Any]) -> dict[str, Any]:
    """递归合并；patch 中显式 null 表示「清空为默认」而不是删除键。"""
    result = copy.deepcopy(base)
    for key, value in patch.items():
        if isinstance(value, dict) and isinstance(result.get(key), dict):
            result[key] = deep_merge(result[key], value)
        else:
            result[key] = copy.deepcopy(value)
    return result


def normalize(raw: dict[str, Any], defaults: dict[str, Any] | None = None) -> dict[str, Any]:
    """补默认值 + 强制类型；未知顶层段保留（前向兼容，写入方自己负责）。"""
    base = defaults or load_defaults()
    merged = deep_merge(base, raw)
    merged["service"] = merged.get("service") or {}
    merged["workspace"] = merged.get("workspace") or {}
    merged["polling"] = merged.get("polling") or {}
    merged["calendar"] = merged.get("calendar") or {}
    merged["tasks"] = merged.get("tasks") or {}
    merged["logging"] = merged.get("logging") or {}
    merged["security"] = merged.get("security") or {}

    service = merged["service"]
    service["port"] = _as_int(service.get("port"), base["service"]["port"])
    service["host"] = str(service.get("host") or "127.0.0.1")

    workspace = merged["workspace"]
    ignore_raw = workspace.get("ignore_dirs")
    if isinstance(ignore_raw, str):
        ignore_items: list[Any] = ignore_raw.replace(",", "\n").splitlines()
    elif isinstance(ignore_raw, (list, tuple)):
        ignore_items = list(ignore_raw)
    else:
        ignore_items = []
    ignore_items_text: list[str] = []
    for item in ignore_items:
        text = str(item).strip().strip("/")
        if text and text not in ignore_items_text:
            ignore_items_text.append(text)
    workspace["ignore_dirs"] = ignore_items_text
    for key, value in list(workspace.items()):
        if key == "ignore_dirs":
            continue
        workspace[key] = str(value or "").strip()

    polling = merged["polling"]
    polling["vault_poll_seconds"] = _as_int(polling.get("vault_poll_seconds"), 30, floor=5)
    polling["auto_refresh_seconds"] = _as_int(polling.get("auto_refresh_seconds"), 60, floor=5)

    calendar = merged["calendar"]
    for key in ("start_date", "end_date", "write_calendar"):
        calendar[key] = str(calendar.get(key) or "").strip()
    calendar["forward_days"] = _as_int(calendar.get("forward_days"), 90, floor=0, ceiling=3650)
    names_raw = calendar.get("names")
    if isinstance(names_raw, str):
        names_items: list[Any] = names_raw.replace(",", "\n").replace("，", "\n").splitlines()
    elif isinstance(names_raw, (list, tuple)):
        names_items = list(names_raw)
    else:
        names_items = []
    names: list[str] = []
    for item in names_items:
        text = str(item).strip()
        if text and text not in names:
            names.append(text)
    calendar["names"] = names

    for task_id, task_value in list(merged["tasks"].items()):
        if not isinstance(task_value, dict):
            merged["tasks"][task_id] = {"enabled": False, "interval_seconds": 300}
            continue
        task_value["enabled"] = bool(task_value.get("enabled", False))
        task_value["interval_seconds"] = _as_int(task_value.get("interval_seconds"), 300, floor=30)

    logging_section = merged["logging"]
    logging_section["level"] = str(logging_section.get("level") or "INFO").upper()
    logging_section["max_bytes"] = _as_int(logging_section.get("max_bytes"), 5 * 1024 * 1024, floor=64 * 1024)
    logging_section["backup_count"] = _as_int(logging_section.get("backup_count"), 3, floor=0, ceiling=20)

    merged["security"] = {"require_token": bool(merged["security"].get("require_token", True))}
    return merged


def validate(config: dict[str, Any], *, check_paths: bool = True) -> tuple[list[dict[str, str]], list[dict[str, str]]]:
    """返回 (errors, warnings)。errors 阻断保存，warnings 仅提示。"""
    errors: list[dict[str, str]] = []
    warnings: list[dict[str, str]] = []

    port = config["service"]["port"]
    if not 1024 <= port <= 65535:
        errors.append({"field": "service.port", "message": "端口需在 1024–65535 之间"})

    host = str(config["service"]["host"]).strip().lower()
    if host not in LOOPBACK_HOSTS:
        errors.append({"field": "service.host", "message": "仅允许本机访问，请更换为本机地址"})

    if config["polling"]["vault_poll_seconds"] < 5:
        errors.append({"field": "polling.vault_poll_seconds", "message": "轮询间隔不得小于 5 秒"})
    if config["polling"]["auto_refresh_seconds"] < 5:
        errors.append({"field": "polling.auto_refresh_seconds", "message": "自动刷新间隔不得小于 5 秒"})

    if config["logging"]["level"] not in {"DEBUG", "INFO", "WARNING", "ERROR"}:
        errors.append({"field": "logging.level", "message": "日志级别需为 DEBUG / INFO / WARNING / ERROR"})

    calendar = config["calendar"]
    parsed_dates: dict[str, datetime] = {}
    for key, label in (("start_date", "日历同步开始日期"), ("end_date", "日历同步结束日期")):
        value = str(calendar.get(key) or "")
        if not value:
            continue
        try:
            parsed_dates[key] = datetime.strptime(value, "%Y-%m-%d")
        except ValueError:
            errors.append({"field": f"calendar.{key}", "message": f"{label}格式应为 YYYY-MM-DD"})
    if "start_date" in parsed_dates and "end_date" in parsed_dates:
        if parsed_dates["start_date"] >= parsed_dates["end_date"]:
            errors.append({"field": "calendar.start_date", "message": "日历同步开始日期需早于结束日期"})
    if not 0 <= calendar["forward_days"] <= 3650:
        errors.append({"field": "calendar.forward_days", "message": "日历同步向前天数需在 0–3650 之间"})

    if check_paths:
        for field, label in PATH_FIELDS.items():
            value = _dig(config, field)
            if not value:
                warnings.append({"field": field, "message": f"{label}尚未配置"})
                continue
            path = Path(value).expanduser()
            if not path.exists():
                warnings.append({"field": field, "message": f"{label}不存在：{value}"})
            elif not path.is_dir():
                errors.append({"field": field, "message": f"{label}需要填写有效的文件夹路径"})
            elif not _readable(path):
                errors.append({"field": field, "message": f"{label}不可读：{value}"})

    return errors, warnings


def diff_paths(before: dict[str, Any], after: dict[str, Any], prefix: str = "") -> list[str]:
    """扁平化差异键，用于判断哪些改动需要重启。"""
    changed: list[str] = []
    keys = set(before) | set(after)
    for key in keys:
        path = f"{prefix}.{key}" if prefix else key
        old, new = before.get(key), after.get(key)
        if isinstance(old, dict) and isinstance(new, dict):
            changed.extend(diff_paths(old, new, path))
        elif old != new:
            changed.append(path)
    return changed


def collect_paths(config: dict[str, Any]) -> dict[str, str]:
    return {field: _dig(config, field) for field in PATH_FIELDS}


def _dig(config: dict[str, Any], dotted: str) -> Any:
    node: Any = config
    for part in dotted.split("."):
        if not isinstance(node, dict):
            return None
        node = node.get(part)
    return node


def _as_int(value: Any, fallback: int, *, floor: int | None = None, ceiling: int | None = None) -> int:
    try:
        number = int(value)
    except (TypeError, ValueError):
        number = fallback
    if floor is not None:
        number = max(floor, number)
    if ceiling is not None:
        number = min(ceiling, number)
    return number


def _readable(path: Path) -> bool:
    import os

    return os.access(path, os.R_OK)
