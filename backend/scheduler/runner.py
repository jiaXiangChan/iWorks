"""调度器（PRD 4.7 / TAS 3.3）。

原则：
- 不复刻原项目已有的调度机制，只提供统一的注册表与生命周期；
- 已迁移任务（housekeeping）按配置间隔执行；未迁移的原有任务以「不可用」占位，
  不伪造执行结果（PRD 变更管理第 7 条）；
- 空闲时按「距下次执行时间」阻塞等待（最长 30 秒），不做高频轮询；
- 单任务异常只记录，不使调度线程退出（TASK-009）。
"""

from __future__ import annotations

import logging
import threading
import time
from dataclasses import dataclass
from datetime import datetime
from typing import TYPE_CHECKING, Callable

if TYPE_CHECKING:
    from app.application import Application

logger = logging.getLogger("iworks.scheduler")

MAX_WAIT_SECONDS = 30.0


@dataclass(frozen=True)
class TaskSpec:
    id: str
    name: str
    description: str
    available: bool
    handler: Callable[["TaskContext"], str] | None = None


@dataclass
class TaskContext:
    app: "Application"
    paths: object
    config: dict
    logger: logging.Logger


class Scheduler:
    def __init__(self, app: "Application", specs: list[TaskSpec]) -> None:
        self.app = app
        self.specs = {spec.id: spec for spec in specs}
        self._lock = threading.RLock()
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._enabled: dict[str, bool] = {}
        self._interval: dict[str, int] = {}
        self._next_run: dict[str, float] = {}
        self._state: dict[str, dict] = {
            spec.id: {
                "last_run_at": None,
                "last_status": "never",
                "last_message": None,
                "runs": 0,
                "failures": 0,
            }
            for spec in specs
        }
        self.reconfigure()

    # ---- 配置 ----
    def reconfigure(self) -> None:
        """按最新配置重算启用状态与间隔；配置改小间隔时立即生效。"""
        now = time.time()
        with self._lock:
            for spec in self.specs.values():
                section = self.app.config.get("tasks", {}).get(spec.id, {})
                enabled = bool(section.get("enabled", False)) and spec.available and spec.handler is not None
                interval = max(30, int(section.get("interval_seconds", 300)))
                self._enabled[spec.id] = enabled
                self._interval[spec.id] = interval
                if enabled:
                    due = now + interval
                    current = self._next_run.get(spec.id)
                    self._next_run[spec.id] = min(due, current) if current else due
                else:
                    self._next_run.pop(spec.id, None)

    # ---- 生命周期 ----
    def start(self) -> None:
        with self._lock:
            if self._thread and self._thread.is_alive():
                return
            self._stop.clear()
            self._thread = threading.Thread(target=self._loop, name="iworks-scheduler", daemon=True)
            self._thread.start()
        logger.info("scheduler started", extra={"tasks": [sid for sid, on in self._enabled.items() if on]})

    def stop(self, timeout: float = 3.0) -> None:
        self._stop.set()
        thread = self._thread
        if thread and thread.is_alive():
            thread.join(timeout=timeout)
        self._thread = None
        logger.info("scheduler stopped")

    @property
    def is_running(self) -> bool:
        thread = self._thread
        return bool(thread and thread.is_alive() and not self._stop.is_set())

    # ---- 查询 / 手动触发 ----
    def snapshot(self) -> list[dict]:
        now = time.time()
        with self._lock:
            result = []
            for spec in self.specs.values():
                state = self._state[spec.id]
                next_ts = self._next_run.get(spec.id)
                result.append(
                    {
                        "id": spec.id,
                        "name": spec.name,
                        "description": spec.description,
                        "available": spec.available,
                        "enabled": self._enabled.get(spec.id, False),
                        "interval_seconds": self._interval.get(spec.id, 300),
                        "next_run_in_seconds": int(max(0, next_ts - now)) if next_ts else None,
                        "next_run_at": _iso(next_ts) if next_ts else None,
                        "last_run_at": state["last_run_at"],
                        "last_status": state["last_status"],
                        "last_message": state["last_message"],
                        "runs": state["runs"],
                        "failures": state["failures"],
                    }
                )
            return result

    def run_task(self, task_id: str, *, trigger: str = "manual") -> dict:
        spec = self.specs.get(task_id)
        if spec is None:
            from app.errors import ApiError

            raise ApiError(404, "task_not_found", f"任务不存在：{task_id}")
        if not spec.available or spec.handler is None:
            from app.errors import ApiError

            raise ApiError(
                409,
                "task_not_available",
                f"任务「{spec.name}」尚未迁移，当前版本只登记不执行",
                {"task_id": task_id},
            )
        self._execute(spec, trigger)
        return next(item for item in self.snapshot() if item["id"] == task_id)

    # ---- 内部 ----
    def _loop(self) -> None:
        while not self._stop.is_set():
            now = time.time()
            with self._lock:
                due = [
                    self.specs[task_id]
                    for task_id, enabled in self._enabled.items()
                    if enabled and self._next_run.get(task_id, now + 1) <= now
                ]
            for spec in due:
                if self._stop.is_set():
                    break
                self._execute(spec, "schedule")

            with self._lock:
                future = [ts for task_id, ts in self._next_run.items() if self._enabled.get(task_id)]
                wait = MAX_WAIT_SECONDS if not future else min(MAX_WAIT_SECONDS, max(1.0, min(future) - time.time()))
            self._stop.wait(wait)

    def _execute(self, spec: TaskSpec, trigger: str) -> None:
        started = datetime.now().astimezone()
        started_perf = time.monotonic()
        status = "ok"
        message = ""
        try:
            assert spec.handler is not None
            message = spec.handler(
                TaskContext(app=self.app, paths=self.app.paths, config=self.app.config, logger=logger)
            ) or "完成"
        except Exception as exc:  # 单任务失败不能拖垮调度线程
            status = "failed"
            message = f"{type(exc).__name__}: {exc}"
            logger.exception("task failed", extra={"task_id": spec.id, "trigger": trigger})
        finished = datetime.now().astimezone()
        duration_ms = int((time.monotonic() - started_perf) * 1000)

        if status == "ok":
            logger.info(
                "task finished",
                extra={"task_id": spec.id, "trigger": trigger, "duration_ms": duration_ms, "detail": message},
            )

        self.app.db.record_task_run(
            task_id=spec.id,
            status=status,
            message=message,
            started_at=started.isoformat(timespec="seconds"),
            finished_at=finished.isoformat(timespec="seconds"),
            duration_ms=duration_ms,
        )

        with self._lock:
            state = self._state[spec.id]
            state["last_run_at"] = started.isoformat(timespec="seconds")
            state["last_status"] = status
            state["last_message"] = message
            state["runs"] += 1
            if status == "failed":
                state["failures"] += 1
            interval = self._interval.get(spec.id, 300)
            if self._enabled.get(spec.id):
                self._next_run[spec.id] = time.time() + interval
            else:
                self._next_run.pop(spec.id, None)


def _iso(timestamp: float | None) -> str | None:
    if not timestamp:
        return None
    return datetime.fromtimestamp(timestamp).astimezone().isoformat(timespec="seconds")
