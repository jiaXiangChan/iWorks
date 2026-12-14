"""SQLite 存储（TAS 3.5 / 7.2 / 7.3）。

只装「软件运行配置 + 状态 + 任务记录」，不承载 Obsidian 内容真相源。
表结构：
    meta         schema_version / 首次启动与引导状态等键值
    config       config 段 → JSON 文本（按顶层段存，PUT 局部更新不互相覆盖）
    task_runs    任务执行记录（PRD TASK-009，异常可追溯）
    migrations   配置/数据结构迁移记录（PRD APP-005 / TAS 7.3 第 5 步）

Schema 版本管理（TAS 7.3「软件升级时必须提供数据库 Schema 版本管理」）：
    v1 → v2  新增 migrations 表；升级只追加表，不改既有列，旧库可直接打开。
    升级时写 meta.upgraded_from 与一条 migrations 记录，便于诊断「哪次启动升的级」。

连接策略：单机单用户、低并发，每次操作短连接（WAL 下开销可忽略），
避免把 sqlite3 连接跨线程传递（原生线程模型不允许）。
"""

from __future__ import annotations

import json
import sqlite3
from datetime import datetime
from pathlib import Path
from typing import Any

SCHEMA_VERSION = 2

#: 版本 → 该版本做了什么。升级时写入 migrations，便于回溯。
SCHEMA_NOTES: dict[int, str] = {
    2: "新增 migrations 表（旧配置迁移留痕，PRD APP-005）",
}

_SCHEMA = """
CREATE TABLE IF NOT EXISTS meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS config (
    section    TEXT PRIMARY KEY,
    value      TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS task_runs (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    task_id    TEXT NOT NULL,
    status     TEXT NOT NULL,
    message    TEXT,
    started_at TEXT NOT NULL,
    finished_at TEXT NOT NULL,
    duration_ms INTEGER NOT NULL DEFAULT 0
);

CREATE INDEX IF NOT EXISTS idx_task_runs_task ON task_runs(task_id, id DESC);

CREATE TABLE IF NOT EXISTS migrations (
    id         INTEGER PRIMARY KEY AUTOINCREMENT,
    kind       TEXT NOT NULL,
    source     TEXT NOT NULL,
    status     TEXT NOT NULL,
    detail     TEXT,
    applied_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_migrations_kind ON migrations(kind, id DESC);
"""


def _now() -> str:
    return datetime.now().astimezone().isoformat(timespec="seconds")


class Database:
    def __init__(self, path: Path) -> None:
        self.path = Path(path)

    # ---- 连接 ----
    def _connect(self) -> sqlite3.Connection:
        connection = sqlite3.connect(self.path, timeout=5.0)
        connection.row_factory = sqlite3.Row
        connection.execute("PRAGMA foreign_keys = ON")
        return connection

    def initialize(self) -> None:
        """建表 + 升级到当前 Schema 版本（幂等）。"""
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self._connect() as connection:
            connection.execute("PRAGMA journal_mode = WAL")
            connection.executescript(_SCHEMA)
            row = connection.execute("SELECT value FROM meta WHERE key = 'schema_version'").fetchone()
            now = _now()

            if row is None:
                connection.execute(
                    "INSERT INTO meta(key, value) VALUES('schema_version', ?)",
                    (str(SCHEMA_VERSION),),
                )
                connection.execute(
                    "INSERT INTO meta(key, value) VALUES('created_at', ?)",
                    (now,),
                )
            else:
                current = _as_version(row["value"])
                if current < SCHEMA_VERSION:
                    note = SCHEMA_NOTES.get(SCHEMA_VERSION, "schema 升级")
                    connection.execute(
                        """
                        INSERT INTO meta(key, value) VALUES('upgraded_from', ?)
                        ON CONFLICT(key) DO UPDATE SET value = excluded.value
                        """,
                        (str(current),),
                    )
                    connection.execute(
                        "UPDATE meta SET value = ? WHERE key = 'schema_version'",
                        (str(SCHEMA_VERSION),),
                    )
                    connection.execute(
                        """
                        INSERT INTO migrations(kind, source, status, detail, applied_at)
                        VALUES('schema', 'local', 'ok', ?, ?)
                        """,
                        (f"schema {current} → {SCHEMA_VERSION}：{note}", now),
                    )
            connection.commit()

    def schema_version(self) -> int:
        with self._connect() as connection:
            row = connection.execute("SELECT value FROM meta WHERE key = 'schema_version'").fetchone()
        return _as_version(row["value"]) if row else 0

    def quick_check(self) -> str:
        """PRAGMA quick_check：环境自检用来确认库文件可读且未损坏（不做全量 integrity_check）。"""
        try:
            with self._connect() as connection:
                row = connection.execute("PRAGMA quick_check").fetchone()
        except sqlite3.Error as exc:
            return f"error: {exc}"
        return str(row[0]) if row else "unknown"

    # ---- meta ----
    def meta_get(self, key: str) -> str | None:
        with self._connect() as connection:
            row = connection.execute("SELECT value FROM meta WHERE key = ?", (key,)).fetchone()
        return str(row["value"]) if row else None

    def meta_set(self, key: str, value: str) -> None:
        self.meta_set_many({key: value})

    def meta_set_many(self, pairs: dict[str, str]) -> None:
        """一次连接写多个键：首次启动要同时落 first_run_at / boot_count 等。"""
        if not pairs:
            return
        with self._connect() as connection:
            for key, value in pairs.items():
                connection.execute(
                    """
                    INSERT INTO meta(key, value) VALUES(?, ?)
                    ON CONFLICT(key) DO UPDATE SET value = excluded.value
                    """,
                    (key, str(value)),
                )
            connection.commit()

    def meta_all(self) -> dict[str, str]:
        with self._connect() as connection:
            rows = connection.execute("SELECT key, value FROM meta").fetchall()
        return {str(row["key"]): str(row["value"]) for row in rows}

    # ---- 配置 ----
    def load_config(self) -> dict[str, Any]:
        with self._connect() as connection:
            rows = connection.execute("SELECT section, value FROM config").fetchall()
        result: dict[str, Any] = {}
        for row in rows:
            try:
                result[row["section"]] = json.loads(row["value"])
            except json.JSONDecodeError:
                # 单段损坏不应导致整个服务起不来（PRD CONFIG-008）：
                # 丢弃该段，回落默认值，并在配置响应里由 app 标记 warning。
                continue
        return result

    def save_config(self, config: dict[str, Any]) -> None:
        timestamp = _now()
        with self._connect() as connection:
            for section, value in config.items():
                connection.execute(
                    """
                    INSERT INTO config(section, value, updated_at) VALUES(?, ?, ?)
                    ON CONFLICT(section) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
                    """,
                    (section, json.dumps(value, ensure_ascii=False), timestamp),
                )
            connection.commit()

    def config_updated_at(self) -> str | None:
        with self._connect() as connection:
            row = connection.execute("SELECT MAX(updated_at) AS ts FROM config").fetchone()
        return row["ts"] if row and row["ts"] else None

    # ---- 任务记录 ----
    def record_task_run(
        self,
        task_id: str,
        status: str,
        message: str,
        started_at: str,
        finished_at: str,
        duration_ms: int,
    ) -> None:
        with self._connect() as connection:
            connection.execute(
                """
                INSERT INTO task_runs(task_id, status, message, started_at, finished_at, duration_ms)
                VALUES(?, ?, ?, ?, ?, ?)
                """,
                (task_id, status, message, started_at, finished_at, duration_ms),
            )
            connection.commit()

    def recent_task_runs(self, limit: int = 20) -> list[dict[str, Any]]:
        with self._connect() as connection:
            rows = connection.execute(
                """
                SELECT task_id, status, message, started_at, finished_at, duration_ms
                FROM task_runs ORDER BY id DESC LIMIT ?
                """,
                (max(1, min(limit, 200)),),
            ).fetchall()
        return [dict(row) for row in rows]

    # ---- 迁移记录 ----
    def record_migration(
        self,
        kind: str,
        source: str,
        detail: str | dict[str, Any],
        *,
        status: str = "ok",
    ) -> None:
        payload = detail if isinstance(detail, str) else json.dumps(detail, ensure_ascii=False)
        with self._connect() as connection:
            connection.execute(
                """
                INSERT INTO migrations(kind, source, status, detail, applied_at)
                VALUES(?, ?, ?, ?, ?)
                """,
                (kind, source, status, payload, _now()),
            )
            connection.commit()

    def recent_migrations(self, limit: int = 20) -> list[dict[str, Any]]:
        with self._connect() as connection:
            rows = connection.execute(
                """
                SELECT kind, source, status, detail, applied_at
                FROM migrations ORDER BY id DESC LIMIT ?
                """,
                (max(1, min(limit, 200)),),
            ).fetchall()
        return [dict(row) for row in rows]


def _as_version(value: Any) -> int:
    try:
        return int(str(value).strip() or 0)
    except (TypeError, ValueError):
        return 0
