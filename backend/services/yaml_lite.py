"""极简 YAML 子集解析器（后端坚持零三方依赖，不引入 PyYAML）。

服务对象只有两类文件：
1. Obsidian 笔记 frontmatter（标题、tags、status、project 等标量 / 列表 / 少量嵌套映射）；
2. 数字资产分类规则 `asset_rules.yaml`（`rules:` 列表，元素为 path/type/name/icon/hidden/seq）。

覆盖的子集：块映射、块列表、行内列表 `[a, b]`、行内映射 `{k: v}`、单双引号字符串、
布尔 / 空 / 整数 / 浮点，其余按字符串保留。有意不支持锚点、多文档、自定义标签等高级语法；
读不懂的行跳过而不是抛异常——一条写坏的 frontmatter 不应让整棵索引失败。
"""

from __future__ import annotations

import re
from typing import Any

_INT_RE = re.compile(r"^[+-]?\d+$")
_FLOAT_RE = re.compile(r"^[+-]?(?:\d+\.\d*|\.\d+|\d+)(?:[eE][+-]?\d+)?$")
_SKIP = object()


def loads(text: str) -> Any:
    """解析 YAML 子集文本；空文本返回 None。"""
    if not text or not text.strip():
        return None
    lines = _tokenize(text)
    if not lines:
        return None
    value, _ = _parse_block(lines, 0, lines[0][0])
    return value


# ---------------------------------------------------------------- 词法：缩进 + 去空行/整行注释


def _tokenize(text: str) -> list[tuple[int, str]]:
    lines: list[tuple[int, str]] = []
    normalized = text.lstrip("\ufeff").replace("\r\n", "\n").replace("\r", "\n")
    for raw in normalized.split("\n"):
        expanded = raw.expandtabs(2) if raw[:1] == "\t" else raw
        stripped = expanded.strip()
        if not stripped or stripped.startswith("#") or stripped in ("---", "..."):
            continue
        indent = len(expanded) - len(expanded.lstrip(" "))
        lines.append((indent, expanded[indent:].rstrip()))
    return lines


# ---------------------------------------------------------------- 语法：块


def _parse_block(lines: list[tuple[int, str]], index: int, indent: int) -> tuple[Any, int]:
    if _is_seq_item(lines[index][1]):
        return _parse_seq(lines, index, indent)
    return _parse_map(lines, index, indent)


def _parse_map(lines: list[tuple[int, str]], index: int, indent: int) -> tuple[dict[str, Any], int]:
    result: dict[str, Any] = {}
    while index < len(lines):
        line_indent, text = lines[index]
        if line_indent < indent:
            break
        if line_indent > indent:
            # 不属于当前映射层级的缩进行：跳过，避免死循环
            index += 1
            continue
        if _is_seq_item(text):
            break
        pair = _split_pair(text)
        if pair is None:
            index += 1
            continue
        key, rest = pair
        index += 1
        key = _unquote_key(key.strip())
        if not key:
            continue
        value, index = _parse_value(lines, index, indent, rest.strip())
        if value is _SKIP:
            continue
        result[key] = value
    return result, index


def _parse_seq(lines: list[tuple[int, str]], index: int, indent: int) -> tuple[list[Any], int]:
    items: list[Any] = []
    while index < len(lines):
        line_indent, text = lines[index]
        if line_indent != indent or not _is_seq_item(text):
            break
        after_dash = text[1:]
        inner_spaces = len(after_dash) - len(after_dash.lstrip(" "))
        content = after_dash.strip()
        map_indent = indent + 1 + inner_spaces
        index += 1
        if content == "":
            if index < len(lines) and lines[index][0] > indent:
                value, index = _parse_block(lines, index, lines[index][0])
            else:
                value = None
            items.append(value)
            continue
        pair = _split_pair(content)
        if pair is not None and not content.startswith(("[", "{", '"', "'")):
            key, rest = pair
            key = _unquote_key(key.strip())
            rest = rest.strip()
            mapping: dict[str, Any] = {}
            if rest == "":
                # 下一行缩进比本映射项更深才算该键的嵌套值，否则是同级兄弟键（值为空）
                if index < len(lines) and lines[index][0] > map_indent:
                    value, index = _parse_block(lines, index, lines[index][0])
                else:
                    value = None
            else:
                value = _parse_inline(rest)
            if key:
                mapping[key] = value
            if index < len(lines) and lines[index][0] == map_indent and not _is_seq_item(lines[index][1]):
                extra, index = _parse_map(lines, index, map_indent)
                mapping.update(extra)
            items.append(mapping)
        else:
            items.append(_parse_inline(content))
    return items, index


def _parse_value(
    lines: list[tuple[int, str]], index: int, parent_indent: int, rest: str
) -> tuple[Any, int]:
    if rest == "":
        if index < len(lines) and lines[index][0] > parent_indent:
            return _parse_block(lines, index, lines[index][0])
        return None, index
    if rest in ("|", ">", "|-", ">-", "|+", ">+"):
        parts: list[str] = []
        while index < len(lines) and lines[index][0] > parent_indent:
            parts.append(lines[index][1])
            index += 1
        return ("\n" if rest.startswith("|") else " ").join(parts), index
    return _parse_inline(rest), index


# ---------------------------------------------------------------- 标量 / 行内结构


def _is_seq_item(text: str) -> bool:
    return text == "-" or text.startswith("- ")


def _split_pair(text: str) -> tuple[str, str] | None:
    """找第一个位于引号外、后跟空白或行尾的冒号，切成 (key, rest)。"""
    quote: str | None = None
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            if quote == '"' and ch == "\\":
                i += 2
                continue
            if ch == quote:
                if quote == "'" and i + 1 < len(text) and text[i + 1] == "'":
                    i += 2  # 单引号里 '' 是转义的单引号
                    continue
                quote = None
            i += 1
            continue
        if ch in ("'", '"'):
            quote = ch
            i += 1
            continue
        if ch == "#" and (i == 0 or text[i - 1] in " \t"):
            return None
        if ch == ":" and (i + 1 == len(text) or text[i + 1] in " \t"):
            return text[:i], text[i + 1 :]
        i += 1
    return None


def _strip_comment(text: str) -> str:
    quote: str | None = None
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            if ch == "\\" and quote == '"':
                i += 2
                continue
            if ch == quote:
                quote = None
        elif ch in ("'", '"'):
            quote = ch
        elif ch == "#" and (i == 0 or text[i - 1] in " \t"):
            return text[:i].rstrip()
        i += 1
    return text


def _split_flow(text: str, delimiter: str) -> list[str]:
    parts: list[str] = []
    current: list[str] = []
    quote: str | None = None
    depth = 0
    i = 0
    while i < len(text):
        ch = text[i]
        if quote:
            current.append(ch)
            if ch == "\\" and quote == '"' and i + 1 < len(text):
                current.append(text[i + 1])
                i += 2
                continue
            if ch == quote:
                quote = None
        elif ch in ("'", '"'):
            quote = ch
            current.append(ch)
        elif ch in "[{":
            depth += 1
            current.append(ch)
        elif ch in "]}":
            depth -= 1
            current.append(ch)
        elif ch == delimiter and depth == 0:
            parts.append("".join(current))
            current = []
        else:
            current.append(ch)
        i += 1
    parts.append("".join(current))
    return parts


def _parse_inline(text: str) -> Any:
    text = _strip_comment(text).strip()
    if not text:
        return ""
    if text.startswith("[") and text.endswith("]"):
        inner = text[1:-1].strip()
        if not inner:
            return []
        return [_parse_inline(part) for part in _split_flow(inner, ",")]
    if text.startswith("{") and text.endswith("}"):
        inner = text[1:-1].strip()
        result: dict[str, Any] = {}
        if inner:
            for part in _split_flow(inner, ","):
                pair = _split_pair(part.strip())
                if pair is None:
                    continue
                key, rest = pair
                key = _unquote_key(key.strip())
                if key:
                    result[key] = _parse_inline(rest)
        return result
    return _scalar(text)


def _scalar(text: str) -> Any:
    value = _strip_comment(text).strip()
    if not value:
        return ""
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
        quote = value[0]
        inner = value[1:-1]
        if quote == "'":
            return inner.replace("''", "'")
        return _unescape_double(inner)
    lowered = value.lower()
    if lowered in {"null", "~"}:
        return None
    if lowered in {"true", "yes", "on"}:
        return True
    if lowered in {"false", "no", "off"}:
        return False
    if _INT_RE.match(value):
        try:
            return int(value)
        except ValueError:
            return value
    if _FLOAT_RE.match(value):
        try:
            return float(value)
        except ValueError:
            return value
    return value


def _unquote_key(text: str) -> str:
    if len(text) >= 2 and text[0] == text[-1] and text[0] in ("'", '"'):
        return str(_scalar(text))
    return text


def _unescape_double(inner: str) -> str:
    out: list[str] = []
    i = 0
    while i < len(inner):
        ch = inner[i]
        if ch == "\\" and i + 1 < len(inner):
            nxt = inner[i + 1]
            mapping = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "/": "/"}
            if nxt in mapping:
                out.append(mapping[nxt])
                i += 2
                continue
        out.append(ch)
        i += 1
    return "".join(out)
