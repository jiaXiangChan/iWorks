"""数字资产分类规则（移植自原项目 rules.py）。

- 规则文件固定在 `<data_dir>/config/asset_rules.yaml`，分类仅按该文件中的规则生效；
  首次启动只初始化兜底规则「其他」，其他分类规则由桌面端「数据源 › 资产分类规则」配置；
- 旧版本首次启动复制过的内置默认分类（知识/文案/脚本…）会在启动时自动清理，仅保留兜底「其他」；
- 按顺序匹配 path 通配（** 匹配任意层级），第一条命中生效，未命中归 `other`；
- 规则文件变化由 AssetCenter 的轮询线程按 mtime 检测后热重载，只重算 type、不重读正文；
- 文件缺失 / 损坏时保留上一份有效规则，绝不让分类退化或抛异常。
"""

from __future__ import annotations

import json
import logging
import os
import re
import shutil
import threading
from pathlib import Path
from typing import Any

from services import yaml_lite

logger = logging.getLogger("iworks.assets.rules")

_RULES_HEADER = (
    "# iWorks 数字资产分类规则（由桌面端「数据源 › 资产分类规则」与手工编辑共用）\n"
    "# 按顺序匹配，第一条命中生效；修改后 1 轮轮询内自动重新分类（无需重启）\n"
    "# 字段：path 路径通配 / type 类型标识 / name 分类名 / icon 图标 / seq 展示顺序（越小越靠前）\n"
)

# 兜底规则：未在软件中配置分类规则时，所有文档归入「其他」
DEFAULT_RULES: list[dict[str, Any]] = [
    {"path": "**", "type": "other", "name": "其他", "icon": "📁", "seq": 99}
]

# 旧版本首次启动自动复制到数据目录的内置默认规则文件头（用于识别并清理）
_LEGACY_BUILTIN_HEADERS = (
    "# Wayne OS 数字资产分类规则",
    "# iWorks 数字资产分类规则（内置默认",
)


def _quote(value: Any) -> str:
    """JSON 字符串即合法的 YAML 双引号标量，避免中文与特殊字符转义问题。"""
    return json.dumps(str(value), ensure_ascii=False)


def serialize_rules(rules: list[dict[str, Any]]) -> str:
    """把规则列表写回 yaml_lite 可读的 YAML 子集文本。"""
    if not rules:
        return _RULES_HEADER + "rules: []\n"
    lines = [_RULES_HEADER.rstrip("\n"), "rules:"]
    for rule in rules:
        lines.append(f'  - path: {_quote(rule.get("path", ""))}')
        lines.append(f'    type: {_quote(rule.get("type", "other"))}')
        lines.append(f'    name: {_quote(rule.get("name", ""))}')
        lines.append(f'    icon: {_quote(rule.get("icon", "📁"))}')
        icon_color = str(rule.get("icon_color") or "").strip()
        if icon_color:
            lines.append(f'    icon_color: {_quote(icon_color)}')
        try:
            seq = int(rule.get("seq", 0) or 0)
        except (TypeError, ValueError):
            seq = 0
        lines.append(f"    seq: {seq}")
        if bool(rule.get("hidden", False)):
            lines.append("    hidden: true")
    return "\n".join(lines) + "\n"


def _glob_to_regex(pattern: str) -> re.Pattern[str]:
    """只支持 `**` 通配（其余字符转义），两端锚定——裸路径只精确匹配该相对路径。"""
    if pattern == "**":
        return re.compile(".*")
    parts = pattern.split("**")
    out = re.escape(parts[0])
    for part in parts[1:]:
        out += ".*" + re.escape(part)
    return re.compile("^" + out + "$")


class AssetRules:
    def __init__(self, path: Path, bundled_default: Path) -> None:
        self.path = Path(path)
        self.bundled_default = Path(bundled_default)
        self.lock = threading.RLock()
        self.rules: list[tuple[re.Pattern[str], str]] = []  # [(compiled_regex, type)]
        self.labels: dict[str, dict[str, Any]] = {}
        self.raw_rules: list[dict[str, Any]] = []
        self.source_mtime = 0
        self._ensure_file()
        self.load()

    def _ensure_file(self) -> None:
        if self.path.is_file():
            self._migrate_legacy_builtin()
            return
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            if self.bundled_default.is_file():
                shutil.copyfile(self.bundled_default, self.path)
            else:
                self.path.write_text(serialize_rules(DEFAULT_RULES), encoding="utf-8")
        except OSError:
            logger.warning("分类规则文件初始化失败，使用兜底规则", exc_info=True)

    def _migrate_legacy_builtin(self) -> None:
        """旧版本曾把内置默认分类复制到数据目录；检测到该文件时清理为仅保留兜底「其他」。"""
        try:
            text = self.path.read_text(encoding="utf-8")
        except OSError:
            return
        head = text.lstrip("\ufeff").lstrip()
        if not any(head.startswith(marker) for marker in _LEGACY_BUILTIN_HEADERS):
            return
        try:
            self.path.write_text(serialize_rules(DEFAULT_RULES), encoding="utf-8")
            logger.info("已清理旧版内置默认分类规则，仅保留兜底规则")
        except OSError:
            logger.warning("清理旧版内置分类规则失败", exc_info=True)

    def load(self) -> bool:
        """重新读取规则文件。返回是否成功解析并应用。"""
        try:
            mtime = self.path.stat().st_mtime_ns
        except OSError:
            logger.warning("分类规则文件不存在，沿用旧规则")
            return False
        try:
            text = self.path.read_text(encoding="utf-8")
        except OSError:
            logger.warning("分类规则文件读取失败，沿用旧规则", exc_info=True)
            return False

        data = yaml_lite.loads(text)
        if data is None:
            # 空文件 / 纯注释：保留旧规则，记下 mtime 避免每次轮询重复告警
            with self.lock:
                self.source_mtime = mtime
            logger.warning("分类规则文件为空或无法解析，沿用旧规则")
            return False
        if not isinstance(data, dict):
            with self.lock:
                self.source_mtime = mtime
            logger.warning("分类规则文件结构不正确，沿用旧规则")
            return False

        raw = data.get("rules")
        if not isinstance(raw, list):
            raw = []
        rules: list[tuple[re.Pattern[str], str]] = []
        labels: dict[str, dict[str, Any]] = {}
        cleaned: list[dict[str, Any]] = []
        for item in raw:
            if not isinstance(item, dict):
                continue
            path_pattern = item.get("path")
            type_name = item.get("type")
            if not isinstance(path_pattern, str) or not isinstance(type_name, str):
                logger.warning("跳过非法分类规则条目：%r", item)
                continue
            try:
                seq = int(item.get("seq", 0) or 0)
            except (TypeError, ValueError):
                seq = 0
            cleaned.append(dict(item))
            rules.append((_glob_to_regex(path_pattern), type_name))
            if type_name not in labels:  # 同 type 取第一条出现的展示元数据
                labels[type_name] = {
                    "name": str(item.get("name") or type_name),
                    "icon": str(item.get("icon") or "📁"),
                    "icon_color": str(item.get("icon_color") or ""),
                    "hidden": bool(item.get("hidden", False)),
                    "seq": seq,
                }
        with self.lock:
            self.rules = rules
            self.raw_rules = cleaned
            self.labels = labels
            self.source_mtime = mtime
        return True

    def reload_if_changed(self) -> bool:
        """mtime 与上次加载不同则重载；返回是否真的发生了重载。"""
        try:
            mtime = self.path.stat().st_mtime_ns
        except OSError:
            return False
        if mtime == self.source_mtime:
            return False
        self.load()
        return True

    def classify(self, rel_path: str) -> str:
        with self.lock:
            for regex, type_name in self.rules:
                if regex.match(rel_path):
                    return type_name
        return "other"

    def raw_dump(self) -> list[dict[str, Any]]:
        with self.lock:
            return [dict(item) for item in self.raw_rules]

    def labels_dump(self) -> dict[str, dict[str, Any]]:
        with self.lock:
            return {key: dict(value) for key, value in self.labels.items()}

    def save(self, rules: list[dict[str, Any]]) -> bool:
        """原子写回规则文件并重新加载；失败时不破坏旧文件并抛出 OSError。"""
        text = serialize_rules(rules)
        with self.lock:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.with_name(f".{self.path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
            try:
                tmp.write_text(text, encoding="utf-8")
                os.replace(tmp, self.path)
            except OSError:
                try:
                    tmp.unlink()
                except OSError:
                    pass
                raise
        return self.load()
