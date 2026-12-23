"""系统日历：日程缓存、同步范围计算、桌面端代理命令队列（长轮询）。

原项目用 PyObjC 在 Python 进程里直接调 EventKit；iWorks 坚持后端零三方依赖，且
TAS 约定「系统能力由原生层提供」——EventKit 读取 / 创建交给 macOS 桌面端，
后端只做三件事：

1. **缓存** `<data_dir>/calendar/calendar.json`：桌面端同步上来的日程快照
   （`synced_at / range / count / list / source`），浏览器与后续模块只读缓存；
2. **命令队列**：浏览器点「同步日程 / 新建事件」时入队一条命令，桌面端用
   `GET /api/calendar/agent/next?wait=15` 长轮询领取、执行后用
   `POST /api/calendar/agent/result` 回传结果；等待方在超时前拿到最终结果；
3. **同步策略**：同步范围（`calendar.*` 配置）、日历名过滤、假空保护
   （本次 0 条且旧缓存非空时默认不覆盖，除非 `force=true`）。

时间字段沿用原项目格式：本地时区字符串 `YYYY-MM-DD HH:MM:SS`。
"""

from __future__ import annotations

import threading
import time
import uuid
from datetime import datetime, timedelta
from pathlib import Path
from typing import Any

from services import jsonstore

DEFAULT_START = "2025-01-01"
DEFAULT_FORWARD_DAYS = 90
COMMAND_TTL_SECONDS = 300.0
COMMAND_RUNNING_STALE_SECONDS = 60.0
AGENT_ONLINE_SECONDS = 25.0
SYNC_WAIT_SECONDS = 10.0
MAX_EVENTS = 5000
MAX_COMMANDS = 100


class CalendarValidationError(ValueError):
    """请求参数不合法（日期格式、时间范围、标题为空等）。"""


class CalendarEmptyGuard(RuntimeError):
    """假空保护：本次 0 条且旧缓存非空，默认不覆盖。"""


class CalendarAgentTimeout(RuntimeError):
    """桌面端在等待时间内没有取走 / 完成命令。"""


class CalendarCommandFailed(RuntimeError):
    """桌面端执行命令失败（未授权、未找到日历、保存失败等）。"""


class CalendarCommandNotFound(LookupError):
    """命令不存在或已过期。"""


def _fmt(dt: datetime) -> str:
    return dt.isoformat(sep=" ", timespec="seconds")


def _to_datetime(value: Any) -> datetime | None:
    """把 ISO 字符串或 datetime 统一转为 naive 本地 datetime；无效返回 None。

    兼容 JS toISOString 的 Z 后缀与显式时区偏移（Python 3.9 fromisoformat 不认 Z；
    aware 与 naive 混比会 TypeError，故统一转本地 naive）。
    """
    if value is None:
        return None
    if isinstance(value, datetime):
        dt = value
    elif isinstance(value, str):
        text = value.strip()
        if not text:
            return None
        try:
            v = text.replace("T", " ")
            if v.endswith("Z"):
                v = v[:-1] + "+00:00"
            dt = datetime.fromisoformat(v)
        except ValueError:
            return None
    else:
        return None
    if dt.tzinfo is not None:
        dt = dt.astimezone().replace(tzinfo=None)
    return dt


def _normalize_event(item: Any) -> dict[str, Any] | None:
    """统一单条日程结构；开始时间解析失败返回 None（整条跳过）。"""
    if not isinstance(item, dict):
        return None
    start = _to_datetime(item.get("start"))
    if start is None:
        return None
    end = _to_datetime(item.get("end")) or start
    return {
        "title": str(item.get("title") or "").strip()[:200],
        "location": str(item.get("location") or "").strip()[:300],
        "start": _fmt(start),
        "end": _fmt(end),
        "all_day": bool(item.get("all_day")),
        "notes": str(item.get("notes") or "").strip()[:2000],
        "calendar": str(item.get("calendar") or "").strip()[:100],
    }


def _filter_by_names(items: list[dict[str, Any]], names: Any) -> list[dict[str, Any]]:
    """按日历名（事件的 calendar 字段）过滤；names 未配置或为空 = 同步全部。"""
    if isinstance(names, str):
        allowed = {part.strip() for part in names.replace(",", "\n").splitlines() if part.strip()}
    elif isinstance(names, (list, tuple, set)):
        allowed = {str(n).strip() for n in names if str(n).strip()}
    else:
        allowed = set()
    if not allowed:
        return items
    return [i for i in items if (i.get("calendar") or "") in allowed]


class CalendarCenter:
    """日历缓存 + 代理命令队列。所有读写都在同一把可重入锁内串行。"""

    def __init__(self, paths: Any, config: dict[str, Any]) -> None:
        self.dir = Path(paths.data_dir) / "calendar"
        self.cache_path = self.dir / "calendar.json"
        self.config = config
        self._lock = threading.RLock()
        self._cond = threading.Condition(self._lock)
        self._commands: dict[str, dict[str, Any]] = {}
        self._last_agent_at = 0.0
        self._cache: dict[str, Any] | None = None
        self._cache_loaded = False

    # ------------------------------------------------------------ 配置 / 状态

    def apply_config(self, config: dict[str, Any]) -> None:
        with self._lock:
            self.config = config

    def _calendar_config(self) -> dict[str, Any]:
        section = self.config.get("calendar") if isinstance(self.config, dict) else None
        return section if isinstance(section, dict) else {}

    @property
    def agent_connected(self) -> bool:
        return (time.time() - self._last_agent_at) <= AGENT_ONLINE_SECONDS

    def agent_status(self) -> dict[str, Any]:
        online = self.agent_connected
        return {
            "connected": online,
            "last_seen_at": _fmt(datetime.fromtimestamp(self._last_agent_at)) if self._last_agent_at else "",
        }

    def sync_hint(self) -> dict[str, Any]:
        """给桌面端的自动同步提示：默认同步范围 + 自动同步间隔。"""
        rng = self.compute_range()
        tasks = self.config.get("tasks") if isinstance(self.config, dict) else None
        task = tasks.get("calendar_sync") if isinstance(tasks, dict) else None
        try:
            interval = int((task or {}).get("interval_seconds", 1800))
        except (TypeError, ValueError, AttributeError):
            interval = 1800
        return {"start": rng["start"], "end": rng["end"], "interval_seconds": max(60, min(interval, 86400))}

    # ------------------------------------------------------------ 同步范围

    def compute_range(self, start: Any = None, end: Any = None, now: datetime | None = None) -> dict[str, str]:
        """按请求参数与 `calendar.*` 配置解析 [start, end) 同步范围。"""
        cfg = self._calendar_config()
        current = now or datetime.now()
        start_text = "" if start is None else str(start).strip()
        end_text = "" if end is None else str(end).strip()

        if start_text:
            start_dt = _to_datetime(start_text)
            if start_dt is None:
                raise CalendarValidationError("开始时间格式不正确（示例：2026-01-01 或 2026-01-01 09:00:00）")
        else:
            start_dt = _to_datetime(cfg.get("start_date") or "") or datetime(2025, 1, 1)

        if end_text:
            end_dt = _to_datetime(end_text)
            if end_dt is None:
                raise CalendarValidationError("结束时间格式不正确（示例：2026-12-31 或 2026-12-31 23:59:59）")
        else:
            cfg_end = _to_datetime(cfg.get("end_date") or "")
            if cfg_end is not None:
                end_dt = cfg_end
            else:
                try:
                    forward = max(0, min(3650, int(cfg.get("forward_days", DEFAULT_FORWARD_DAYS))))
                except (TypeError, ValueError):
                    forward = DEFAULT_FORWARD_DAYS
                end_dt = current if forward == 0 else current + timedelta(days=forward)

        if start_dt >= end_dt:
            raise CalendarValidationError("时间范围无效：开始时间需早于结束时间")
        return {"start": _fmt(start_dt), "end": _fmt(end_dt)}

    # ------------------------------------------------------------ 缓存

    def _load_cache_locked(self) -> dict[str, Any] | None:
        if not self._cache_loaded:
            raw = jsonstore.load_json(self.cache_path, None)
            self._cache = raw if isinstance(raw, dict) and isinstance(raw.get("list"), list) else None
            self._cache_loaded = True
        return self._cache

    def events_payload(self) -> dict[str, Any]:
        """GET /api/calendar/events：缓存内容 + 桌面端连接状态。"""
        with self._cond:
            data = self._load_cache_locked()
            status = self.agent_status()
            if not data:
                return {
                    "list": [],
                    "count": 0,
                    "calendars": [],
                    "synced_at": "",
                    "range": None,
                    "source": "",
                    "agent": status,
                }
            raw_events = [ev for ev in data.get("list") or [] if isinstance(ev, dict)]
            # 读取时再按当前配置过滤一次：桌面端改了日历选择后，旧缓存也立即只展示选中的日历
            events = _filter_by_names(raw_events, self._calendar_config().get("names"))
            calendars = sorted({str(ev.get("calendar") or "").strip() for ev in events if str(ev.get("calendar") or "").strip()})
            return {
                "list": events,
                "count": len(events),
                "calendars": calendars,
                "synced_at": str(data.get("synced_at") or ""),
                "range": data.get("range"),
                "source": str(data.get("source") or ""),
                "agent": status,
            }

    def store_snapshot(
        self,
        events: Any,
        *,
        range_payload: dict[str, str] | None = None,
        start: Any = None,
        end: Any = None,
        source: str = "desktop",
        force: bool = False,
    ) -> dict[str, Any]:
        """写入日程快照（带假空保护）。返回 {count, synced_at, range}。"""
        if not isinstance(events, list):
            raise CalendarValidationError("日程数据格式不正确")
        cfg = self._calendar_config()
        if range_payload and isinstance(range_payload, dict) and range_payload.get("start") and range_payload.get("end"):
            start_dt = _to_datetime(range_payload.get("start"))
            end_dt = _to_datetime(range_payload.get("end"))
            if start_dt is None or end_dt is None or start_dt >= end_dt:
                raise CalendarValidationError("同步范围格式不正确")
            rng = {"start": _fmt(start_dt), "end": _fmt(end_dt)}
        else:
            rng = self.compute_range(start, end)

        items: list[dict[str, Any]] = []
        for raw in events[:MAX_EVENTS]:
            normalized = _normalize_event(raw)
            if normalized is not None:
                items.append(normalized)
        items.sort(key=lambda x: x["start"])
        items = _filter_by_names(items, cfg.get("names"))

        with self._cond:
            prev = self._load_cache_locked() or {}
            prev_count = int(prev.get("count") or 0)
            if not items and not force and prev_count > 0:
                raise CalendarEmptyGuard(
                    f"本次未读取到日程（上次同步有 {prev_count} 条），已保留原有日程。"
                    "如果确认日历已清空，可带 force 强制同步"
                )
            payload = {
                "synced_at": _fmt(datetime.now()),
                "range": rng,
                "count": len(items),
                "list": items,
                "source": source,
            }
            jsonstore.save_json(self.cache_path, payload)
            self._cache = payload
            self._cache_loaded = True
            return {"count": len(items), "synced_at": payload["synced_at"], "range": rng}

    def import_legacy(self, legacy_roots: Any) -> str | None:
        """首次启动从旧项目只读导入 calendar.json 缓存（原文件不改；已有缓存则跳过）。"""
        with self._cond:
            if self.cache_path.exists():
                return None
        for root in legacy_roots:
            source = Path(root) / "calendar" / "calendar.json"
            raw = jsonstore.load_json(source, None)
            if not isinstance(raw, dict) or not isinstance(raw.get("list"), list):
                continue
            events: list[dict[str, Any]] = []
            for item in raw["list"][:MAX_EVENTS]:
                normalized = _normalize_event(item)
                if normalized is not None:
                    events.append(normalized)
            events.sort(key=lambda x: x["start"])
            rng = raw.get("range") if isinstance(raw.get("range"), dict) else None
            payload = {
                "synced_at": str(raw.get("synced_at") or ""),
                "range": rng,
                "count": len(events),
                "list": events,
                "source": "legacy",
            }
            with self._cond:
                jsonstore.save_json(self.cache_path, payload)
                self._cache = payload
                self._cache_loaded = True
            return str(source)
        return None

    # ------------------------------------------------------------ 命令队列

    def _prune_commands_locked(self) -> None:
        now = time.time()
        stale = [
            cid
            for cid, cmd in self._commands.items()
            if now - float(cmd.get("created_ts") or 0) > COMMAND_TTL_SECONDS
            and cmd.get("status") in {"pending", "done", "failed"}
        ]
        for cid in stale:
            self._commands.pop(cid, None)
        if len(self._commands) > MAX_COMMANDS:
            ordered = sorted(self._commands.items(), key=lambda kv: float(kv[1].get("created_ts") or 0))
            for cid, _ in ordered[: len(self._commands) - MAX_COMMANDS]:
                if self._commands[cid].get("status") != "running":
                    self._commands.pop(cid, None)

    def _enqueue(self, ctype: str, payload: dict[str, Any]) -> dict[str, Any]:
        with self._cond:
            self._prune_commands_locked()
            cid = uuid.uuid4().hex[:16]
            cmd = {
                "id": cid,
                "type": ctype,
                "payload": payload,
                "status": "pending",
                "created_ts": time.time(),
                "created_at": _fmt(datetime.now()),
                "started_ts": 0.0,
                "finished_ts": 0.0,
                "error": "",
                "result": None,
            }
            self._commands[cid] = cmd
            self._cond.notify_all()
            return dict(cmd)

    def _cancel_locked(self, cmd_id: str, reason: str) -> None:
        cmd = self._commands.get(cmd_id)
        if cmd is not None and cmd.get("status") == "pending":
            cmd["status"] = "failed"
            cmd["error"] = reason
            cmd["finished_ts"] = time.time()
            self._cond.notify_all()

    def _wait_for(self, cmd_id: str, timeout: float) -> dict[str, Any] | None:
        deadline = time.monotonic() + max(0.0, timeout)
        with self._cond:
            while True:
                cmd = self._commands.get(cmd_id)
                if cmd is None:
                    return None
                if cmd["status"] in {"done", "failed"}:
                    return dict(cmd)
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return None
                self._cond.wait(min(remaining, 0.5))

    def _claimable_locked(self) -> dict[str, Any] | None:
        now = time.time()
        pending: list[dict[str, Any]] = []
        for cmd in self._commands.values():
            if cmd["status"] == "pending":
                pending.append(cmd)
            elif cmd["status"] == "running" and now - float(cmd.get("started_ts") or 0) > COMMAND_RUNNING_STALE_SECONDS:
                cmd["status"] = "pending"  # 桌面端领取后异常退出，重新放回队列
                pending.append(cmd)
        if not pending:
            return None
        pending.sort(key=lambda c: float(c.get("created_ts") or 0))
        return pending[0]

    def next_command(self, wait_seconds: Any = 0) -> dict[str, Any] | None:
        """桌面端长轮询领取一条待执行命令；没有命令时最多等 wait_seconds 秒。"""
        try:
            wait = int(wait_seconds or 0)
        except (TypeError, ValueError):
            wait = 0
        wait = max(0, min(25, wait))
        with self._cond:
            self._last_agent_at = time.time()
            cmd = self._claimable_locked()
            if cmd is None and wait > 0:
                deadline = time.monotonic() + wait
                while cmd is None:
                    remaining = deadline - time.monotonic()
                    if remaining <= 0:
                        break
                    self._cond.wait(min(remaining, 1.0))
                    self._last_agent_at = time.time()
                    cmd = self._claimable_locked()
            if cmd is None:
                return None
            cmd["status"] = "running"
            cmd["started_ts"] = time.time()
            return {"id": cmd["id"], "type": cmd["type"], "payload": dict(cmd["payload"])}

    def complete_command(
        self, command_id: str, *, ok: bool, error: Any = None, result: Any = None
    ) -> dict[str, Any]:
        """桌面端回传命令执行结果；sync 命令的成功结果会直接落缓存（带假空保护）。"""
        with self._cond:
            cmd = self._commands.get(command_id)
            if cmd is None:
                raise CalendarCommandNotFound("任务不存在或已过期")
            if cmd["status"] in {"done", "failed"}:
                return self._public_command(cmd)
            final_ok = bool(ok)
            final_error = str(error or "").strip()
            final_result = result if isinstance(result, dict) else None

            if cmd["type"] == "sync":
                if final_ok:
                    payload = cmd["payload"]
                    events = (final_result or {}).get("events")
                    try:
                        summary = self.store_snapshot(
                            events if isinstance(events, list) else [],
                            range_payload={"start": payload.get("start"), "end": payload.get("end")},
                            source="desktop",
                            force=bool(payload.get("force")),
                        )
                    except (CalendarEmptyGuard, CalendarValidationError) as exc:
                        final_ok = False
                        final_error = str(exc)
                        final_result = None
                    else:
                        final_result = summary
                elif not final_error:
                    final_error = "同步系统日历失败"
            elif cmd["type"] == "create_event":
                if final_ok:
                    info = final_result or {}
                    info.setdefault("title", cmd["payload"].get("title", ""))
                    final_result = info
                elif not final_error:
                    final_error = "创建日历事件失败"
            else:
                final_ok = False
                final_error = "不支持的任务类型"

            cmd["status"] = "done" if final_ok else "failed"
            cmd["error"] = "" if final_ok else final_error
            cmd["result"] = final_result
            cmd["finished_ts"] = time.time()
            self._cond.notify_all()
            return self._public_command(cmd)

    @staticmethod
    def _public_command(cmd: dict[str, Any]) -> dict[str, Any]:
        return {
            "id": cmd["id"],
            "type": cmd["type"],
            "status": cmd["status"],
            "error": str(cmd.get("error") or ""),
            "result": cmd.get("result"),
        }

    def command_status(self, command_id: str) -> dict[str, Any] | None:
        with self._cond:
            cmd = self._commands.get(command_id)
            return self._public_command(cmd) if cmd else None

    # ------------------------------------------------------------ 业务入口

    def request_sync(
        self,
        *,
        start: Any = None,
        end: Any = None,
        force: bool = False,
        wait: bool = True,
        timeout: float = SYNC_WAIT_SECONDS,
    ) -> dict[str, Any]:
        """请求桌面端同步系统日历（阻塞等待桌面端完成，最多 timeout 秒）。"""
        rng = self.compute_range(start, end)
        cmd = self._enqueue("sync", {"start": rng["start"], "end": rng["end"], "force": bool(force)})
        if not wait:
            return {"command_id": cmd["id"], "queued": True, "range": rng}
        done = self._wait_for(cmd["id"], timeout)
        if done is None:
            with self._cond:
                self._cancel_locked(cmd["id"], "桌面端未响应")
            raise CalendarAgentTimeout("未检测到桌面端软件响应，请确认 iWorks 已打开并已授予日历权限后重试")
        if done["status"] != "done":
            raise CalendarCommandFailed(done.get("error") or "同步系统日历失败")
        result = done.get("result") or {}
        return {
            "count": int(result.get("count") or 0),
            "synced_at": str(result.get("synced_at") or ""),
            "range": result.get("range") or rng,
            "source": "desktop",
        }

    def request_create_event(
        self,
        data: Any,
        *,
        wait: bool = True,
        timeout: float = SYNC_WAIT_SECONDS,
    ) -> dict[str, Any]:
        """请求桌面端在系统日历中新建一条事件（仅创建，无改 / 删）。"""
        if not isinstance(data, dict):
            raise CalendarValidationError("请求内容格式不正确")
        title = str(data.get("title") or "").strip()
        if not title:
            raise CalendarValidationError("标题不能为空")
        if len(title) > 200:
            raise CalendarValidationError("标题过长（最多 200 字）")
        start_text = str(data.get("start") or "").strip()
        if not start_text:
            raise CalendarValidationError("开始时间不能为空")
        start_dt = _to_datetime(start_text)
        if start_dt is None:
            raise CalendarValidationError("开始时间格式不正确")
        end_text = str(data.get("end") or "").strip()
        end_dt = _to_datetime(end_text) if end_text else None
        if end_text and end_dt is None:
            raise CalendarValidationError("结束时间格式不正确")
        notes = str(data.get("notes") or "").strip()
        if len(notes) > 2000:
            raise CalendarValidationError("备注过长（最多 2000 字）")
        calendar_name = str(data.get("calendar") or "").strip()[:100]
        payload = {
            "title": title,
            "start": _fmt(start_dt),
            "end": _fmt(end_dt) if end_dt else "",
            "all_day": bool(data.get("all_day")),
            "notes": notes,
            "calendar": calendar_name,
        }
        cmd = self._enqueue("create_event", payload)
        if not wait:
            return {"command_id": cmd["id"], "queued": True}
        done = self._wait_for(cmd["id"], timeout)
        if done is None:
            with self._cond:
                self._cancel_locked(cmd["id"], "桌面端未响应")
            raise CalendarAgentTimeout("未检测到桌面端软件响应，请确认 iWorks 已打开并已授予日历权限后重试")
        if done["status"] != "done":
            raise CalendarCommandFailed(done.get("error") or "创建日历事件失败")
        return done.get("result") or {}
