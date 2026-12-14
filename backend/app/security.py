"""本机安全边界（TAS 5.3 / PRD 7.3）。

四道闸，缺一不可：
1. 只监听回环地址 —— 绑定阶段由 main.py 保证，这里再校验 Host；
2. Host 校验 —— 防 DNS rebinding（恶意域名解析到 127.0.0.1 后拿浏览器当跳板）；
3. Origin 校验 —— 防任意网页跨站调用本地 API；
4. Token —— `/api/*` 除健康检查外必须携带。桌面端用 Keychain/文件里的 Token，
   浏览器拿同源 HttpOnly 会话 Cookie（由首页响应下发，前端代码里没有、也读不到 Token）。
"""

from __future__ import annotations

import hmac
import os
import secrets
from http.cookies import SimpleCookie
from pathlib import Path
from urllib.parse import urlparse

COOKIE_NAME = "iworks_session"
LOOPBACK_HOSTS = frozenset({"127.0.0.1", "localhost", "::1"})
_MIN_TOKEN_LENGTH = 24


def read_token(path: Path) -> str | None:
    try:
        token = path.read_text(encoding="utf-8").strip()
    except (FileNotFoundError, PermissionError, OSError):
        return None
    return token if len(token) >= _MIN_TOKEN_LENGTH else None


def ensure_token(path: Path) -> str:
    """缺失时生成并 0600 落盘；已存在则复用（重启不失效，原生层无需重新配对）。"""
    existing = read_token(path)
    if existing:
        return existing

    token = secrets.token_urlsafe(32)
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    descriptor = os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
        handle.write(token + "\n")
    os.replace(temporary, path)
    try:
        os.chmod(path, 0o600)
    except OSError:
        pass
    return token


def parse_host_header(value: str | None) -> tuple[str, int | None]:
    if not value:
        return "", None
    raw = value.strip().lower()
    if raw.startswith("["):  # IPv6 字面量：[::1]:8787
        end = raw.find("]")
        if end == -1:
            return "", None
        host = raw[1:end]
        remainder = raw[end + 1 :]
        port = int(remainder[1:]) if remainder.startswith(":") and remainder[1:].isdigit() else None
        return host, port

    host, separator, port_text = raw.partition(":")
    if not separator:
        return host, None
    return host, int(port_text) if port_text.isdigit() else None


def host_allowed(header: str | None, port: int) -> bool:
    host, header_port = parse_host_header(header)
    if host not in LOOPBACK_HOSTS:
        return False
    return header_port is None or header_port == port


def origin_allowed(origin: str | None, port: int) -> bool:
    if not origin or origin == "null":
        return origin is None  # 缺失 Origin（同源 GET / 原生请求）放行；"null" 一律拒绝
    parsed = urlparse(origin)
    if parsed.scheme != "http":
        return False
    if (parsed.hostname or "").lower() not in LOOPBACK_HOSTS:
        return False
    return (parsed.port or 80) == port


def request_authorized(headers, expected: str | None) -> bool:
    """兼容 Bearer Token 与同源会话 Cookie。headers 为 http.client 的 Message。"""
    if not expected:
        return False

    authorization = headers.get("Authorization") or ""
    if authorization.lower().startswith("bearer "):
        if hmac.compare_digest(authorization[7:].strip(), expected):
            return True

    cookie_header = headers.get("Cookie") or ""
    if cookie_header:
        cookie = SimpleCookie()
        try:
            cookie.load(cookie_header)
        except Exception:
            return False
        morsel = cookie.get(COOKIE_NAME)
        if morsel and hmac.compare_digest(morsel.value, expected):
            return True
    return False


def session_cookie(token: str) -> str:
    """同源会话 Cookie：HttpOnly + SameSite=Strict，JS 读不到。"""
    return f"{COOKIE_NAME}={token}; Path=/; HttpOnly; SameSite=Strict"
