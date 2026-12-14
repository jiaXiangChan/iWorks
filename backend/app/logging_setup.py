"""结构化日志（TAS 3.3 / PRD 4.8）。

- 单文件 `logs/backend.log`，JSON Lines，按大小轮转（LOG-007/008，防止无限增长）。
- 轮转由 RotatingFileHandler 负责：max_bytes + backup_count 走配置，改配置后重启生效。
- 标准输出同样写 JSON，方便原生层把子进程输出重定向归档。
"""

from __future__ import annotations

import json
import logging
from datetime import datetime
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Any

_RESERVED = set(logging.LogRecord("", 0, "", 0, "", (), None).__dict__) | {
    "message",
    "asctime",
    "taskName",
}


class JsonFormatter(logging.Formatter):
    """一行一条，字段固定：ts / level / logger / event + 调用方附加字段。"""

    def format(self, record: logging.LogRecord) -> str:
        payload: dict[str, Any] = {
            "ts": datetime.fromtimestamp(record.created).astimezone().isoformat(timespec="milliseconds"),
            "level": record.levelname,
            "logger": record.name,
            "event": record.getMessage(),
        }
        for key, value in record.__dict__.items():
            if key in _RESERVED or key.startswith("_"):
                continue
            payload[key] = value
        if record.exc_info:
            payload["error"] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False, default=str)


def setup_logging(
    logs_dir: Path,
    level: str = "INFO",
    max_bytes: int = 5 * 1024 * 1024,
    backup_count: int = 3,
) -> logging.Logger:
    """安装根日志处理器；重复调用会先移除旧处理器，避免热更新后日志翻倍。"""
    logs_dir.mkdir(parents=True, exist_ok=True)
    formatter = JsonFormatter()

    root = logging.getLogger()
    for handler in list(root.handlers):
        root.removeHandler(handler)
        handler.close()

    root.setLevel(getattr(logging, level.upper(), logging.INFO))

    file_handler = RotatingFileHandler(
        logs_dir / "backend.log",
        maxBytes=max_bytes,
        backupCount=backup_count,
        encoding="utf-8",
    )
    file_handler.setFormatter(formatter)
    root.addHandler(file_handler)

    console = logging.StreamHandler()
    console.setFormatter(formatter)
    root.addHandler(console)

    # 每个请求都打 access log 会淹没有效信息，HTTP 日志默认只留 warning 以上。
    logging.getLogger("iworks.http").setLevel(logging.WARNING)

    logger = logging.getLogger("iworks")
    logger.info(
        "logging ready",
        extra={"log_dir": str(logs_dir), "level": level, "max_bytes": max_bytes, "backup_count": backup_count},
    )
    return logger
