"""首次启动初始化、运行环境自检、旧版本配置检测（PRD 4.1 APP-003/004/005，TAS 7.3）。

三件事，边界严格分开：

1. **初始化（APP-003）**：只做建目录、建库、写 meta、生成 Token 这些幂等动作。
   第二次启动不再重复执行，`meta.first_run_at` 存在即视为已初始化过。
2. **自检（APP-004）**：只读探测程序资源与运行依赖，产出一份可展示的清单。
   自检不修任何东西——修复动作必须由用户显式触发（改配置、换端口等）。
3. **旧配置（APP-005）**：扫描旧项目 `WayneOS_Data/config/settings.yaml`，
   读出来映射成新配置段并出报告。**原文件一个字都不改**，也不移动任何
   Obsidian 文件（TAS 7.1：Vault 不迁移、不复制、不移动）。

不引入 PyYAML：后端坚持零三方依赖（TAS 3.3），所以这里带一个只认「顶层
标量 + 顶层列表」的极简 YAML 读取器，够读旧 settings.yaml，读到嵌套结构就跳过。
"""

from __future__ import annotations

import json
import os
import socket
import stat
import sys
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import TYPE_CHECKING, Any

from app import APP_VERSION
from app import settings as settings_module
from app.database import SCHEMA_VERSION
from app.paths import BACKEND_ROOT, DEFAULT_CONFIG_PATH

if TYPE_CHECKING:  # 仅用于类型提示，避免 application ↔ setup 循环导入
    from app.application import Application

MIN_PYTHON = (3, 9)

#: 旧 settings.yaml 顶层键 → 新配置字段。只映射语义确定、可自动校验的键。
LEGACY_KEY_MAP: dict[str, tuple[str, str]] = {
    "vault_path": ("workspace.vault_path", "Obsidian Vault 路径"),
    "ignore_dirs": ("workspace.ignore_dirs", "Vault 忽略目录"),
    "port": ("service.port", "服务端口"),
    "vault_poll_seconds": ("polling.vault_poll_seconds", "Vault 轮询间隔"),
    "rules_poll_seconds": ("tasks.vault_index.interval_seconds", "规则轮询 → Vault 索引间隔"),
    "auto_refresh_seconds": ("polling.auto_refresh_seconds", "界面自动刷新间隔"),
    "calendar_sync_seconds": ("tasks.calendar_sync.interval_seconds", "系统日历自动同步间隔"),
    "calendar_start_date": ("calendar.start_date", "日历同步开始日期"),
    "calendar_end_date": ("calendar.end_date", "日历同步结束日期"),
    "calendar_names": ("calendar.names", "日历白名单"),
    "calendar_forward_days": ("calendar.forward_days", "日历同步向前天数"),
    "event_write_calendar": ("calendar.write_calendar", "日历写入目标"),
}

#: 认得但不自动迁移的键：统一返回用户可理解的说明，技术原因只留文档。
_LEGACY_DEFERRED_REASON = "当前版本暂不支持自动迁移，可稍后手动设置"
LEGACY_KEY_DEFERRED: dict[str, str] = {
    key: _LEGACY_DEFERRED_REASON
    for key in (
        "scan_on_start",
        "task_write_path",
        "wx_spec_path",
        "learn_lessons_path",
        "learn_system_path",
        "learn_calendar",
        "learn_forget_days",
        "briefing_time",
        "plan_sync_time",
        "photo_sync_time",
        "photo_calendar",
        "photo_keywords",
        "photo_platforms",
        "task_append_date",
        "content_center_types",
        "ai",
        "share",
    )
}

_FIELD_RANGES: dict[str, tuple[int, int]] = {
    "service.port": (1024, 65535),
    "polling.vault_poll_seconds": (5, 86400),
    "polling.auto_refresh_seconds": (5, 86400),
    "tasks.vault_index.interval_seconds": (30, 86400),
    "tasks.calendar_sync.interval_seconds": (60, 86400),
    "calendar.forward_days": (0, 3650),
}

_LEGACY_SECTION_LABELS: dict[str, str] = {
    "briefing": "简报",
    "notes": "笔记",
    "calendar": "日历",
    "index": "索引",
    "launcher": "启动器",
    "logs": "日志",
    "reminders.json": "提醒",
    "notes_index.json": "笔记索引",
    "wx": "公众号",
    "themes": "主题",
    "share": "分享",
    "status": "状态",
}


def _now() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


def _iso(timestamp: float) -> str:
    return datetime.fromtimestamp(timestamp).astimezone().isoformat(timespec="seconds")


def _dig(node: Any, dotted: str) -> Any:
    current: Any = node
    for part in dotted.split("."):
        if not isinstance(current, dict):
            return None
        current = current.get(part)
    return current


def _set_path(target: dict[str, Any], dotted: str, value: Any) -> None:
    parts = dotted.split(".")
    current = target
    for part in parts[:-1]:
        child = current.get(part)
        if not isinstance(child, dict):
            child = {}
            current[part] = child
        current = child
    current[parts[-1]] = value



# ---------------------------------------------------------------- APP-003 首次启动


def record_boot(db: Any) -> dict[str, Any]:
    """记录一次启动；返回首次启动判定。幂等：重复调用只是累加 boot_count。"""
    first_run = db.meta_get("first_run_at") is None
    now = _now()
    try:
        boot_count = int(db.meta_get("boot_count") or 0) + 1
    except (TypeError, ValueError):
        boot_count = 1

    pairs = {
        "last_boot_at": now,
        "boot_count": str(boot_count),
        "last_boot_version": APP_VERSION,
    }
    if first_run:
        pairs["first_run_at"] = now
        pairs["first_run_version"] = APP_VERSION
    db.meta_set_many(pairs)

    return {
        "first_run": first_run,
        "first_run_at": db.meta_get("first_run_at"),
        "boot_count": boot_count,
        "last_boot_at": now,
    }


def mark_initialized(db: Any) -> str:
    """初始化全部就绪（目录/库/配置/Token/调度器）后落一个完成标记，只写一次。"""
    existing = db.meta_get("init_completed_at")
    if existing:
        return existing
    now = _now()
    db.meta_set_many(
        {
            "init_completed_at": now,
            "init_completed_version": APP_VERSION,
            "init_schema_version": str(SCHEMA_VERSION),
        }
    )
    return now


def onboarding_state(db: Any) -> dict[str, Any]:
    """APP-006：首次配置引导完成状态（存 meta，跨重启保留）。"""
    return {
        "completed": db.meta_get("onboarding_completed_at") is not None,
        "completed_at": db.meta_get("onboarding_completed_at"),
        "completed_version": db.meta_get("onboarding_completed_version"),
        "source": db.meta_get("onboarding_source"),
    }


def complete_onboarding(db: Any, *, source: str = "app") -> dict[str, Any]:
    """标记首次配置引导完成。幂等：重复调用保留第一次的完成时间，只刷新来源。"""
    now = _now()
    existing = db.meta_get("onboarding_completed_at")
    pairs = {
        "onboarding_completed_version": APP_VERSION,
        "onboarding_source": source,
    }
    if not existing:
        pairs["onboarding_completed_at"] = now
    db.meta_set_many(pairs)
    return onboarding_state(db)


# ---------------------------------------------------------------- APP-004 环境自检


@dataclass
class Check:
    id: str
    label: str
    status: str  # ok | warn | fail
    detail: str
    hint: str = ""

    def as_dict(self) -> dict[str, str]:
        return {
            "id": self.id,
            "label": self.label,
            "status": self.status,
            "detail": self.detail,
            "hint": self.hint,
        }


def run_checks(app: "Application") -> dict[str, Any]:
    """跑一遍运行环境自检。返回结构固定，前端与原生层直接渲染。"""
    items: list[Check] = [
        _check_python(),
        _check_layout(),
        _check_frontend(app),
        _check_data_dir(app),
        _check_database(app),
        _check_logs(app),
        _check_token(app),
        _check_port(app),
    ]
    fails = [item for item in items if item.status == "fail"]
    warns = [item for item in items if item.status == "warn"]
    return {
        "ok": not fails,
        "checked_at": _now(),
        "app_version": APP_VERSION,
        "summary": {
            "total": len(items),
            "ok": len(items) - len(fails) - len(warns),
            "warn": len(warns),
            "fail": len(fails),
        },
        "items": [item.as_dict() for item in items],
    }


def _check_python() -> Check:
    if sys.version_info[:2] >= MIN_PYTHON:
        return Check("python_runtime", "运行环境", "ok", "运行环境正常")
    return Check(
        "python_runtime",
        "运行环境",
        "fail",
        "运行环境未达到最低要求",
        "请重新安装应用，使用安装包内置的运行环境",
    )


def _check_layout() -> Check:
    missing: list[str] = []
    if not (BACKEND_ROOT / "main.py").is_file():
        missing.append("backend/main.py")
    if not DEFAULT_CONFIG_PATH.is_file():
        missing.append("backend/config/default.json")
    if missing:
        return Check(
            "program_layout",
            "程序文件",
            "fail",
            "程序文件不完整",
            "安装包可能不完整，建议重新安装",
        )
    return Check("program_layout", "程序文件", "ok", "程序文件完整")


def _check_frontend(app: "Application") -> Check:
    base = app.paths.frontend_dir
    required = (
        "index.html",
        os.path.join("css", "style.css"),
        os.path.join("js", "app.js"),
        os.path.join("js", "theme.js"),
        os.path.join("js", "view.js"),
        os.path.join("page", "briefing.html"),
    )
    missing = [name for name in required if not (base / name).is_file()]
    if not base.is_dir():
        return Check(
            "frontend_assets",
            "界面资源",
            "fail",
            "界面资源不完整",
            "建议重新安装应用",
        )
    if missing:
        return Check(
            "frontend_assets",
            "界面资源",
            "fail",
            "界面资源不完整",
            "建议重新安装应用",
        )
    return Check("frontend_assets", "界面资源", "ok", "界面资源完整")


def _check_data_dir(app: "Application") -> Check:
    base = app.paths.data_dir
    if not base.is_dir():
        return Check(
            "data_directory",
            "数据目录",
            "fail",
            "数据目录不可用",
            "请检查磁盘权限，或以当前用户重新启动应用",
        )
    probe = app.paths.cache_dir / f".iworks-probe-{os.getpid()}"
    try:
        probe.write_text("ok", encoding="utf-8")
        probe.unlink()
    except OSError:
        return Check(
            "data_directory",
            "数据目录",
            "fail",
            "数据目录不可写",
            "请检查数据目录权限",
        )
    writable = os.access(base, os.W_OK)
    return Check(
        "data_directory",
        "数据目录",
        "ok" if writable else "warn",
        "数据目录可读写" if writable else "部分目录不可写",
        "" if writable else "部分功能可能受影响，请检查目录权限",
    )


def _check_database(app: "Application") -> Check:
    assert app.db is not None
    health = app.db.quick_check()
    version = app.db.schema_version()
    if health != "ok":
        return Check(
            "database",
            "数据文件",
            "fail",
            "数据文件完整性检查未通过",
            "请先备份数据，再联系支持处理",
        )
    if version < SCHEMA_VERSION:
        return Check(
            "database",
            "数据文件",
            "warn",
            "数据文件需要更新",
            "下次启动时会自动处理",
        )
    return Check("database", "数据文件", "ok", "数据文件可正常使用")


def _check_logs(app: "Application") -> Check:
    directory = app.paths.logs_dir
    if not directory.is_dir():
        return Check(
            "logs",
            "日志",
            "fail",
            "日志目录不可用",
            "请检查数据目录权限",
        )
    try:
        probe = directory / f".probe-{os.getpid()}"
        probe.write_text("ok", encoding="utf-8")
        probe.unlink()
    except OSError:
        return Check("logs", "日志", "fail", "日志目录不可写", "请检查数据目录权限")
    return Check("logs", "日志", "ok", "日志可正常写入")


def _check_token(app: "Application") -> Check:
    path = app.paths.token_path
    if not path.is_file():
        return Check(
            "token",
            "安全令牌",
            "fail",
            "安全令牌不可用",
            "重启服务后会自动生成；若持续失败，请重新安装应用",
        )
    mode = stat.S_IMODE(path.stat().st_mode)
    if mode & 0o077:
        return Check(
            "token",
            "安全令牌",
            "warn",
            "安全令牌权限需要收紧",
            "重启服务后会自动修正",
        )
    return Check("token", "安全令牌", "ok", "已设置安全访问限制")


def _check_port(app: "Application") -> Check:
    port = app.port
    probe = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    probe.settimeout(0.4)
    try:
        occupied = probe.connect_ex(("127.0.0.1", port)) == 0
    except OSError:
        occupied = False
    finally:
        probe.close()

    if occupied:
        return Check(
            "local_port",
            "服务端口",
            "warn",
            "端口已被占用",
            "请关闭占用端口的程序，或在设置中更换端口",
        )
    return Check("local_port", "服务端口", "ok", "端口可用")


# ---------------------------------------------------------------- APP-005 旧配置


def legacy_roots() -> list[Path]:
    """候选旧数据目录。只扫固定位置的直接子目录，不做全盘遍历。"""
    roots: list[Path] = []
    override = os.environ.get("IWORKS_LEGACY_DATA_DIR", "").strip()
    if override:
        candidate = Path(override).expanduser()
        if (candidate / "config").is_dir():
            roots.append(candidate)
        elif (candidate / "WayneOS_Data").is_dir():
            roots.append(candidate / "WayneOS_Data")
        else:
            roots.append(candidate)

    home = Path.home()
    for parent in (home / "Projects", home / "Writing", home / "Documents", home / "Desktop"):
        if not parent.is_dir():
            continue
        try:
            children = sorted(parent.iterdir())
        except OSError:
            continue
        for child in children[:60]:
            try:
                if not child.is_dir():
                    continue
            except OSError:
                continue
            data_dir = child / "WayneOS_Data"
            if data_dir.is_dir():
                roots.append(data_dir)

    seen: set[str] = set()
    unique: list[Path] = []
    for root in roots:
        key = str(root)
        if key not in seen:
            seen.add(key)
            unique.append(root)
    return unique


def scan_legacy() -> dict[str, Any]:
    """只读扫描旧配置。返回候选清单 + 首个可用源，不改动任何文件。"""
    candidates: list[dict[str, Any]] = []
    for data_dir in legacy_roots():
        config_file: Path | None = None
        for name in ("settings.yaml", "settings.json"):
            path = data_dir / "config" / name
            if path.is_file():
                config_file = path
                break
        entry: dict[str, Any] = {
            "data_dir": str(data_dir),
            "config_file": str(config_file) if config_file else None,
            "config_format": config_file.suffix.lstrip(".") if config_file else None,
            "readable": bool(config_file and os.access(config_file, os.R_OK)),
            "modified_at": _iso(config_file.stat().st_mtime) if config_file else None,
            "sections": _legacy_sections(data_dir),
        }
        candidates.append(entry)

    source = next((item for item in candidates if item["config_file"] and item["readable"]), None)
    return {
        "detected": source is not None,
        "scanned_at": _now(),
        "roots": [str(path) for path in legacy_roots()],
        "candidates": candidates,
        "source": source,
        "note": (
            "旧配置只读取不修改；Vault 内文件不会被移动或复制"
            if source
            else "未发现旧版本配置，可跳过此步"
        ),
    }


def _legacy_sections(data_dir: Path) -> list[dict[str, Any]]:
    sections: list[dict[str, Any]] = []
    for name, label in _LEGACY_SECTION_LABELS.items():
        path = data_dir / name
        sections.append({"name": name, "label": label, "exists": path.exists()})
    return sections


def read_legacy_settings(path: Path) -> tuple[dict[str, Any], list[str]]:
    """读旧配置。返回 (数据, 解析提示)。JSON 走标准库，YAML 走极简读取器。"""
    notes: list[str] = []
    try:
        text = path.read_text(encoding="utf-8")
    except OSError:
        return {}, ["旧配置读取失败，请检查文件权限或重新选择文件"]

    if path.suffix.lower() == ".json":
        try:
            data = json.loads(text)
        except json.JSONDecodeError:
            return {}, ["旧配置格式不正确，无法自动读取"]
        if not isinstance(data, dict):
            return {}, ["旧配置格式不正确，无法自动读取"]
        return data, notes

    data = _parse_flat_yaml(text)
    if not data:
        notes.append("未读取到可迁移的配置项")
    return data, notes


def _parse_flat_yaml(text: str) -> dict[str, Any]:
    """极简 YAML：只认顶层 `key: value`、顶层 `- item` 列表与行内 `[a, b]`。

    嵌套映射（如 ai.providers）整体跳过——那部分本来也不自动迁移
    （见 LEGACY_KEY_DEFERRED["ai"]）。
    """
    result: dict[str, Any] = {}
    block_key: str | None = None
    block_is_list = False

    for raw in text.splitlines():
        if not raw.strip() or raw.lstrip().startswith("#"):
            continue
        indented = raw[:1] in (" ", "\t")
        stripped = raw.strip()

        if indented:
            if block_key is None:
                continue
            if stripped.startswith("- "):
                if not block_is_list:
                    result[block_key] = []
                    block_is_list = True
                if isinstance(result.get(block_key), list):
                    result[block_key].append(_scalar(stripped[2:]))
            continue

        block_key = None
        block_is_list = False
        key, separator, value = stripped.partition(":")
        if not separator:
            continue
        key = key.strip()
        value = value.strip()
        if not key:
            continue
        if value == "":
            block_key = key
            result[key] = {}
            continue
        if value.startswith("[") and value.endswith("]"):
            inner = value[1:-1].strip()
            result[key] = [_scalar(item.strip()) for item in inner.split(",")] if inner else []
            continue
        result[key] = _scalar(value)

    # 纯嵌套块留下空 dict，去掉，避免被当成可映射标量
    return {key: value for key, value in result.items() if value != {}}


def _scalar(text: str) -> Any:
    value = text.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in {"'", '"'}:
        return value[1:-1]
    lowered = value.lower()
    if lowered in {"true", "yes", "on"}:
        return True
    if lowered in {"false", "no", "off"}:
        return False
    if lowered in {"null", "~", ""}:
        return None
    try:
        return int(value)
    except ValueError:
        pass
    try:
        return float(value)
    except ValueError:
        return value


def plan_legacy_import(settings: dict[str, Any], source: Path) -> dict[str, Any]:
    """把旧配置映射成新配置补丁，并逐键说明「映射 / 跳过」的原因。"""
    patch: dict[str, Any] = {}
    mapped: list[dict[str, Any]] = []
    skipped: list[dict[str, str]] = []
    warnings: list[dict[str, str]] = []

    for key, raw_value in settings.items():
        target = LEGACY_KEY_MAP.get(key)
        if target is None:
            skipped.append({"key": key, "reason": _defer_reason(key)})
            continue
        field_name, label = target
        value, problem, adjustment = _coerce(field_name, raw_value)
        if problem:
            warnings.append({"field": field_name, "message": problem})
            skipped.append({"key": key, "reason": problem})
            continue
        _set_path(patch, field_name, value)
        entry = {"key": key, "field": field_name, "label": label, "value": value}
        if adjustment:
            entry["adjusted"] = adjustment
        mapped.append(entry)

    vault = _dig(patch, "workspace.vault_path")
    vault_report: dict[str, Any] | None = None
    if isinstance(vault, str) and vault:
        path = Path(vault).expanduser()
        readable = path.is_dir() and os.access(path, os.R_OK)
        vault_report = {
            "path": str(path),
            "exists": path.is_dir(),
            "readable": readable,
        }
        if not path.is_dir():
            warnings.append({"field": "workspace.vault_path", "message": "资料目录不存在，请重新选择"})

    return {
        "source": str(source),
        "patch": patch,
        "mapped": mapped,
        "skipped": skipped,
        "warnings": warnings,
        "vault": vault_report,
    }


def _defer_reason(key: str) -> str:
    return LEGACY_KEY_DEFERRED.get(key, "新版本无对应字段")


def _coerce(field_name: str, value: Any) -> tuple[Any, str, str]:
    """校验并转换单个字段；返回 (值, 问题描述, 调整说明)。

    问题非空表示不能映射；调整说明非空表示「值被夹到新版本合法区间」，
    照常迁移但必须让用户看见——迁移不偷偷改用户设置。
    """
    if value is None or value == "":
        return None, "旧配置里为空", ""

    if field_name == "workspace.vault_path":
        text = str(value).strip()
        if not text:
            return None, "路径为空", ""
        return text, "", ""

    if field_name == "workspace.ignore_dirs":
        if not isinstance(value, list):
            return None, "不是目录列表", ""
        items = [str(item).strip() for item in value if str(item).strip()]
        if not items:
            return None, "旧配置里为空", ""
        return items, "", ""

    if field_name in {"calendar.start_date", "calendar.end_date"}:
        text = str(value).strip()
        try:
            datetime.strptime(text, "%Y-%m-%d")
        except ValueError:
            return None, f"日期格式不正确：{text}（应为 YYYY-MM-DD）", ""
        return text, "", ""

    if field_name == "calendar.names":
        raw_items = value if isinstance(value, list) else str(value).replace(",", "\n").splitlines()
        names: list[str] = []
        for item in raw_items:
            text = str(item).strip()
            if text and text not in names:
                names.append(text)
        if not names:
            return None, "旧配置里为空", ""
        return names, "", ""

    if field_name == "calendar.write_calendar":
        return str(value).strip(), "", ""

    limits = _FIELD_RANGES.get(field_name)
    if limits is not None:
        try:
            number = int(value)
        except (TypeError, ValueError):
            return None, f"不是整数：{value!r}", ""
        low, high = limits
        if number < low:
            return low, "", f"数值低于允许范围，已调整为 {low}"
        if number > high:
            return high, "", f"数值高于允许范围，已调整为 {high}"
        return number, "", ""

    return value, "", ""


def apply_legacy(app: "Application", source_path: str | None = None) -> dict[str, Any]:
    """把旧配置并入新配置。原文件只读；写入前自动备份当前配置。"""
    if source_path:
        config_file = Path(source_path).expanduser()
        if config_file.is_dir():
            config_file = config_file / "config" / "settings.yaml"
        if not config_file.is_file():
            raise FileNotFoundError(f"旧配置不存在：{config_file}")
        source_data_dir = config_file.parent.parent
        scan_entry = {
            "data_dir": str(source_data_dir),
            "config_file": str(config_file),
            "sections": _legacy_sections(source_data_dir),
        }
    else:
        scan = scan_legacy()
        entry = scan["source"]
        if not entry:
            raise FileNotFoundError("未发现可读取的旧版本配置")
        config_file = Path(entry["config_file"])
        scan_entry = entry

    settings, notes = read_legacy_settings(config_file)
    plan = plan_legacy_import(settings, config_file)

    if not plan["mapped"]:
        assert app.db is not None
        app.db.record_migration(
            "legacy_config",
            str(config_file),
            {"mapped": 0, "skipped": plan["skipped"], "notes": notes},
            status="empty",
        )
        return {
            "applied": False,
            "reason": "旧配置中没有可自动迁移的字段",
            "plan": {key: plan[key] for key in ("mapped", "skipped", "warnings")},
            "notes": notes,
            "source": scan_entry,
        }

    candidate = settings_module.normalize(
        settings_module.deep_merge(app.config, plan["patch"]), app.defaults
    )
    errors, warnings = settings_module.validate(candidate)
    assert app.db is not None
    if errors:
        app.db.record_migration(
            "legacy_config",
            str(config_file),
            {"errors": errors, "mapped": plan["mapped"]},
            status="rejected",
        )
        raise ValueError("；".join(item["message"] for item in errors))

    changed = app.apply_config(candidate)
    app.db.record_migration(
        "legacy_config",
        str(config_file),
        {
            "changed": changed,
            "mapped": plan["mapped"],
            "skipped": plan["skipped"],
            "warnings": plan["warnings"] + warnings,
            "vault": plan["vault"],
            "old_file_untouched": True,
        },
    )

    return {
        "applied": True,
        "source": scan_entry,
        "config": app.config,
        "changed": changed,
        "requires_restart": sorted(set(changed) & settings_module.RESTART_REQUIRED_FIELDS),
        "plan": {
            "mapped": plan["mapped"],
            "skipped": plan["skipped"],
            "warnings": plan["warnings"] + warnings,
            "vault": plan["vault"],
        },
        "notes": notes,
        "migrations": app.db.recent_migrations(5),
    }


# ---------------------------------------------------------------- 状态快照


def setup_state(app: "Application", *, include_legacy: bool = True) -> dict[str, Any]:
    """`GET /api/setup` 的载荷：首次启动状态 + 自检结果 + 旧配置扫描 + 迁移记录。"""
    assert app.db is not None
    meta = app.db.meta_all()
    payload: dict[str, Any] = {
        "version": app.version,
        "first_run": app.boot.get("first_run", False),
        "first_run_at": meta.get("first_run_at"),
        "init_completed_at": meta.get("init_completed_at"),
        "init_completed_version": meta.get("init_completed_version"),
        "boot_count": app.boot.get("boot_count", 0),
        "last_boot_at": meta.get("last_boot_at"),
        "schema_version": app.db.schema_version(),
        "onboarding": onboarding_state(app.db),
        "checks": app.checks,
        "migrations": app.db.recent_migrations(10),
    }
    if include_legacy:
        payload["legacy"] = scan_legacy()
    return payload


# 供 application 之外复用（测试/迁移脚本）
__all__ = [
    "Check",
    "LEGACY_KEY_DEFERRED",
    "LEGACY_KEY_MAP",
    "MIN_PYTHON",
    "apply_legacy",
    "complete_onboarding",
    "mark_initialized",
    "onboarding_state",
    "plan_legacy_import",
    "read_legacy_settings",
    "record_boot",
    "run_checks",
    "scan_legacy",
    "setup_state",
]
