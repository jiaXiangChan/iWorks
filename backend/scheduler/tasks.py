"""任务注册表。

`housekeeping` 是本阶段唯一真正执行的任务（清缓存、裁备份）。
其余四项是原有业务，桌面化之前不实现第二套逻辑：以 available=False 占位，
配置可改但不会执行，接口明确返回 409 而不是假装成功。
"""

from __future__ import annotations

import time
from pathlib import Path

from scheduler.runner import TaskContext, TaskSpec

CACHE_MAX_AGE_SECONDS = 7 * 24 * 3600
BACKUP_KEEP = 20


def build_specs() -> list[TaskSpec]:
    return [
        TaskSpec(
            id="housekeeping",
            name="运行环境维护",
            description="清理超过 7 天的缓存文件，备份目录只保留最近 20 份",
            available=True,
            handler=housekeeping,
        ),
        TaskSpec(
            id="vault_index",
            name="Obsidian 索引",
            description="原有 Vault 扫描与增量索引，待 Phase 1 审查原项目后接入",
            available=False,
        ),
        TaskSpec(
            id="briefing",
            name="今日简报生成",
            description="原有简报生成链路，待业务迁移后接入",
            available=False,
        ),
        TaskSpec(
            id="calendar_sync",
            name="系统日历同步",
            description="原生层接 EventKit 后由管理层驱动，不在后端重复实现",
            available=False,
        ),
        TaskSpec(
            id="photo_sync",
            name="摄影状态同步",
            description="原有摄影状态机，待业务迁移后接入",
            available=False,
        ),
    ]


def housekeeping(context: TaskContext) -> str:
    paths = context.paths
    cutoff = time.time() - CACHE_MAX_AGE_SECONDS

    removed = 0
    freed = 0
    for entry in paths.cache_dir.rglob("*"):
        if not entry.is_file():
            continue
        try:
            stat = entry.stat()
        except OSError:
            continue
        if stat.st_mtime >= cutoff:
            continue
        try:
            entry.unlink()
            removed += 1
            freed += stat.st_size
        except OSError:
            continue

    pruned_backups = _prune_backups(paths.backups_dir)
    return f"清理缓存 {removed} 个文件（{freed // 1024} KB），裁剪备份 {pruned_backups} 份"


def _prune_backups(directory: Path) -> int:
    if not directory.is_dir():
        return 0
    backups = sorted(directory.glob("config-*.json"), key=lambda item: item.stat().st_mtime, reverse=True)
    removed = 0
    for stale in backups[BACKUP_KEEP:]:
        try:
            stale.unlink()
            removed += 1
        except OSError:
            continue
    return removed
