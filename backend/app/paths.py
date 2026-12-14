"""运行时路径解析（后端唯一的路径事实来源）。

TAS 7.1：程序目录与用户数据目录必须分离，Obsidian Vault 不迁移、不复制、不移动。

    macOS   ~/Library/Application Support/WayneOS/
            ├── config/     api-token、导入导出配置
            ├── database/   iworks.sqlite
            ├── logs/       backend.log（按大小轮转）
            ├── cache/      派生缓存（可随时重建）
            └── backups/    配置与数据备份

    Windows %APPDATA%/WayneOS/ 同构；其他平台回落 $XDG_DATA_HOME/WayneOS。

`IWORKS_DATA_DIR` 只用于开发与冒烟测试（原生层启动子进程时传入），不作为用户配置项暴露。
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
PROJECT_ROOT = BACKEND_ROOT.parent
DEFAULT_CONFIG_PATH = BACKEND_ROOT / "config" / "default.json"


def default_data_dir() -> Path:
    override = os.environ.get("IWORKS_DATA_DIR", "").strip()
    if override:
        return Path(override).expanduser()

    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / "WayneOS"
    if os.name == "nt":
        base = os.environ.get("APPDATA") or str(Path.home())
        return Path(base) / "WayneOS"
    return Path(os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local" / "share")) / "WayneOS"


class RuntimePaths:
    """用户数据目录布局。所有写盘路径都必须从这里取，不在业务代码里拼字符串。"""

    def __init__(self, data_dir: str | os.PathLike[str] | None = None) -> None:
        self.data_dir = Path(data_dir).expanduser() if data_dir else default_data_dir()

    # ---- 目录 ----
    @property
    def config_dir(self) -> Path:
        return self.data_dir / "config"

    @property
    def database_dir(self) -> Path:
        return self.data_dir / "database"

    @property
    def logs_dir(self) -> Path:
        return self.data_dir / "logs"

    @property
    def cache_dir(self) -> Path:
        return self.data_dir / "cache"

    @property
    def backups_dir(self) -> Path:
        return self.data_dir / "backups"

    # ---- 文件 ----
    @property
    def database_path(self) -> Path:
        return self.database_dir / "iworks.sqlite"

    @property
    def token_path(self) -> Path:
        return self.config_dir / "api-token"

    @property
    def log_path(self) -> Path:
        return self.logs_dir / "backend.log"

    # ---- 程序资源 ----
    @property
    def frontend_dir(self) -> Path:
        """静态前端目录。打包后由原生层用 IWORKS_FRONTEND_DIR 指向 App 内资源副本。"""
        override = os.environ.get("IWORKS_FRONTEND_DIR", "").strip()
        if override:
            return Path(override).expanduser()
        return PROJECT_ROOT / "frontend"

    def ensure(self) -> None:
        """创建目录。config 目录 0700：里面放 api-token。"""
        for directory in (
            self.config_dir,
            self.database_dir,
            self.logs_dir,
            self.cache_dir,
            self.backups_dir,
        ):
            directory.mkdir(parents=True, exist_ok=True)
        try:
            os.chmod(self.config_dir, 0o700)
        except OSError:
            pass

    def as_dict(self) -> dict[str, str]:
        return {
            "data_dir": str(self.data_dir),
            "config_dir": str(self.config_dir),
            "database": str(self.database_path),
            "logs": str(self.logs_dir),
            "cache": str(self.cache_dir),
            "backups": str(self.backups_dir),
            "frontend": str(self.frontend_dir),
        }
