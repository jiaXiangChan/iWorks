"""接口实现（TAS 5.2 / docs/API.md）。

每个函数签名统一为 (app, request, params) -> ApiResponse：
- app 由 `app.application.Application` 注入，handler 不持有全局状态；
- 业务校验失败抛 ApiError，由 HTTP 层转 JSON 信封；
- 返回结构中的 snake_case 字段即对外契约，改动必须同步 docs/API.md 与 shared/api-contracts。
"""

from __future__ import annotations

import os
import platform
import sys
from collections import deque
from datetime import datetime
from pathlib import Path
from typing import TYPE_CHECKING, Any

from api.http_server import ApiRequest, ApiResponse
from app import APP_NAME, APP_SLUG, APP_VERSION
from app import settings as settings_module
from app import setup as setup_module
from app.errors import ApiError
from services.assets import AssetNotFound, AssetUnavailable

if TYPE_CHECKING:
    from app.application import Application

# ---------------------------------------------------------------- 健康检查 / 系统信息


def health(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(
        {
            "status": "ok",
            "app": APP_SLUG,
            "version": app.version,
            "pid": os.getpid(),
            "port": app.port,
            "started_at": app.started_at_iso,
            "uptime_seconds": int(app.uptime_seconds()),
            "schema_version": app.db.schema_version(),
            "time": app.now_iso(),
        }
    )


def _os_version() -> str:
    """人类可读的系统版本：macOS 优先取 mac_ver（如 14.5），其余回落内核版本。"""
    if platform.system() == "Darwin":
        mac = platform.mac_ver()[0]
        if mac:
            return mac
    return platform.release()


def system_info(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(
        {
            "app": {"name": APP_NAME, "slug": APP_SLUG, "version": app.version},
            "platform": {
                "system": platform.system(),
                "release": platform.release(),
                "os_version": _os_version(),
                "platform": platform.platform(),
                "machine": platform.machine(),
                "python": sys.version.split()[0],
                "python_executable": sys.executable,
                "cpu_count": os.cpu_count(),
            },
            "runtime": {
                "pid": os.getpid(),
                "host": app.host,
                "port": app.port,
                "url": app.base_url,
                "started_at": app.started_at_iso,
                "uptime_seconds": int(app.uptime_seconds()),
                "timezone": datetime.now().astimezone().tzname(),
                "token_required": bool(app.config["security"]["require_token"]),
                "schema_version": app.db.schema_version(),
            },
            "paths": app.paths.as_dict(),
        }
    )


# ---------------------------------------------------------------- 配置


def get_config(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(
        {
            "config": app.config,
            "warnings": app.config_warnings,
            "updated_at": app.db.config_updated_at(),
            "restart_required_fields": sorted(settings_module.RESTART_REQUIRED_FIELDS),
            "schema_version": app.db.schema_version(),
        }
    )


def update_config(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    body = request.json()
    patch = body.get("config") if isinstance(body.get("config"), dict) else body
    if not isinstance(patch, dict):
        raise ApiError(400, "invalid_config_body", "请求体必须是配置对象或 {config: {...}}")

    candidate = settings_module.normalize(settings_module.deep_merge(app.config, patch), app.defaults)
    errors, warnings = settings_module.validate(candidate)
    if errors:
        raise ApiError(422, "invalid_config", "配置校验未通过", {"errors": errors, "warnings": warnings})

    changed = app.apply_config(candidate)
    return ApiResponse.json(
        {
            "config": app.config,
            "changed": changed,
            "warnings": warnings,
            "requires_restart": sorted(set(changed) & settings_module.RESTART_REQUIRED_FIELDS),
        }
    )


def export_config(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    path = app.backup_config("export")
    return ApiResponse.json({"path": str(path), "exported_at": app.now_iso()})


def import_config(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    body = request.json()
    raw = body.get("config") if isinstance(body.get("config"), dict) else body
    if not isinstance(raw, dict):
        raise ApiError(400, "invalid_config_body", "导入内容必须是配置对象")

    # 导入语义是「整份替换」：以默认值打底，避免把当前环境的历史配置带进来。
    candidate = settings_module.normalize(raw, app.defaults)
    errors, warnings = settings_module.validate(candidate)
    if errors:
        raise ApiError(422, "invalid_config", "导入配置校验未通过", {"errors": errors, "warnings": warnings})

    changed = app.apply_config(candidate)
    return ApiResponse.json(
        {
            "config": app.config,
            "changed": changed,
            "warnings": warnings,
            "requires_restart": sorted(set(changed) & settings_module.RESTART_REQUIRED_FIELDS),
        }
    )


# ---------------------------------------------------------------- 数据源


def list_datasources(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    sources = []
    for field, label in settings_module.PATH_FIELDS.items():
        configured = settings_module._dig(app.config, field) or ""
        report = _probe(configured) if configured else None
        sources.append({"field": field, "label": label, "configured": configured, "report": report})
    return ApiResponse.json({"sources": sources})


def test_datasource(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    body = request.json()
    path_text = str(body.get("path") or "").strip()
    if not path_text:
        raise ApiError(422, "invalid_path", "path 不能为空")
    report = _probe(path_text)
    return ApiResponse.json({"report": report})


def _probe(path_text: str, *, count_limit: int = 5000) -> dict[str, Any]:
    """路径可用性探测（PRD DATA-006/007/008）。只读，绝不创建或移动任何文件。"""
    path = Path(path_text).expanduser()
    report: dict[str, Any] = {
        "path": str(path),
        "exists": False,
        "is_dir": False,
        "readable": False,
        "writable": False,
        "md_files": None,
        "truncated": False,
        "error": None,
    }
    try:
        report["exists"] = path.exists()
        if not report["exists"]:
            report["error"] = "路径不存在"
            return report
        report["is_dir"] = path.is_dir()
        if not report["is_dir"]:
            report["error"] = "路径不是目录"
            return report
        report["readable"] = os.access(path, os.R_OK)
        report["writable"] = os.access(path, os.W_OK)
        if not report["readable"]:
            report["error"] = "没有读取权限"
            return report

        count = 0
        truncated = False
        for root, dirnames, filenames in os.walk(path):
            # 只按名字前缀跳过隐藏目录：iCloud 下 hidden 标志位不可靠，不能靠系统属性判断
            dirnames[:] = [name for name in dirnames if not name.startswith(".")]
            for name in filenames:
                if name.lower().endswith(".md"):
                    count += 1
                    if count >= count_limit:
                        truncated = True
                        break
            if truncated:
                break
        report["md_files"] = count
        report["truncated"] = truncated
    except OSError as exc:
        report["error"] = str(exc)
    return report


# ---------------------------------------------------------------- 服务状态


def service_status(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    tasks = app.scheduler.snapshot()
    degraded = [task["id"] for task in tasks if task["last_status"] == "failed"]
    return ApiResponse.json(
        {
            "app": APP_SLUG,
            "state": "degraded" if degraded else "running",
            "pid": os.getpid(),
            "host": app.host,
            "port": app.port,
            "url": app.base_url,
            "started_at": app.started_at_iso,
            "uptime_seconds": int(app.uptime_seconds()),
            "token_required": bool(app.config["security"]["require_token"]),
            "schema_version": app.db.schema_version(),
            "config_updated_at": app.db.config_updated_at(),
            "scheduler_running": app.scheduler.is_running,
            "degraded_tasks": degraded,
        }
    )


def request_restart(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    app.request_restart(reason="api")
    return ApiResponse.json(
        {
            "requested": True,
            "exit_code": app.RESTART_EXIT_CODE,
            "message": "服务将在约 1 秒后退出，由桌面管理程序重新拉起；无管理程序时需手动启动",
        },
        status=202,
    )


# ---------------------------------------------------------------- 任务


def list_tasks(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(
        {
            "tasks": app.scheduler.snapshot(),
            "recent_runs": app.db.recent_task_runs(10),
            "scheduler_running": app.scheduler.is_running,
        }
    )


def run_task(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    task = app.scheduler.run_task(params["task_id"], trigger="manual")
    return ApiResponse.json({"task": task})


def list_task_runs(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    try:
        limit = int(request.query_one("limit", "20") or 20)
    except ValueError:
        raise ApiError(400, "invalid_limit", "limit 必须是整数") from None
    return ApiResponse.json({"runs": app.db.recent_task_runs(limit)})


# ---------------------------------------------------------------- 日志


def list_log_files(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    logs_dir = app.paths.logs_dir
    files = []
    if logs_dir.is_dir():
        for path in sorted(logs_dir.glob("*.log*"), key=lambda item: item.stat().st_mtime, reverse=True):
            if not path.is_file():
                continue
            stat = path.stat()
            files.append(
                {
                    "name": path.name,
                    "size": stat.st_size,
                    "modified_at": datetime.fromtimestamp(stat.st_mtime).astimezone().isoformat(timespec="seconds"),
                }
            )
    return ApiResponse.json({"files": files, "directory": str(logs_dir)})


def read_log(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    name = request.query_one("name", "backend.log") or "backend.log"
    try:
        lines = int(request.query_one("lines", "200") or 200)
    except ValueError:
        raise ApiError(400, "invalid_lines", "lines 必须是整数") from None
    lines = max(1, min(lines, 2000))

    path = _safe_log_path(app, name)
    if not path.is_file():
        raise ApiError(404, "log_not_found", f"日志文件不存在：{name}")

    with path.open("r", encoding="utf-8", errors="replace") as handle:
        tail = list(deque(handle, maxlen=lines))

    stat = path.stat()
    return ApiResponse.json(
        {
            "name": name,
            "lines": [line.rstrip("\n") for line in tail],
            "truncated": stat.st_size > sum(len(line.encode("utf-8")) for line in tail),
            "size": stat.st_size,
            "modified_at": datetime.fromtimestamp(stat.st_mtime).astimezone().isoformat(timespec="seconds"),
        }
    )


def _safe_log_path(app: "Application", name: str) -> Path:
    allowed = name == "backend.log" or name.startswith("backend.log.")
    if Path(name).name != name or not allowed:
        raise ApiError(400, "invalid_log_name", "日志名非法")
    root = app.paths.logs_dir.resolve()
    candidate = (root / name).resolve()
    if root not in candidate.parents:
        raise ApiError(400, "invalid_log_name", "日志名非法")
    return candidate


# ---------------------------------------------------------------- 首次启动 / 环境自检


def get_setup(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    """首次启动状态 + 运行环境自检 + 旧版本配置扫描（PRD APP-003/004/005）。"""
    return ApiResponse.json(app.setup_snapshot())


def rerun_checks(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json({"checks": app.refresh_checks()})


def import_legacy(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    """导入旧版本配置：只读旧文件，映射后写新配置，并留迁移记录。"""
    body = request.json()
    path = str(body.get("path") or "").strip() or None
    try:
        report = setup_module.apply_legacy(app, path)
    except FileNotFoundError as exc:
        raise ApiError(404, "legacy_not_found", str(exc)) from exc
    except ValueError as exc:
        raise ApiError(422, "legacy_invalid", str(exc)) from exc
    return ApiResponse.json(report)


def complete_onboarding(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    """标记首次配置引导完成（PRD APP-006）。幂等；source 只用于记录入口来源。"""
    body = request.json()
    source = str(body.get("source") or "app").strip()[:32] or "app"
    state = app.complete_onboarding(source=source)
    return ApiResponse.json({"onboarding": state})


# ---------------------------------------------------------------- 数字资产（资产中心）


def _asset_center(app: "Application"):
    center = app.assets
    if center is None:
        raise ApiError(503, "assets_unavailable", "数字资产服务尚未就绪")
    return center


def _int_query(request: ApiRequest, name: str, default: int, *, low: int, high: int) -> int:
    raw = request.query_one(name)
    if raw is None or raw == "":
        return default
    try:
        value = int(raw)
    except ValueError:
        raise ApiError(400, "invalid_query", f"参数 {name} 必须是整数") from None
    return max(low, min(high, value))


def assets_stats(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(_asset_center(app).stats())


def assets_meta(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(_asset_center(app).meta())


def assets_list(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    center = _asset_center(app)
    type_filter = (request.query_one("type") or "").strip()
    page = _int_query(request, "page", 1, low=1, high=1_000_000)
    page_size = _int_query(request, "pageSize", 50, low=1, high=200)
    return ApiResponse.json(center.list_assets(type_filter, page=page, page_size=page_size))


def assets_notes(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    return ApiResponse.json(_asset_center(app).list_notes())


def assets_scan(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    center = _asset_center(app)
    result = center.full_scan()
    app.logger.info("asset full scan completed", extra=result)
    return ApiResponse.json(result)


def asset_content(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    center = _asset_center(app)
    try:
        payload = center.read_content(params["asset_id"])
    except AssetNotFound as exc:
        raise ApiError(404, "asset_not_found", "资产不存在") from exc
    except AssetUnavailable as exc:
        raise ApiError(404, "file_not_found", str(exc) or "文件不存在") from exc
    return ApiResponse.json(payload)


def asset_note_get(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    center = _asset_center(app)
    try:
        payload = center.get_note(params["asset_id"])
    except AssetNotFound as exc:
        raise ApiError(404, "asset_not_found", "资产不存在") from exc
    return ApiResponse.json(payload)


def asset_note_put(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    center = _asset_center(app)
    body = request.json()
    content = body.get("content", "")
    if not isinstance(content, str):
        raise ApiError(422, "invalid_content", "备注内容必须是文本")
    if len(content) > 20000:
        raise ApiError(422, "content_too_long", "备注内容过长（最多 20000 字）")
    try:
        payload = center.save_note(params["asset_id"], content)
    except AssetNotFound as exc:
        raise ApiError(404, "asset_not_found", "资产不存在") from exc
    return ApiResponse.json(payload)


def asset_open(app: "Application", request: ApiRequest, params: dict[str, str]) -> ApiResponse:
    center = _asset_center(app)
    try:
        center.open_in_obsidian(params["asset_id"])
    except AssetNotFound as exc:
        raise ApiError(404, "asset_not_found", "资产不存在") from exc
    except AssetUnavailable as exc:
        raise ApiError(409, "open_failed", str(exc) or "打开失败") from exc
    return ApiResponse.json({"opened": True})

