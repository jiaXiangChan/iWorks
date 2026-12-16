"""任务注册表。

`housekeeping` 负责清缓存、裁备份；`vault_index` 已迁移为数字资产索引的定时增量扫描
（常驻的秒级/分钟级轮询由 AssetCenter 的后台线程承担，本任务作为可配置的兜底刷新）；
`calendar_sync` 已迁移为系统日历同步请求（EventKit 读取由桌面端代理执行）。
其余两项仍是原有业务，桌面化之前不实现第二套逻辑：以 available=False 占位，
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
            description="自动清理过期缓存，并保留最近的备份",
            available=True,
            handler=housekeeping,
        ),
        TaskSpec(
            id="vault_index",
            name="Obsidian 索引",
            description="扫描并整理 Obsidian 中的资料",
            available=True,
            handler=vault_index,
        ),
        TaskSpec(
            id="briefing",
            name="今日简报生成",
            description="汇总今日重点、待办与建议",
            available=False,
        ),
        TaskSpec(
            id="calendar_sync",
            name="系统日历同步",
            description="同步系统日历中的近期安排",
            available=True,
            handler=calendar_sync,
        ),
        TaskSpec(
            id="photo_sync",
            name="摄影状态同步",
            description="同步摄影作品的进展",
            available=False,
        ),
    ]


def vault_index(context: TaskContext) -> str:
    """定时增量扫描 Obsidian Vault，更新数字资产索引。

    常驻轮询由 AssetCenter 后台线程按 `polling.vault_poll_seconds` 执行；
    本任务是调度器里的可配置刷新（默认关闭），手动触发时同样增量扫描。
    """
    center = getattr(context.app, "assets", None)
    if center is None:
        return "索引服务尚未就绪"
    changed = center.scan(full=False)
    return f"已索引 {center.count()} 篇，本轮更新 {changed} 篇"


def calendar_sync(context: TaskContext) -> str:
    """提交一次系统日历同步请求。

    EventKit 读取由桌面端代理执行（常驻秒级同步由桌面端按配置间隔自动完成），
    这里只入队一条同步命令；桌面端未运行时命令保留到过期，不会阻塞调度线程。
    """
    center = getattr(context.app, "calendar", None)
    if center is None:
        return "日历服务尚未就绪"
    result = center.request_sync(wait=False)
    if center.agent_connected:
        return "已请求桌面端同步系统日历"
    rng = result.get("range") or {}
    return f"已提交系统日历同步请求（{rng.get('start', '')} 起），将在桌面端运行时执行"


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
