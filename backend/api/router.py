"""API 路由表（TAS 5.2）。

用显式表而不是装饰器注册：路径与实现集中可见，新增接口必须同时出现在这张表里，
方便和 `docs/API.md`、`shared/api-contracts/` 对齐。
"""

from __future__ import annotations

from typing import Callable

from api import handlers
from api.http_server import ApiRequest, ApiResponse
from app.errors import ApiError

Handler = Callable[[object, ApiRequest, dict[str, str]], ApiResponse]

ROUTES: list[tuple[str, str, Handler]] = [
    ("GET", "api/health", handlers.health),
    ("GET", "api/system/info", handlers.system_info),
    ("GET", "api/config", handlers.get_config),
    ("PUT", "api/config", handlers.update_config),
    ("POST", "api/config/export", handlers.export_config),
    ("POST", "api/config/import", handlers.import_config),
    ("GET", "api/datasources", handlers.list_datasources),
    ("POST", "api/datasources/test", handlers.test_datasource),
    ("GET", "api/service/status", handlers.service_status),
    ("POST", "api/service/restart", handlers.request_restart),
    ("GET", "api/tasks", handlers.list_tasks),
    ("POST", "api/tasks/{task_id}/run", handlers.run_task),
    ("GET", "api/logs", handlers.read_log),
    ("GET", "api/logs/files", handlers.list_log_files),
    ("GET", "api/task-runs", handlers.list_task_runs),
    ("GET", "api/setup", handlers.get_setup),
    ("POST", "api/setup/checks", handlers.rerun_checks),
    ("POST", "api/setup/import-legacy", handlers.import_legacy),
    ("POST", "api/setup/onboarding/complete", handlers.complete_onboarding),
    # 数字资产（资产中心）：静态路径必须排在 {asset_id} 动态路径之前
    ("GET", "api/assets/stats", handlers.assets_stats),
    ("GET", "api/assets/meta", handlers.assets_meta),
    ("GET", "api/assets/notes", handlers.assets_notes),
    ("GET", "api/assets", handlers.assets_list),
    ("POST", "api/assets/scan", handlers.assets_scan),
    ("GET", "api/assets/rules", handlers.assets_rules),
    ("POST", "api/assets/rules", handlers.asset_rule_add),
    ("PUT", "api/assets/rules/{index}", handlers.asset_rule_update),
    ("DELETE", "api/assets/rules/{index}", handlers.asset_rule_remove),
    ("GET", "api/assets/{asset_id}/content", handlers.asset_content),
    ("GET", "api/assets/{asset_id}/note", handlers.asset_note_get),
    ("PUT", "api/assets/{asset_id}/note", handlers.asset_note_put),
    ("POST", "api/assets/{asset_id}/open", handlers.asset_open),
    # 启动器：静态路径必须排在 {app_id} / {launcher_id} 动态路径之前
    ("GET", "api/launchers", handlers.launchers_list),
    ("POST", "api/launchers", handlers.launchers_create),
    ("PUT", "api/launchers", handlers.launchers_bulk),
    ("POST", "api/launcher-apps/fetch-icon", handlers.launcher_app_fetch_icon),
    ("POST", "api/launcher-apps", handlers.launcher_apps_create),
    ("PUT", "api/launcher-apps/{app_id}", handlers.launcher_app_update),
    ("DELETE", "api/launcher-apps/{app_id}", handlers.launcher_app_delete),
    ("POST", "api/launcher-apps/{app_id}/launch", handlers.launcher_app_launch),
    ("GET", "api/launchers/{launcher_id}", handlers.launcher_get),
    ("PUT", "api/launchers/{launcher_id}", handlers.launcher_update),
    ("DELETE", "api/launchers/{launcher_id}", handlers.launcher_delete),
    ("POST", "api/launchers/{launcher_id}/launch", handlers.launcher_launch),
    ("POST", "api/launchers/{launcher_id}/items/{index}/launch", handlers.launcher_item_launch),
    # 系统日历：读者接口 + 桌面端代理长轮询 / 回传 / 快照
    ("GET", "api/calendar/events", handlers.calendar_events),
    ("POST", "api/calendar/sync", handlers.calendar_sync),
    ("POST", "api/calendar/events", handlers.calendar_create_event),
    ("GET", "api/calendar/agent/next", handlers.calendar_agent_next),
    ("POST", "api/calendar/agent/result", handlers.calendar_agent_result),
    ("POST", "api/calendar/snapshot", handlers.calendar_snapshot),
]


def dispatch(app, request: ApiRequest) -> ApiResponse:
    segments = [part for part in request.path.strip("/").split("/") if part]
    allowed: list[str] = []
    for method, pattern, handler in ROUTES:
        params = _match(pattern, segments)
        if params is None:
            continue
        if method != request.method:
            allowed.append(method)
            continue
        return handler(app, request, params)

    if allowed:
        raise ApiError(
            405,
            "method_not_allowed",
            f"{request.path} 不支持 {request.method}",
            {"allowed": sorted(set(allowed))},
        )
    raise ApiError(404, "not_found", f"接口不存在：{request.path}")


def _match(pattern: str, segments: list[str]) -> dict[str, str] | None:
    parts = pattern.split("/")
    if len(parts) != len(segments):
        return None
    params: dict[str, str] = {}
    for expected, actual in zip(parts, segments):
        if expected.startswith("{") and expected.endswith("}"):
            params[expected[1:-1]] = actual
        elif expected != actual:
            return None
    return params
