"""数字资产中心：Obsidian Vault 扫描、增量轮询、分类、备注与内容读取。

核心逻辑从原项目 `scanner.py` / `notes.py` / `server.py` 资产接口移植，并适配 iWorks 的路径与配置：

- **只读 Vault**：只索引 `.md` 文档，跳过隐藏目录（`.` 开头）与 `workspace.ignore_dirs`；
  绝不创建、修改、移动或删除 Vault 内的任何文件；
- **索引缓存**：`<data_dir>/cache/assets/{assets.json,last_scan.json}`（派生数据，可随时重建）；
- **本地备注**：`<data_dir>/notes/<asset_id>.json`（用户数据，独立于索引，不写回 Obsidian）；
- **分类规则**：`<data_dir>/config/asset_rules.yaml`（只按该文件规则分类，首次启动仅初始化兜底「其他」；规则由桌面端「数据源 › 资产分类规则」配置）；
- **轮询**：后台线程按 `polling.vault_poll_seconds` 增量扫描（mtime_ns + size 判断变化），
  同时检测分类规则文件 mtime 变化，只重算 type 不重读正文。

时间字段约定：对外接口的 `mtime` / `scanned_at` / `updated_at` 均为 Unix 毫秒整数（与原项目一致）。
"""

from __future__ import annotations

import hashlib
import json
import logging
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any
from urllib.parse import quote

from app.paths import BACKEND_ROOT, RuntimePaths
from services import yaml_lite
from services.asset_rules import AssetRules

SCHEMA_VERSION = 2  # v1 → v2：新增 body_hash / first_seen / body_changed_at（正文指纹，供后续简报等复用）
FM_RE = re.compile(r"^---\s*\n(.*?)\n---\s*\n?", re.S | re.M)
BUNDLED_RULES_PATH = BACKEND_ROOT / "config" / "asset_rules.yaml"
MAX_NOTE_CHARS = 20000
_LAST_SCAN_FLUSH_INTERVAL = 60.0


class AssetNotFound(LookupError):
    """资产不在索引中（已删除或 id 非法）。"""


class AssetUnavailable(LookupError):
    """资产存在但文件读不到 / 无法处理。"""


def asset_id(rel_path: str) -> str:
    return hashlib.sha256(rel_path.encode("utf-8")).hexdigest()[:16]


def _normalize_vault(value: Any) -> str:
    text = str(value or "").strip()
    if not text:
        return ""
    return os.path.expanduser(text)


def _normalize_ignore(value: Any) -> set[str]:
    if isinstance(value, str):
        items: list[Any] = value.replace(",", "\n").splitlines()
    elif isinstance(value, (list, tuple, set)):
        items = list(value)
    else:
        items = []
    return {str(item).strip() for item in items if str(item).strip()}


def _poll_seconds(value: Any) -> int:
    try:
        number = int(value)
    except (TypeError, ValueError):
        number = 30
    return max(5, number)


def _rule_seq(item: dict[str, Any]) -> int:
    try:
        return int(item.get("seq", 0) or 0)
    except (TypeError, ValueError):
        return 0


def _normalize_rule_folder(value: str) -> str:
    """把用户选择的文件夹规范成 Vault 内相对路径（去掉首尾 / 与 /**）。"""
    raw = str(value or "").strip().replace("\\", "/")
    if raw.endswith("/**"):
        raw = raw[:-3]
    raw = raw.strip("/")
    if not raw or raw in {".", "**"}:
        raise ValueError("请选择 Vault 内的子文件夹")
    if "*" in raw:
        raise ValueError("文件夹路径不能包含通配符")
    parts = [part for part in raw.split("/") if part]
    if any(part in {".", ".."} for part in parts):
        raise ValueError("文件夹路径不合法")
    return "/".join(parts)


def _normalize_frontmatter(value: Any) -> dict[str, Any]:
    """统一 tags / 标量字段，保证索引侧拿到可 JSON 序列化的结构。"""
    if not isinstance(value, dict):
        return {}
    out = {str(key): item for key, item in value.items()}
    tags = out.get("tags")
    if isinstance(tags, str):
        out["tags"] = [tags] if tags else []
    elif isinstance(tags, list):
        out["tags"] = [str(item) for item in tags]
    elif tags is None:
        pass
    else:
        out["tags"] = [str(tags)]
    for key in ("status", "project"):
        if key in out and out[key] is not None and not isinstance(out[key], str):
            out[key] = str(out[key])
    return out


def parse_frontmatter(text: str) -> dict[str, Any]:
    match = FM_RE.match(text)
    if not match:
        return {}
    return _normalize_frontmatter(yaml_lite.loads(match.group(1)))


def _load_json(path: Path) -> Any:
    try:
        with path.open("r", encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return None


def _atomic_write_json(path: Path, payload: Any, *, mode: int = 0o600) -> None:
    """原子写 JSON：同目录临时文件 + fsync + os.replace，权限从创建时就收紧。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    tmp = path.with_name(f".{path.name}.{os.getpid()}.{threading.get_ident()}.tmp")
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, mode)
        with os.fdopen(fd, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp, path)
    except Exception:
        try:
            tmp.unlink()
        except OSError:
            pass
        raise


class AssetCenter:
    def __init__(
        self,
        paths: RuntimePaths,
        config: dict[str, Any],
        *,
        bundled_rules: Path | None = None,
    ) -> None:
        self.paths = paths
        self.logger = logging.getLogger("iworks.assets")
        self._lock = threading.RLock()
        workspace = config.get("workspace") or {}
        self.vault = _normalize_vault(workspace.get("vault_path"))
        self.ignore_dirs = _normalize_ignore(workspace.get("ignore_dirs"))
        self.poll_seconds = _poll_seconds((config.get("polling") or {}).get("vault_poll_seconds"))

        self.notes_dir = paths.data_dir / "notes"
        self.index_dir = paths.cache_dir / "assets"
        self.index_path = self.index_dir / "assets.json"
        self.last_scan_path = self.index_dir / "last_scan.json"

        self.rules = AssetRules(paths.config_dir / "asset_rules.yaml", bundled_rules or BUNDLED_RULES_PATH)

        self.assets: dict[str, dict[str, Any]] = {}
        self.last_scan: dict[str, list[int]] = {}
        self.scanned_at = 0
        self.rev = 0  # 索引修订号：有变更即 +1（供后续模块判断缓存失效）
        self._last_last_scan_flush = 0.0

        self._stop = threading.Event()
        self._wake = threading.Event()
        self._thread: threading.Thread | None = None
        # 资产数据只来自「数据源」页面配置的 Vault：未配置 Vault 时不展示旧缓存索引
        if self.vault:
            self._load_index()
            # 启动时按当前分类规则校正缓存中的 type（规则被清理或修改后立即生效）
            self._sync_types_with_rules()

    # ---------------------------------------------------------------- 索引持久化

    def _load_index(self) -> None:
        data = _load_json(self.index_path)
        if not (isinstance(data, dict) and isinstance(data.get("assets"), list)):
            return
        self.assets = {
            item["id"]: item
            for item in data["assets"]
            if isinstance(item, dict) and item.get("id")
        }
        try:
            version = int(data.get("schema_version") or 1)
        except (TypeError, ValueError):
            version = 1
        try:
            self.scanned_at = int(data.get("scanned_at") or 0)
        except (TypeError, ValueError):
            self.scanned_at = 0
        if version < SCHEMA_VERSION:
            # 旧索引没有正文指纹：清空增量时间戳，逼下一轮扫描逐文件回填
            self.last_scan = {}
            return
        last = _load_json(self.last_scan_path)
        self.last_scan = last if isinstance(last, dict) else {}

    def write_index(self, *, flush_last_scan: bool = True) -> None:
        with self._lock:
            payload = {
                "schema_version": SCHEMA_VERSION,
                "scanned_at": self.scanned_at,
                "assets": sorted(self.assets.values(), key=lambda item: item.get("path", "")),
            }
            _atomic_write_json(self.index_path, payload)
            # last_scan.json 只服务崩溃后的增量恢复：落后一轮无碍，60s 节流落盘
            now = time.time()
            if flush_last_scan or now - self._last_last_scan_flush >= _LAST_SCAN_FLUSH_INTERVAL:
                _atomic_write_json(self.last_scan_path, self.last_scan)
                self._last_last_scan_flush = now

    # ---------------------------------------------------------------- 扫描

    def scan(self, *, full: bool = False) -> int:
        """执行一轮扫描（full=True 全量重解析，否则增量），返回发生变化的文件数。"""
        with self._lock:
            vault = self.vault
            if not vault or not os.path.isdir(vault):
                return 0
            new_last_scan: dict[str, list[int]] = {}
            changed = 0
            path_to_id = {asset["path"]: asset["id"] for asset in self.assets.values()}
            ignore = {item.strip("/") for item in self.ignore_dirs if item.strip("/")}
            for root, dirs, files in os.walk(vault):
                rel_root = os.path.relpath(root, vault).replace(os.sep, "/")
                # 跳过隐藏目录 + 用户配置的忽略目录（兼容仅目录名与 Vault 内相对路径，连同子目录全部忽略）
                kept_dirs: list[str] = []
                for name in dirs:
                    if name.startswith("."):
                        continue
                    rel_dir = name if rel_root == "." else f"{rel_root}/{name}"
                    if name in ignore or rel_dir in ignore:
                        continue
                    kept_dirs.append(name)
                dirs[:] = kept_dirs
                for filename in files:
                    if not filename.lower().endswith(".md"):
                        continue
                    full_path = os.path.join(root, filename)
                    rel = os.path.relpath(full_path, vault).replace(os.sep, "/")
                    try:
                        stat = os.stat(full_path)
                    except OSError:
                        continue
                    key = [stat.st_mtime_ns, stat.st_size]
                    new_last_scan[rel] = key
                    if not full and self.last_scan.get(rel) == key and rel in path_to_id:
                        continue
                    changed += 1
                    self._reparse(full_path, rel, stat, path_to_id)

            removed = [rel for rel in self.last_scan if rel not in new_last_scan]
            for rel in removed:
                fid = path_to_id.get(rel)
                if fid:
                    self.assets.pop(fid, None)
                    changed += 1

            self.last_scan = new_last_scan
            self.scanned_at = int(time.time() * 1000)
            if changed or full:
                self.rev += 1
                self.write_index(flush_last_scan=full)
        return changed

    def full_scan(self) -> dict[str, Any]:
        """强制全量重扫（对应前端「重新扫描」）：顺带清理孤儿备注。"""
        changed = self.scan(full=True)
        removed_notes = self.cleanup_notes()
        with self._lock:
            total = len(self.assets)
            scanned_at = self.scanned_at
        return {
            "changed": changed,
            "total": total,
            "scanned_at": scanned_at,
            "removed_notes": removed_notes,
        }

    def _reparse(self, full_path: str, rel: str, stat: os.stat_result, path_to_id: dict[str, str]) -> None:
        fid = path_to_id.get(rel) or asset_id(rel)
        frontmatter: dict[str, Any] = {}
        body = ""
        try:
            with open(full_path, "r", encoding="utf-8") as handle:
                raw = handle.read()
            frontmatter = parse_frontmatter(raw[:20000])
            match = FM_RE.match(raw)
            body = raw[match.end():] if match else raw
        except (OSError, UnicodeDecodeError):
            pass
        # 正文指纹只取 frontmatter 之后的正文：只改状态/标签等元数据写回不算「内容改动」
        body_hash = hashlib.sha256(body.encode("utf-8")).hexdigest()[:16]
        mtime_ms = stat.st_mtime_ns // 1_000_000
        prev = self.assets.get(fid) or {}
        prev_hash = prev.get("body_hash")
        if prev_hash is None:
            birth = int(float(getattr(stat, "st_birthtime", 0) or 0) * 1000)
            first_seen = birth if 0 < birth <= mtime_ms else mtime_ms
            body_changed_at = mtime_ms
        else:
            first_seen = int(prev.get("first_seen") or mtime_ms)
            body_changed_at = (
                mtime_ms
                if prev_hash != body_hash
                else int(prev.get("body_changed_at") or mtime_ms)
            )
        self.assets[fid] = {
            "id": fid,
            "path": rel,
            "name": os.path.splitext(os.path.basename(full_path))[0],
            "extension": "md",
            "type": self.rules.classify(rel),
            "mtime": mtime_ms,
            "size": stat.st_size,
            "body_hash": body_hash,
            "first_seen": first_seen,
            "body_changed_at": body_changed_at,
            "tags": frontmatter.get("tags") or [],
            "status": frontmatter.get("status"),
            "project": frontmatter.get("project"),
            "frontmatter": frontmatter,
            "last_scanned": int(time.time() * 1000),
        }

    def _reclassify(self) -> None:
        """分类规则热更新：只按新规则重算 type，不重读文件内容。"""
        with self._lock:
            for asset in self.assets.values():
                asset["type"] = self.rules.classify(asset["path"])
            self.rev += 1
            self.write_index(flush_last_scan=False)

    def _sync_types_with_rules(self) -> None:
        """启动加载索引后按当前规则校正 type；无变化时不改修订号也不写盘。"""
        changed = False
        with self._lock:
            for asset in self.assets.values():
                new_type = self.rules.classify(asset["path"])
                if asset.get("type") != new_type:
                    asset["type"] = new_type
                    changed = True
            if changed:
                self.rev += 1
                self.write_index(flush_last_scan=False)

    # ---------------------------------------------------------------- 生命周期与轮询

    def start(self) -> None:
        with self._lock:
            if self._thread and self._thread.is_alive():
                return
            self._stop.clear()
            self._thread = threading.Thread(target=self._watch_loop, name="iworks-assets", daemon=True)
            self._thread.start()
        self.logger.info(
            "asset watcher started",
            extra={"vault_configured": bool(self.vault), "poll_seconds": self.poll_seconds},
        )

    def stop(self, timeout: float = 3.0) -> None:
        self._stop.set()
        self._wake.set()
        thread = self._thread
        if thread and thread.is_alive():
            thread.join(timeout=timeout)
        self._thread = None
        if self.scanned_at:
            try:
                self.write_index(flush_last_scan=True)
            except OSError:
                self.logger.warning("资产索引落盘失败", exc_info=True)
        self.logger.info("asset watcher stopped")

    @property
    def watching(self) -> bool:
        thread = self._thread
        return bool(thread and thread.is_alive() and not self._stop.is_set())

    def _watch_loop(self) -> None:
        while not self._stop.is_set():
            started = time.monotonic()
            try:
                if self.rules.reload_if_changed():
                    self._reclassify()
                    self.logger.info("asset rules reloaded", extra={"rules": len(self.rules.raw_dump())})
                changed = self.scan(full=False)
                if changed:
                    self.logger.info(
                        "vault scanned",
                        extra={"changed": changed, "total": len(self.assets)},
                    )
            except Exception:  # 单轮扫描失败不能让轮询线程退出
                self.logger.exception("asset watch iteration failed")
            elapsed = time.monotonic() - started
            delay = max(1.0, float(self.poll_seconds) - elapsed)
            self._wake.wait(delay)
            self._wake.clear()

    def apply_config(self, config: dict[str, Any]) -> None:
        """配置热更新：Vault 路径 / 忽略目录变化时立即重扫，轮询间隔变化下一轮生效。"""
        workspace = config.get("workspace") or {}
        vault = _normalize_vault(workspace.get("vault_path"))
        ignore = _normalize_ignore(workspace.get("ignore_dirs"))
        poll = _poll_seconds((config.get("polling") or {}).get("vault_poll_seconds"))
        with self._lock:
            vault_changed = vault != self.vault
            ignore_changed = ignore != self.ignore_dirs
            poll_changed = poll != self.poll_seconds
            self.ignore_dirs = ignore
            self.poll_seconds = poll
            if vault_changed:
                self.vault = vault
                self.assets.clear()
                self.last_scan.clear()
                self.scanned_at = 0
        if vault_changed or ignore_changed:
            changed = self.scan(full=vault_changed)
            self.logger.info(
                "asset center reconfigured",
                extra={
                    "vault_changed": vault_changed,
                    "ignore_changed": ignore_changed,
                    "changed": changed,
                    "total": self.count(),
                },
            )
        if poll_changed or vault_changed:
            self._wake.set()

    # ---------------------------------------------------------------- 查询

    def count(self) -> int:
        with self._lock:
            return len(self.assets)

    def stats(self) -> dict[str, Any]:
        with self._lock:
            by_type: dict[str, int] = {}
            for asset in self.assets.values():
                by_type[asset["type"]] = by_type.get(asset["type"], 0) + 1
            total = len(self.assets)
            scanned_at = self.scanned_at
            rev = self.rev
            asset_ids = set(self.assets)
            vault = self.vault
        entries = self._note_entries()
        notes_count = sum(1 for note_id in entries if note_id in asset_ids)
        return {
            "total": total,
            "by_type": by_type,
            "scanned_at": scanned_at,
            "rev": rev,
            "notes_count": notes_count,
            "vault_configured": bool(vault),
            "vault_ready": bool(vault and os.path.isdir(vault)),
        }

    def meta(self) -> dict[str, Any]:
        return {"labels": self.rules.labels_dump()}

    # ---------------------------------------------------------------- 分类规则维护

    def rules_payload(self) -> dict[str, Any]:
        return {"rules": self.rules.raw_dump(), "labels": self.rules.labels_dump()}

    def add_rule(
        self,
        *,
        path: str,
        name: str,
        icon: str = "",
        icon_color: str = "",
        seq: Any = None,
    ) -> dict[str, Any]:
        """新增一条分类规则：path 为 Vault 内文件夹相对路径，按顺序匹配，新规则插在兜底规则 ** 之前。"""
        rel = _normalize_rule_folder(path)
        clean_name = str(name or "").strip()
        if not clean_name:
            raise ValueError("请填写分类名")
        clean_icon = str(icon or "").strip() or "📁"
        clean_color = str(icon_color or "").strip()
        if clean_color:
            if not re.fullmatch(r"#[0-9A-Fa-f]{6}", clean_color):
                raise ValueError("图标颜色需为 #RRGGBB 格式")
            clean_color = clean_color.upper()
        with self._lock:
            vault = self.vault
        if not vault:
            raise ValueError("请先在数据源中配置 Obsidian Vault")
        if not (Path(vault) / rel).is_dir():
            raise ValueError(f"Vault 中不存在该文件夹：{rel}")

        existing = self.rules.raw_dump()
        pattern = f"{rel}/**"
        if any(str(item.get("path") or "") == pattern for item in existing):
            raise ValueError("该文件夹已有分类规则")

        if seq is None or str(seq).strip() == "":
            parsed_seq = max((_rule_seq(item) for item in existing), default=0) + 1
        else:
            try:
                parsed_seq = int(seq)
            except (TypeError, ValueError):
                raise ValueError("优先级需为整数") from None
            if not 0 <= parsed_seq <= 9999:
                raise ValueError("优先级需在 0 到 9999 之间")

        type_name = ""
        for item in existing:
            if str(item.get("name") or "").strip() == clean_name:
                type_name = str(item.get("type") or "")
                if type_name:
                    break
        if not type_name:
            type_name = "cat_" + hashlib.sha1(rel.encode("utf-8")).hexdigest()[:8]

        rule: dict[str, Any] = {
            "path": pattern,
            "type": type_name,
            "name": clean_name,
            "icon": clean_icon,
            "seq": parsed_seq,
        }
        if clean_color:
            rule["icon_color"] = clean_color
        updated = list(existing)
        insert_at = next(
            (index for index, item in enumerate(updated) if str(item.get("path") or "") == "**"),
            len(updated),
        )
        updated.insert(insert_at, rule)
        if not self.rules.save(updated):
            raise ValueError("分类规则保存失败")
        self._reclassify()
        self.logger.info("asset rule added", extra={"path": pattern, "type": type_name})
        return {"rule": rule, **self.rules_payload()}

    def update_rule(
        self,
        index: int,
        *,
        path: str = "",
        name: str,
        icon: str = "",
        icon_color: str = "",
        seq: Any = None,
    ) -> dict[str, Any]:
        """编辑指定序号的分类规则：保持 type 与所在顺序不变，可改文件夹、分类名、图标、颜色与优先级。"""
        existing = self.rules.raw_dump()
        if index < 0 or index >= len(existing):
            raise ValueError("分类规则不存在")
        current = existing[index]
        clean_name = str(name or "").strip()
        if not clean_name:
            raise ValueError("请填写分类名")
        clean_icon = str(icon or "").strip() or "📁"
        clean_color = str(icon_color or "").strip()
        if clean_color:
            if not re.fullmatch(r"#[0-9A-Fa-f]{6}", clean_color):
                raise ValueError("图标颜色需为 #RRGGBB 格式")
            clean_color = clean_color.upper()

        if seq is None or str(seq).strip() == "":
            parsed_seq = _rule_seq(current)
        else:
            try:
                parsed_seq = int(seq)
            except (TypeError, ValueError):
                raise ValueError("优先级需为整数") from None
            if not 0 <= parsed_seq <= 9999:
                raise ValueError("优先级需在 0 到 9999 之间")

        current_pattern = str(current.get("path") or "")
        if current_pattern == "**":
            pattern = "**"
        else:
            rel = _normalize_rule_folder(path)
            with self._lock:
                vault = self.vault
            if not vault:
                raise ValueError("请先在数据源中配置 Obsidian Vault")
            if not (Path(vault) / rel).is_dir():
                raise ValueError(f"Vault 中不存在该文件夹：{rel}")
            pattern = f"{rel}/**"
            if any(
                position != index and str(item.get("path") or "") == pattern
                for position, item in enumerate(existing)
            ):
                raise ValueError("该文件夹已有分类规则")

        updated_rule = dict(current)
        updated_rule.update(
            {
                "path": pattern,
                "name": clean_name,
                "icon": clean_icon,
                "seq": parsed_seq,
            }
        )
        if clean_color:
            updated_rule["icon_color"] = clean_color
        else:
            updated_rule.pop("icon_color", None)

        updated = list(existing)
        updated[index] = updated_rule
        if not self.rules.save(updated):
            raise ValueError("分类规则保存失败")
        self._reclassify()
        self.logger.info(
            "asset rule updated",
            extra={"path": pattern, "type": updated_rule.get("type")},
        )
        return {"rule": updated_rule, **self.rules_payload()}

    def remove_rule(self, index: int) -> dict[str, Any]:
        """按规则文件中的序号移除一条分类规则；默认兜底规则 ** 不可删除。"""
        existing = self.rules.raw_dump()
        if index < 0 or index >= len(existing):
            raise ValueError("分类规则不存在")
        target = existing[index]
        if str(target.get("path") or "") == "**":
            raise ValueError("默认兜底规则不可删除")
        updated = [item for position, item in enumerate(existing) if position != index]
        if not self.rules.save(updated):
            raise ValueError("分类规则保存失败")
        self._reclassify()
        self.logger.info(
            "asset rule removed",
            extra={"path": target.get("path"), "type": target.get("type")},
        )
        return self.rules_payload()

    def list_assets(self, type_filter: str = "", *, page: int = 1, page_size: int = 50) -> dict[str, Any]:
        with self._lock:
            rows = [
                {
                    "id": asset["id"],
                    "name": asset["name"],
                    "path": asset["path"],
                    "type": asset["type"],
                    "size": asset["size"],
                    "mtime": asset["mtime"],
                    "status": asset.get("status"),
                }
                for asset in self.assets.values()
                if not type_filter or asset["type"] == type_filter
            ]
        rows.sort(key=lambda item: (-int(item["mtime"] or 0), item["path"]))
        total = len(rows)
        page = max(1, page)
        page_size = min(max(1, page_size), 200)
        start = (page - 1) * page_size
        items = rows[start:start + page_size]
        for item in items:
            item["has_note"] = self._note_path(item["id"]).is_file()
        return {"list": items, "total": total, "page": page}

    def require_asset(self, asset_id_value: str) -> dict[str, Any]:
        with self._lock:
            asset = self.assets.get(asset_id_value)
        if asset is None:
            raise AssetNotFound("资产不存在")
        return dict(asset)

    def read_content(self, asset_id_value: str) -> dict[str, Any]:
        asset = self.require_asset(asset_id_value)
        path = self._abs_path(asset["path"])
        if path is None or not path.is_file():
            raise AssetUnavailable("文件不存在或已被移动")
        base = {
            "id": asset["id"],
            "path": asset["path"],
            "extension": asset.get("extension", "md"),
            "size": asset["size"],
            "mtime": asset["mtime"],
        }
        try:
            with path.open("r", encoding="utf-8") as handle:
                base["content"] = handle.read()
        except (OSError, UnicodeDecodeError):
            base["content"] = None
            base["note"] = "文件读取失败，请检查文件权限或编码"
        return base

    def open_in_obsidian(self, asset_id_value: str) -> None:
        """用 Obsidian 官方 deep link 打开该笔记并聚焦（仅 macOS 可用）。"""
        asset = self.require_asset(asset_id_value)
        path = self._abs_path(asset["path"])
        if path is None or not path.exists():
            raise AssetUnavailable("文件不存在或已被移动")
        if sys.platform != "darwin":
            raise AssetUnavailable("当前系统暂不支持直接唤起 Obsidian")
        uri = "obsidian://open?path=" + quote(str(path), safe="/")
        try:
            subprocess.run(
                ["open", uri],
                check=True,
                timeout=10,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
        except (OSError, subprocess.SubprocessError) as exc:
            raise AssetUnavailable("无法唤起 Obsidian，请确认已安装") from exc

    def _abs_path(self, rel: str) -> Path | None:
        if not self.vault:
            return None
        try:
            root = Path(self.vault).expanduser().resolve()
            candidate = (root / rel).resolve()
        except OSError:
            return None
        if candidate != root and root not in candidate.parents:
            return None
        return candidate

    # ---------------------------------------------------------------- 本地备注

    def _note_path(self, asset_id_value: str) -> Path:
        return self.notes_dir / f"{asset_id_value}.json"

    def _load_note(self, asset_id_value: str) -> dict[str, Any] | None:
        data = _load_json(self._note_path(asset_id_value))
        if isinstance(data, dict) and str(data.get("content") or "").strip():
            return data
        return None

    def _note_entries(self) -> dict[str, dict[str, Any]]:
        entries: dict[str, dict[str, Any]] = {}
        if not self.notes_dir.is_dir():
            return entries
        try:
            names = os.listdir(self.notes_dir)
        except OSError:
            return entries
        for name in names:
            if not name.endswith(".json"):
                continue
            note = _load_json(self.notes_dir / name)
            if isinstance(note, dict) and str(note.get("content") or "").strip():
                entries[name[:-5]] = note
        return entries

    def get_note(self, asset_id_value: str) -> dict[str, Any]:
        self.require_asset(asset_id_value)
        note = self._load_note(asset_id_value)
        if note:
            return {
                "asset_id": asset_id_value,
                "content": str(note.get("content") or ""),
                "created_at": int(note.get("created_at") or 0),
                "updated_at": int(note.get("updated_at") or 0),
            }
        return {"asset_id": asset_id_value, "content": "", "created_at": 0, "updated_at": 0}

    def save_note(self, asset_id_value: str, content: str) -> dict[str, Any]:
        self.require_asset(asset_id_value)
        text = (content or "").strip()
        path = self._note_path(asset_id_value)
        if not text:
            try:
                path.unlink()
            except FileNotFoundError:
                pass
            return {"asset_id": asset_id_value, "deleted": True, "updated_at": 0}
        now = int(time.time() * 1000)
        prev = _load_json(path)
        created_at = int(prev.get("created_at") or 0) if isinstance(prev, dict) else 0
        data = {
            "id": asset_id_value,
            "asset_id": asset_id_value,
            "content": text,
            "created_at": created_at or now,
            "updated_at": now,
        }
        _atomic_write_json(path, data)
        return {"asset_id": asset_id_value, "deleted": False, "updated_at": now}

    def list_notes(self) -> dict[str, Any]:
        with self._lock:
            assets = dict(self.assets)
        entries = self._note_entries()
        items: list[dict[str, Any]] = []
        for note_id, note in entries.items():
            asset = assets.get(note_id)
            if asset is None:
                continue
            items.append(
                {
                    "id": asset["id"],
                    "name": asset["name"],
                    "path": asset["path"],
                    "type": asset["type"],
                    "size": asset["size"],
                    "mtime": asset["mtime"],
                    "status": asset.get("status"),
                    "has_note": True,
                    "updated_at": int(note.get("updated_at") or 0),
                }
            )
        items.sort(key=lambda item: (-int(item.get("updated_at") or 0), item["path"]))
        return {"list": items, "total": len(items)}

    def cleanup_notes(self) -> int:
        """清理孤儿备注（对应资产已不存在）与空备注文件，返回清理数量。"""
        with self._lock:
            asset_ids = set(self.assets)
        removed = 0
        if not self.notes_dir.is_dir():
            return removed
        try:
            names = os.listdir(self.notes_dir)
        except OSError:
            return removed
        for name in names:
            if not name.endswith(".json"):
                continue
            note_id = name[:-5]
            path = self.notes_dir / name
            data = _load_json(path)
            if note_id in asset_ids and isinstance(data, dict) and str(data.get("content") or "").strip():
                continue
            try:
                path.unlink()
                removed += 1
            except OSError:
                pass
        return removed
