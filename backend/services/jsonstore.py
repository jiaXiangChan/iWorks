"""轻量 JSON 存储助手：原子写 + 宽松读。

原项目的 `store.py` 只做三件事（ensure_dir / load_json / save_json），这里用标准库
按 iWorks 的约定重写：临时文件 + fsync + os.replace，权限从创建时即收紧到 0600。
"""

from __future__ import annotations

import json
import os
import threading
from pathlib import Path
from typing import Any


def ensure_dir(path: str | os.PathLike[str]) -> None:
    Path(path).mkdir(parents=True, exist_ok=True)


def load_json(path: str | os.PathLike[str], default: Any = None) -> Any:
    """读取 JSON；文件不存在、不可读或内容不是合法 JSON 时返回 default。"""
    try:
        with Path(path).open("r", encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return default


def save_json(path: str | os.PathLike[str], payload: Any, *, mode: int = 0o600, indent: int = 2) -> None:
    """原子写 JSON：同目录临时文件 + fsync + os.replace。"""
    target = Path(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    data = json.dumps(payload, ensure_ascii=False, indent=indent).encode("utf-8")
    tmp = target.with_name(f".{target.name}.{os.getpid()}.{threading.get_ident()}.tmp")
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp, target)
        try:
            os.chmod(target, mode)
        except OSError:
            pass
    finally:
        try:
            if tmp.exists():
                tmp.unlink()
        except OSError:
            pass
