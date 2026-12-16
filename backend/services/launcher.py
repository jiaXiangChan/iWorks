"""启动器（Launcher）：应用池 + 启动器组 + 分类标签 + 图标库 + 启动与站点图标抓取。

核心逻辑从原项目 `launcher.py` 移植，存储布局与路径适配 iWorks（`<data_dir>/launcher/`）：

- **两级模型 + 分类板块**（原项目 2026-09-13 定稿）：
  - apps 应用池：最小粒度的一条应用 / 链接 / 文件夹 / 文件（含图标与分类归属）；
  - items 启动器组：只存 `app_ids` 引用，一键启动工作流；
  - cats 分类标签：启动器页板块分组依据（纯分类，不承担启动）；
- **单文件存储** `launchers.json`（schema_version 3），v1 / v2 旧结构首读自动迁移；
- **图标库** `icons.json`：应用里内嵌的 dataURL 图标统一入库，应用只存引用名，
  删除 / 更换图标时回收不再被引用的条目；
- **只读旧数据**：新数据目录为空时，首次启动从旧 `WayneOS_Data/launcher/` 复制一份
  快照（原文件一个字都不改），已有数据时不再覆盖。

时间字段约定：`created_at` / `updated_at` 为 Unix 毫秒整数（与原项目一致）。
"""

from __future__ import annotations

import base64
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import uuid
from pathlib import Path
from typing import Any, Iterable

from services import jsonstore

APP_TYPES = {"app", "url", "folder", "file"}
STORE_FILENAME = "launchers.json"
ICONS_FILENAME = "icons.json"
_LOCK = threading.Lock()  # 单文件读-改-写需串行（并发 CRUD）
ICON_UA = (
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
    "(KHTML, like Gecko) Version/17.0 Safari/605.1.15"
)
MAX_ICON_CHARS = 512_000
MAX_ICON_FILE_BYTES = 200 * 1024


def _id() -> str:
    return uuid.uuid4().hex[:16]


def _store_path(launcher_dir: str | os.PathLike[str]) -> Path:
    return Path(launcher_dir) / STORE_FILENAME


def _norm_app(data: Any, aid: str) -> dict[str, Any]:
    data = dict(data) if isinstance(data, dict) else {}
    data.setdefault("id", aid)
    if not data.get("type"):
        data["type"] = "url"
    data.setdefault("value", "")
    data.setdefault("label", "")
    data.setdefault("icon", "")
    data.setdefault("cat", "")  # 归属分类标签 id；空 = 未分类
    data.setdefault("created_at", 0)
    return data


# ---------------------------------------------------------------- 图标库（icons.json）


def _icons_path(launcher_dir: str | os.PathLike[str]) -> Path:
    return Path(launcher_dir) / ICONS_FILENAME


def _load_icons(launcher_dir: str | os.PathLike[str]) -> dict[str, str]:
    payload = jsonstore.load_json(_icons_path(launcher_dir), None) or {}
    icons = payload.get("icons") if isinstance(payload, dict) and isinstance(payload.get("icons"), dict) else {}
    return {str(k): str(v) for k, v in icons.items() if v}


def _save_icons(launcher_dir: str | os.PathLike[str], icons: dict[str, str]) -> None:
    jsonstore.save_json(
        _icons_path(launcher_dir),
        {"schema_version": 1, "updated_at": int(time.time() * 1000), "icons": icons},
    )


def _icon_name_for(app: dict[str, Any]) -> str:
    """入库命名：url 类型按域名（x.com → "x.com"，多应用可共享），其余按内容哈希。"""
    if app.get("type") == "url":
        raw = str(app.get("value", "")).strip()
        host = urllib.parse.urlparse(raw if re.match(r"^https?://", raw) else "https://" + raw).netloc.lower()
        if host:
            return host
    icon = str(app.get("icon", "")).encode("utf-8")
    return "up-" + hashlib.md5(icon).hexdigest()[:10]


def _store_icon(launcher_dir: str | os.PathLike[str], icons: dict[str, str], app: dict[str, Any]) -> str:
    """dataURL 图标入库并返回引用名；非 dataURL（内置名 / 已有引用名）原样返回。"""
    icon = str(app.get("icon", "") or "")
    if not icon.startswith("data:"):
        return icon
    name = _icon_name_for(app)
    icons[name] = icon
    return name


def save_fetched_icon(launcher_dir: str | os.PathLike[str], dataurl: str, url: str) -> str:
    """抓取到的图标按域名入库，返回引用名（同域名多应用共享一份）。"""
    name = _icon_name_for({"type": "url", "value": url, "icon": dataurl})
    with _LOCK:
        icons = _load_icons(launcher_dir)
        icons[name] = dataurl
        _save_icons(launcher_dir, icons)
    return name


def _norm_item(data: Any, lid: str) -> dict[str, Any]:
    data = dict(data) if isinstance(data, dict) else {}
    data.setdefault("id", lid)
    data.setdefault("name", "")
    data.setdefault("app_ids", [])
    data.setdefault("linked_project", "")
    data.setdefault("created_at", 0)
    data.setdefault("updated_at", 0)
    return data


def _load_all(launcher_dir: str | os.PathLike[str]) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, Any]]]:
    """读 (apps, items, cats)；v1 / v2 旧结构首读自动迁移为 v3。

    文件存在但解析失败 / 结构非法时按空数据处理且不回写（不把损坏升级为清零），
    首次 CRUD 保存时才会以新数据覆盖。
    """
    jsonstore.ensure_dir(launcher_dir)
    path = _store_path(launcher_dir)
    raw = jsonstore.load_json(path, None)
    existed = path.exists()  # 区分「文件不存在」与「存在但损坏」（损坏时不回写清零）
    parsed = isinstance(raw, dict)
    payload = raw if parsed else {}
    items = payload.get("items") if isinstance(payload.get("items"), dict) else {}
    apps = payload.get("apps") if isinstance(payload.get("apps"), dict) else {}
    cats = payload.get("cats") if isinstance(payload.get("cats"), list) else []
    migrated = False
    if items and not apps:
        # v1 → v2：各 item 的内嵌 apps 按 (type, value) 去重提升进应用池，item 改存 app_ids
        pool: dict[tuple[Any, Any], dict[str, Any]] = {}
        for lid, item in list(items.items()):
            embedded = item.get("apps") if isinstance(item, dict) else None
            if not isinstance(embedded, list):
                continue
            ids: list[str] = []
            for app in embedded:
                if not isinstance(app, dict) or not str(app.get("value", "")).strip():
                    continue
                key = (app.get("type", ""), app.get("value", ""))
                if key not in pool:
                    entry = _norm_app(app, _id())
                    entry["created_at"] = int(time.time() * 1000)
                    pool[key] = entry
                if pool[key]["id"] not in ids:
                    ids.append(pool[key]["id"])
            item["app_ids"] = ids
            item.pop("apps", None)
            migrated = True
        apps = {a["id"]: a for a in pool.values()}
    if not payload.get("cats"):
        cats = []  # v2 → v3 / 首建：分类标签空表
        # 仅「旧版（schema_version != 3）且解析成功」才算迁移；v3 的 cats:[] 是合法状态，
        # 损坏文件按空读——都不回写，避免每次读取整库重写
        if parsed and payload.get("schema_version") != 3:
            migrated = True
    # 图标库迁移：应用里内嵌的 dataURL 图标统一挪进 icons.json，应用改存引用名
    icons = _load_icons(launcher_dir)
    inline = [a for a in apps.values() if str(a.get("icon", "")).startswith("data:")]
    if inline:
        for a in inline:
            name = _icon_name_for(a)
            icons[name] = a["icon"]
            a["icon"] = name
        _save_icons(launcher_dir, icons)
        migrated = True
    if migrated or not existed:  # 首建或结构升级才回写；文件损坏时原样保留在盘上
        _save_all(launcher_dir, apps, items, cats)
    return apps, items, cats


def _save_all(
    launcher_dir: str | os.PathLike[str],
    apps: dict[str, Any],
    items: dict[str, Any],
    cats: list[dict[str, Any]],
) -> None:
    jsonstore.save_json(
        _store_path(launcher_dir),
        {
            "schema_version": 3,
            "updated_at": int(time.time() * 1000),
            "apps": apps,
            "items": items,
            "cats": cats,
        },
    )


def _resolve(apps: dict[str, Any], app_ids: Iterable[str], icons: dict[str, str]) -> list[dict[str, Any]]:
    """按 app_ids 顺序解出应用副本；库中已删除的引用静默跳过。

    图标引用名（icons.json 里的键）在此解析为 dataURL 供前端直接渲染，
    原引用名放进 icon_ref，编辑弹窗回传引用名避免整表往返膨胀。
    """
    out: list[dict[str, Any]] = []
    for aid in app_ids or []:
        if aid in apps:
            a = dict(apps[aid])
            ref = str(a.get("icon", "") or "")
            if ref and not ref.startswith("data:") and ref in icons:
                a["icon"] = icons[ref]
                a["icon_ref"] = ref
            out.append(a)
    return out


# ---------------------------------------------------------------- 应用池 CRUD


def _validate_app(app: dict[str, Any], cats: list[dict[str, Any]]) -> str | None:
    atype = str(app.get("type", "")).strip()
    value = str(app.get("value", "")).strip()
    if atype not in APP_TYPES:
        return "应用类型不支持"
    if not value:
        return "请填写应用名、链接或路径"
    if len(str(app.get("icon", ""))) > MAX_ICON_CHARS:
        return "图标过大（≤512KB）"
    cat = str(app.get("cat", "") or "")
    if cat and cat not in {c.get("id") for c in cats}:
        return "所选分类不存在，请重新选择"
    return None


def _norm_cat(data: Any, cid: str) -> dict[str, Any]:
    data = dict(data) if isinstance(data, dict) else {}
    data.setdefault("id", cid)
    data.setdefault("name", "")
    return data


def list_cats(launcher_dir: str | os.PathLike[str]) -> list[dict[str, Any]]:
    with _LOCK:
        _, _, cats = _load_all(launcher_dir)
    return [dict(c) for c in cats]


def list_apps(launcher_dir: str | os.PathLike[str]) -> list[dict[str, Any]]:
    """应用池全量（图标引用解析为 dataURL 供前端渲染，原引用名在 icon_ref）。"""
    with _LOCK:
        apps, _, _ = _load_all(launcher_dir)
        icons = _load_icons(launcher_dir)
    out: list[dict[str, Any]] = []
    for k, v in apps.items():
        a = _norm_app(v, k)
        ref = str(a.get("icon", "") or "")
        if ref and not ref.startswith("data:") and ref in icons:
            a["icon"] = icons[ref]
            a["icon_ref"] = ref
        out.append(a)
    out.sort(key=lambda x: x.get("created_at") or 0)
    return out


def create_app(launcher_dir: str | os.PathLike[str], data: dict[str, Any]) -> tuple[dict[str, Any] | None, str | None]:
    with _LOCK:
        apps, items, cats = _load_all(launcher_dir)
        icons = _load_icons(launcher_dir)
        app = _norm_app(data, _id())
        app["created_at"] = int(time.time() * 1000)
        err = _validate_app(app, cats)
        if err:
            return None, err
        app["label"] = str(app.get("label", "")).strip()[:60]
        app["cat"] = str(app.get("cat", "") or "")
        app["icon"] = _store_icon(launcher_dir, icons, app)  # dataURL 图标入库，改存引用名
        apps[app["id"]] = app
        _save_icons(launcher_dir, icons)
        _save_all(launcher_dir, apps, items, cats)
        return dict(app), None


def update_app(
    launcher_dir: str | os.PathLike[str], app_id: str, data: dict[str, Any]
) -> tuple[dict[str, Any] | None, str | None]:
    with _LOCK:
        apps, items, cats = _load_all(launcher_dir)
        icons = _load_icons(launcher_dir)
        if app_id not in apps:
            return None, "应用不存在"
        merged = dict(apps[app_id])
        for k in ("type", "value", "label", "icon", "cat"):
            if k in data:
                merged[k] = data[k]
        merged["label"] = str(merged.get("label", "")).strip()[:60]
        err = _validate_app(merged, cats)
        if err:
            return None, err
        merged["id"] = app_id
        old_ref = str(apps[app_id].get("icon", "") or "")
        merged["icon"] = _store_icon(launcher_dir, icons, merged)  # 新 dataURL 入库（内容哈希命名，天然去重）
        # 图标引用变化时回收旧引用（与 delete_app 的 GC 同语义；仍被其他应用使用则保留）
        if (
            old_ref
            and old_ref != merged["icon"]
            and old_ref in icons
            and not any(a.get("icon") == old_ref for aid, a in apps.items() if aid != app_id)
        ):
            icons.pop(old_ref)
        apps[app_id] = merged
        _save_icons(launcher_dir, icons)
        _save_all(launcher_dir, apps, items, cats)
        return dict(merged), None


def delete_app(launcher_dir: str | os.PathLike[str], app_id: str) -> bool:
    """删除应用池条目，并从所有启动器组的引用中剔除；图标库孤儿条目一并回收。"""
    with _LOCK:
        apps, items, cats = _load_all(launcher_dir)
        icons = _load_icons(launcher_dir)
        if app_id not in apps:
            return False
        gone_ref = str(apps[app_id].get("icon", "") or "")
        apps.pop(app_id)
        for item in items.values():
            item["app_ids"] = [a for a in item.get("app_ids", []) if a != app_id]
        # 图标库 GC：该引用名不再被任何应用使用时删除（内置名 / inline dataURL 不在库内，自然跳过）
        if gone_ref and gone_ref in icons and not any(a.get("icon") == gone_ref for a in apps.values()):
            icons.pop(gone_ref)
        _save_icons(launcher_dir, icons)
        _save_all(launcher_dir, apps, items, cats)
        return True


# ---------------------------------------------------------------- 启动器组 CRUD


def _validate_item(apps: dict[str, Any], app_ids: Any) -> str | None:
    if not isinstance(app_ids, list):
        return "应用列表格式不正确"
    if not app_ids:
        return "至少选择一个应用"
    unknown = [a for a in app_ids if a not in apps]
    if unknown:
        return "所选应用已被删除，请重新选择"
    return None


def list_launchers(launcher_dir: str | os.PathLike[str]) -> list[dict[str, Any]]:
    """返回所有启动器组（apps 字段为解出的应用副本，图标引用已解析），按 created_at 排序。"""
    with _LOCK:
        apps, items, _ = _load_all(launcher_dir)
        icons = _load_icons(launcher_dir)
    out: list[dict[str, Any]] = []
    for k, v in items.items():
        data = _norm_item(v, k)
        data["apps"] = _resolve(apps, data["app_ids"], icons)
        out.append(data)
    out.sort(key=lambda x: x.get("created_at") or 0)
    return out


def get(launcher_dir: str | os.PathLike[str], launcher_id: str) -> dict[str, Any] | None:
    with _LOCK:
        apps, items, _ = _load_all(launcher_dir)
        icons = _load_icons(launcher_dir)
    data = items.get(launcher_id)
    if not data:
        return None
    data = _norm_item(data, launcher_id)
    data["apps"] = _resolve(apps, data["app_ids"], icons)
    return data


def create(
    launcher_dir: str | os.PathLike[str], name: str, app_ids: list[str], linked_project: str = ""
) -> tuple[str | None, str | None]:
    name = (name or "").strip()
    if not name:
        return None, "名称不能为空"
    with _LOCK:
        apps, items, cats = _load_all(launcher_dir)
        err = _validate_item(apps, app_ids)
        if err:
            return None, err
        now = int(time.time() * 1000)
        data = {
            "id": _id(),
            "name": name[:50],
            "app_ids": list(dict.fromkeys(app_ids)),  # 去重保序
            "linked_project": (linked_project or "").strip()[:200],
            "created_at": now,
            "updated_at": now,
        }
        items[data["id"]] = data
        _save_all(launcher_dir, apps, items, cats)
        return data["id"], None


def update(
    launcher_dir: str | os.PathLike[str], launcher_id: str, name: str, app_ids: list[str], linked_project: str = ""
) -> tuple[bool, str | None]:
    name = (name or "").strip()
    if not name:
        return False, "名称不能为空"
    with _LOCK:
        apps, items, cats = _load_all(launcher_dir)
        prev = items.get(launcher_id)
        if prev is None:
            return False, "启动器不存在"
        err = _validate_item(apps, app_ids)
        if err:
            return False, err
        prev["name"] = name[:50]
        prev["app_ids"] = list(dict.fromkeys(app_ids))
        prev["linked_project"] = (linked_project or "").strip()[:200]
        prev["updated_at"] = int(time.time() * 1000)
        _save_all(launcher_dir, apps, items, cats)
        return True, None


def delete(launcher_dir: str | os.PathLike[str], launcher_id: str) -> bool:
    """删除启动器组；应用池条目保留（可被其他组继续引用）。"""
    with _LOCK:
        apps, items, cats = _load_all(launcher_dir)
        if launcher_id not in items:
            return False
        items.pop(launcher_id)
        _save_all(launcher_dir, apps, items, cats)
        return True


def bulk_save(
    launcher_dir: str | os.PathLike[str], cats_in: Any, items_in: Any
) -> str | None:
    """整表保存：cats 分类标签 + items 启动器组整体替换（幂等）。

    应用池不经此接口（启动器页管理），此处只读现有 apps：
    - 每个 cat 可携带 app_ids（勾选清单），完整定义归属关系；
      未出现在任何清单里的应用 cat 置空（回落「未分类」）
    - 同一应用勾进多个分类 → 报错（应用只能属一个分类）
    """
    if not isinstance(cats_in, list) or not isinstance(items_in, list):
        return "分类与启动器列表格式不正确"
    with _LOCK:
        apps, _, _ = _load_all(launcher_dir)
        cats: list[dict[str, Any]] = []
        cat_ids: set[str] = set()
        for c in cats_in:
            if not isinstance(c, dict):
                return "分类标签格式不正确"
            cat = _norm_cat(c, str(c.get("id") or _id()))
            if not re.fullmatch(r"[0-9a-f]{16}", cat["id"]):
                return "分类标签编号无效"
            if cat["id"] in cat_ids:
                return "分类标签重复"
            cat["name"] = str(cat.get("name", "")).strip()[:40]
            if not cat["name"]:
                return "分类标签名称不能为空"
            cat_ids.add(cat["id"])
            cats.append(cat)
        # 归属关系：cat.app_ids 勾选清单完整定义；重复归属报错
        assigned: dict[str, tuple[str, str]] = {}
        for cat in cats:
            for aid in list(dict.fromkeys(cat.get("app_ids") or [])):
                if aid not in apps:
                    return f"分类「{cat['name']}」中包含已不存在的应用，请刷新后重试"
                if aid in assigned:
                    label = apps[aid].get("label") or apps[aid].get("value")
                    return f"应用「{label}」同时出现在「{assigned[aid][1]}」和「{cat['name']}」两个分类里，只能属于一个分类"
                assigned[aid] = (cat["id"], cat["name"])
        for app in apps.values():
            app["cat"] = assigned[app["id"]][0] if app["id"] in assigned else ""
        items: dict[str, Any] = {}
        for it in items_in:
            if not isinstance(it, dict):
                return "启动器格式不正确"
            item = _norm_item(it, str(it.get("id") or _id()))
            if not re.fullmatch(r"[0-9a-f]{16}", item["id"]):
                return "启动器编号无效"
            if item["id"] in items:
                return "启动器重复"
            item["name"] = str(item.get("name", "")).strip()[:50]
            item["app_ids"] = list(dict.fromkeys(item.get("app_ids") or []))
            if not item["name"]:
                return "启动器名称不能为空"
            err = _validate_item(apps, item["app_ids"])
            if err:
                return f"启动器「{item['name']}」：{err}"
            item["linked_project"] = str(item.get("linked_project", "")).strip()[:200]
            items[item["id"]] = item
        # cats 落盘只存 {id, name}；归属已写进 apps.cat
        _save_all(launcher_dir, apps, items, [{"id": c["id"], "name": c["name"]} for c in cats])
    return None


# ---------------------------------------------------------------- 启动


def _launch_item(item: dict[str, Any]) -> tuple[bool, str]:
    """启动单个应用。返回 (ok, msg)。"""
    atype = item.get("type", "")
    value = str(item.get("value") or "").strip()
    label = item.get("label") or value
    if not value:
        return False, "应用内容为空"
    if sys.platform != "darwin":
        return False, "当前系统暂不支持直接启动应用或链接"
    if atype == "app":
        try:
            subprocess.Popen(
                ["open", "-a", value],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            return True, f"已启动应用「{label}」"
        except (subprocess.SubprocessError, OSError):
            return False, f"启动应用「{label}」失败"
    if atype == "url":
        try:
            subprocess.Popen(
                ["open", value],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            return True, f"已打开链接「{label}」"
        except (subprocess.SubprocessError, OSError):
            return False, f"打开链接「{label}」失败"
    if atype == "folder":
        if not os.path.isdir(value):
            return False, "文件夹不存在，请检查路径"
        try:
            subprocess.Popen(
                ["open", value],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            return True, f"已打开文件夹「{label}」"
        except (subprocess.SubprocessError, OSError):
            return False, f"打开文件夹「{label}」失败"
    if atype == "file":
        if not os.path.isfile(value):
            return False, "文件不存在，请检查路径"
        try:
            subprocess.Popen(
                ["open", value],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            return True, f"已打开文件「{label}」"
        except (subprocess.SubprocessError, OSError):
            return False, f"打开文件「{label}」失败"
    return False, "未知的应用类型"


def _launch_apps(apps: list[dict[str, Any]]) -> tuple[list[dict[str, Any]], bool]:
    """逐个启动应用列表，返回 (results, all_ok)。结果为 [{ok, label, message}]。"""
    results: list[dict[str, Any]] = []
    for app in apps:
        ok, msg = _launch_item(app)
        results.append({"ok": ok, "label": app.get("label", ""), "message": msg})
    all_ok = all(r["ok"] for r in results)
    return results, all_ok


def launch(launcher_dir: str | os.PathLike[str], launcher_id: str) -> tuple[bool, list[dict[str, Any]], str | None]:
    """按引用顺序启动一个启动器组的全部应用。返回 (ok, results, error)。"""
    data = get(launcher_dir, launcher_id)
    if data is None:
        return False, [], "启动器不存在"
    results, all_ok = _launch_apps(data.get("apps") or [])
    return all_ok, results, None


def launch_single(
    launcher_dir: str | os.PathLike[str], launcher_id: str, index: Any
) -> tuple[bool, str, str | None]:
    """启动启动器组中的单个应用（按 app_ids 下标）。返回 (ok, msg, error)。"""
    data = get(launcher_dir, launcher_id)
    if data is None:
        return False, "", "启动器不存在"
    apps = data.get("apps") or []
    try:
        idx = int(index)
    except (TypeError, ValueError):
        return False, "", "应用序号无效"
    if idx < 0 or idx >= len(apps):
        return False, "", "应用不存在"
    results, _ = _launch_apps([apps[idx]])
    r = results[0]
    return r["ok"], r["message"], None


def launch_app(launcher_dir: str | os.PathLike[str], app_id: str) -> tuple[bool, str, str | None]:
    """按应用 id 直接启动（分类板块磁贴用，不经过启动器组）。返回 (ok, msg, error)。"""
    with _LOCK:
        apps, _, _ = _load_all(launcher_dir)
        app = dict(apps[app_id]) if app_id in apps else None
    if app is None:
        return False, "", "应用不存在"
    ok, msg = _launch_item(app)
    return ok, msg, None


# ---------------------------------------------------------------- 站点图标抓取


def _shrink_to_png(data: bytes, max_px: int = 128) -> bytes | None:
    """位图超限 / ico → sips 转 PNG 并缩边；失败返回 None。"""
    try:
        with tempfile.NamedTemporaryFile(suffix=".bin", delete=False) as f:
            f.write(data)
            src = f.name
        dst = src + ".png"
        try:
            r = subprocess.run(
                ["sips", "-s", "format", "png", "-Z", str(max_px), src, "--out", dst],
                capture_output=True,
                timeout=10,
            )
            if r.returncode != 0 or not os.path.exists(dst):
                return None
            with open(dst, "rb") as f:
                if f.read(8) != b"\x89PNG\r\n\x1a\n":
                    return None
                return f.read()
        finally:
            for p in (src, dst):
                try:
                    os.remove(p)
                except OSError:
                    pass
    except Exception:
        return None


def _icon_to_dataurl(data: bytes) -> str | None:
    """按魔数识别 svg / png / jpg / webp / avif / ico → dataURL；非 PNG 位图或超 200KB 经 sips 归一为 PNG。"""
    head = data[:512]
    if head.lstrip().startswith(b"<?xml") or b"<svg" in head:
        if len(data) > MAX_ICON_FILE_BYTES:
            return None
        return "data:image/svg+xml;base64," + base64.b64encode(data).decode()
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        mime, raw = "image/png", data
    elif data[:3] == b"\xff\xd8\xff":
        mime, raw = "image/jpeg", data
    elif data[:4] == b"\x00\x00\x01\x00":
        mime, raw = "image/x-icon", data  # 真 ICO：sips 归一为 PNG
    elif data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        mime, raw = "image/webp", data
    elif data[4:8] == b"ftyp" and data[8:12] in (b"avif", b"avis"):
        mime, raw = "image/avif", data
    else:
        return None
    if mime != "image/png" or len(raw) > MAX_ICON_FILE_BYTES:
        shrunk = _shrink_to_png(raw)
        if shrunk is None:
            return None
        raw = shrunk
        mime = "image/png"
    return f"data:{mime};base64," + base64.b64encode(raw).decode()


# LobeHub 图标市场兜底：被墙 / 无 favicon 的站点，从其 npm 静态包按品牌 slug 取图。
# 品牌名与域名不一定同名（chatgpt.com → openai），常见 AI 品牌维护一张别名表。
LOBE_ALIASES = {
    "chatgpt.com": ["openai"],
    "openai.com": ["openai"],
    "claude.ai": ["claude"],
    "anthropic.com": ["claude"],
    "gemini.google.com": ["gemini"],
    "moonshot.cn": ["moonshot"],
    "kimi.moonshot.cn": ["moonshot"],
}
_LOBE_TLD = {"com", "cn", "org", "net", "io", "ai", "co", "dev", "app", "gov", "edu", "www"}


def _lobehub_urls(url: str) -> list[str]:
    """按域名生成 LobeHub 候选 URL（别名 → 二级域；彩色版优先于单色版）。"""
    host = urllib.parse.urlparse(url).netloc.lower()
    if host.startswith("www."):
        host = host[4:]
    labels = host.split(".")
    sld = labels[-2] if len(labels) >= 2 else host
    # 处理 com.cn / com.hk 这类二级 TLD
    if (
        len(labels) >= 3
        and labels[-1] in {"cn", "uk", "jp", "hk", "tw"}
        and labels[-2] in {"com", "org", "net", "co", "gov", "edu"}
    ):
        sld = labels[-3]
    slugs: list[str] = []
    for cand in LOBE_ALIASES.get(host, []) + [sld]:
        if cand and cand not in _LOBE_TLD and cand not in slugs:
            slugs.append(cand)
    urls: list[str] = []
    for slug in slugs:
        urls.append(f"https://cdn.jsdelivr.net/npm/@lobehub/icons-static-png/light/{slug}-color.png")
        urls.append(f"https://cdn.jsdelivr.net/npm/@lobehub/icons-static-png/light/{slug}.png")
    return urls


def fetch_site_icon(url: str, timeout: int = 8) -> tuple[str | None, str | None]:
    """抓取站点图标。返回 (dataURL, error)。

    链路：站点 HTML 的 <link rel=apple-touch-icon|shortcut icon|icon>（apple 优先）
    → /favicon.ico 兜底 → 图标市场兜底（站点被墙 / 无 favicon 时）。
    """
    u = (url or "").strip()
    if u and not re.match(r"^https?://", u) and "." in u:
        u = "https://" + u
    if not re.match(r"^https?://", u):
        return None, "链接需以 http:// 或 https:// 开头"

    def _get(u2: str, cap: int = 512 * 1024) -> tuple[bytes, str]:
        req = urllib.request.Request(u2, headers={"User-Agent": ICON_UA})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.read(cap + 1), r.geturl()

    urls: list[str] = []
    seen: set[str] = set()
    final_url = u
    site_err: str | None
    try:
        body, final_url = _get(u, 400 * 1024)
        text = body[: 400 * 1024].decode("utf-8", "ignore")
        cands: list[tuple[int, str]] = []
        for tag in re.findall(r"<link[^>]+>", text, re.I):
            rel = re.search(r'rel="([^"]*)"', tag, re.I)
            href = re.search(r'href="([^"]*)"', tag, re.I)
            if not rel or not href or "icon" not in rel.group(1).lower():
                continue
            rel_l = rel.group(1).lower()
            cands.append((0 if "apple-touch" in rel_l else 1, href.group(1)))
        cands.sort(key=lambda x: x[0])
        for _, h in cands:
            full = urllib.parse.urljoin(final_url, h)
            if full not in seen:
                seen.add(full)
                urls.append(full)
        fallback = urllib.parse.urljoin(final_url, "/favicon.ico")
        if fallback not in seen:
            urls.append(fallback)
    except Exception as exc:  # 站点不可达（被墙 / 代理未分流该域名）
        site_err = f"访问站点失败：{exc}"
    else:
        site_err = None
    for cu in urls:
        try:
            data, _ = _get(cu)
        except Exception:
            continue
        icon = _icon_to_dataurl(data)
        if icon:
            return icon, None
    # 图标市场兜底：站点不可达 / 无 favicon 都会走到这里
    for cu in _lobehub_urls(u):
        try:
            data, _ = _get(cu)
        except Exception:
            continue
        icon = _icon_to_dataurl(data)
        if icon:
            return icon, None
    if site_err:
        return None, site_err
    return None, "未找到可用图标，可手动上传"


# ---------------------------------------------------------------- 旧数据导入


def import_legacy(launcher_dir: str | os.PathLike[str], legacy_roots: Iterable[Path]) -> str | None:
    """首次启动从旧项目只读复制启动器数据快照。

    仅当新数据目录还没有 `launchers.json` 时执行；源目录一个字节都不改。
    返回导入来源文件路径（未导入返回 None）。
    """
    target_dir = Path(launcher_dir)
    if (target_dir / STORE_FILENAME).exists():
        return None
    for root in legacy_roots:
        source = Path(root) / "launcher" / STORE_FILENAME
        if not source.is_file():
            continue
        try:
            jsonstore.ensure_dir(target_dir)
            shutil.copyfile(source, target_dir / STORE_FILENAME)
            icons_source = source.parent / ICONS_FILENAME
            if icons_source.is_file():
                shutil.copyfile(icons_source, target_dir / ICONS_FILENAME)
        except OSError:
            continue
        return str(source)
    return None


class LauncherService:
    """启动器服务门面：持有数据目录，方法转发到模块级函数。"""

    def __init__(self, paths: Any) -> None:
        self.dir = Path(paths.data_dir) / "launcher"

    def import_legacy(self, legacy_roots: Iterable[Path]) -> str | None:
        return import_legacy(self.dir, legacy_roots)

    def list_all(self) -> dict[str, Any]:
        return {
            "list": list_launchers(self.dir),
            "apps": list_apps(self.dir),
            "cats": list_cats(self.dir),
        }

    def list_cats(self) -> list[dict[str, Any]]:
        return list_cats(self.dir)

    def list_apps(self) -> list[dict[str, Any]]:
        return list_apps(self.dir)

    def create_app(self, data: dict[str, Any]) -> tuple[dict[str, Any] | None, str | None]:
        return create_app(self.dir, data)

    def update_app(self, app_id: str, data: dict[str, Any]) -> tuple[dict[str, Any] | None, str | None]:
        return update_app(self.dir, app_id, data)

    def delete_app(self, app_id: str) -> bool:
        return delete_app(self.dir, app_id)

    def launch_app(self, app_id: str) -> tuple[bool, str, str | None]:
        return launch_app(self.dir, app_id)

    def fetch_icon(self, url: str) -> tuple[dict[str, str] | None, str | None]:
        icon, err = fetch_site_icon(url)
        if err:
            return None, err
        assert icon is not None
        name = save_fetched_icon(self.dir, icon, url)
        return {"icon": icon, "name": name}, None

    def list_launchers(self) -> list[dict[str, Any]]:
        return list_launchers(self.dir)

    def get(self, launcher_id: str) -> dict[str, Any] | None:
        return get(self.dir, launcher_id)

    def create(self, name: str, app_ids: list[str], linked_project: str = "") -> tuple[str | None, str | None]:
        return create(self.dir, name, app_ids, linked_project)

    def update(
        self, launcher_id: str, name: str, app_ids: list[str], linked_project: str = ""
    ) -> tuple[bool, str | None]:
        return update(self.dir, launcher_id, name, app_ids, linked_project)

    def delete(self, launcher_id: str) -> bool:
        return delete(self.dir, launcher_id)

    def bulk_save(self, cats: Any, items: Any) -> str | None:
        return bulk_save(self.dir, cats, items)

    def launch(self, launcher_id: str) -> tuple[bool, list[dict[str, Any]], str | None]:
        return launch(self.dir, launcher_id)

    def launch_single(self, launcher_id: str, index: Any) -> tuple[bool, str, str | None]:
        return launch_single(self.dir, launcher_id, index)
