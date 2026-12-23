"""HTTP 传输层：静态前端 + /api 分发 + 本机安全边界（TAS 5.1 / 5.3）。

一个请求的处理顺序（顺序即防线）：
    Host 校验 → （API）Origin 校验 → （API）Token 校验 → 分发 → 统一错误信封

静态资源只从 `frontend/` 取，解析后必须仍在根目录内，防目录穿越。
首页响应顺带下发 HttpOnly 会话 Cookie，浏览器端因此不需要、也拿不到 Token。
"""

from __future__ import annotations

import json
import logging
import mimetypes
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any
from urllib.parse import parse_qs, unquote, urlparse

from app import security
from app.errors import ApiError

logger = logging.getLogger("iworks.http")

MAX_BODY_BYTES = 2 * 1024 * 1024

_SECURITY_HEADERS = {
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "X-Frame-Options": "DENY",
    "Content-Security-Policy": (
        "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; "
        "script-src 'self'; connect-src 'self'; base-uri 'none'; form-action 'none'"
    ),
}


class ApiRequest:
    __slots__ = ("method", "path", "query", "headers", "body")

    def __init__(self, method: str, path: str, query: dict[str, list[str]], headers, body: bytes) -> None:
        self.method = method
        self.path = path
        self.query = query
        self.headers = headers
        self.body = body

    def json(self) -> dict[str, Any]:
        if not self.body:
            return {}
        try:
            data = json.loads(self.body.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            raise ApiError(400, "invalid_json", f"请求体不是合法 JSON：{exc}") from exc
        if not isinstance(data, dict):
            raise ApiError(400, "invalid_json", "请求体必须是 JSON 对象")
        return data

    def query_one(self, name: str, default: str | None = None) -> str | None:
        values = self.query.get(name)
        return values[0] if values else default


class ApiResponse:
    __slots__ = ("status", "payload", "body", "content_type", "headers")

    def __init__(
        self,
        status: int = 200,
        payload: Any = None,
        body: bytes | None = None,
        content_type: str | None = None,
        headers: dict[str, str] | None = None,
    ) -> None:
        self.status = status
        self.payload = payload
        self.body = body
        self.content_type = content_type
        self.headers = headers or {}

    @classmethod
    def json(cls, payload: Any, status: int = 200, headers: dict[str, str] | None = None) -> "ApiResponse":
        return cls(status=status, payload=payload, headers=headers)

    def encode(self) -> tuple[bytes, str]:
        if self.body is not None:
            return self.body, self.content_type or "application/octet-stream"
        data = json.dumps(self.payload if self.payload is not None else {}, ensure_ascii=False).encode("utf-8")
        return data, "application/json; charset=utf-8"


class IWorksServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address: tuple[str, int], app) -> None:
        self.app = app
        super().__init__(address, RequestHandler)


class RequestHandler(BaseHTTPRequestHandler):
    server_version = "iWorks/1.0"
    sys_version = ""
    protocol_version = "HTTP/1.1"

    # ---- 入口 ----
    def do_GET(self) -> None:  # noqa: N802
        self._handle()

    def do_HEAD(self) -> None:  # noqa: N802
        self._handle()

    def do_POST(self) -> None:  # noqa: N802
        self._handle()

    def do_PUT(self) -> None:  # noqa: N802
        self._handle()

    def do_DELETE(self) -> None:  # noqa: N802
        self._handle()

    def do_OPTIONS(self) -> None:  # noqa: N802
        self._handle()

    def log_message(self, fmt: str, *args: Any) -> None:  # 交给 logging，不直接写 stderr
        logger.debug("request", extra={"method": self.command, "path": self.path})

    # ---- 处理链 ----
    def _handle(self) -> None:
        try:
            request = self._read_request()
            self._guard_host(request)
            if request.path == "/api" or request.path.startswith("/api/"):
                self._guard_origin(request)
                self._guard_token(request)
                response = self.server.app.dispatch(request)
            else:
                response = self._static(request)
        except ApiError as exc:
            response = ApiResponse.json(exc.to_payload(), status=exc.status)
        except (BrokenPipeError, ConnectionResetError):
            return
        except Exception:  # 兜底：任何未预期异常都不能让连接悬着
            logger.exception("request failed", extra={"method": self.command, "path": self.path})
            response = ApiResponse.json(
                {"error": {"code": "internal_error", "message": "服务内部错误，请查看日志"}},
                status=500,
            )

        try:
            self._send(response, head_only=self.command == "HEAD")
        except (BrokenPipeError, ConnectionResetError):
            pass

    def _read_request(self) -> ApiRequest:
        parsed = urlparse(self.path)
        transfer_encoding = (self.headers.get("Transfer-Encoding") or "").lower()
        if "chunked" in transfer_encoding:
            raise ApiError(400, "unsupported_encoding", "不支持分块请求体")

        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            raise ApiError(400, "invalid_length", "Content-Length 非法") from None
        if length < 0 or length > MAX_BODY_BYTES:
            raise ApiError(413, "body_too_large", "请求体过大（上限 2MB）")

        body = self.rfile.read(length) if length else b""
        return ApiRequest(
            method=self.command,
            path=unquote(parsed.path),
            query=parse_qs(parsed.query),
            headers=self.headers,
            body=body,
        )

    def _guard_host(self, request: ApiRequest) -> None:
        if not security.host_allowed(request.headers.get("Host"), self.server.app.request_port):
            raise ApiError(403, "host_not_allowed", "只接受本机访问（127.0.0.1 / localhost）")

    def _guard_origin(self, request: ApiRequest) -> None:
        if not security.origin_allowed(request.headers.get("Origin"), self.server.app.request_port):
            raise ApiError(403, "origin_not_allowed", "请求来源不被信任，已拒绝")

    def _guard_token(self, request: ApiRequest) -> None:
        app = self.server.app
        if not app.config["security"]["require_token"]:
            return
        if request.path.rstrip("/") == "/api/health":
            return  # 健康检查供原生层判断存活，只读且不含敏感数据
        if not security.request_authorized(request.headers, app.token):
            raise ApiError(401, "unauthorized", "缺少或无效的访问令牌")

    def _static(self, request: ApiRequest) -> ApiResponse:
        if self.command not in {"GET", "HEAD"}:
            raise ApiError(405, "method_not_allowed", "静态资源只支持 GET", {"allowed": ["GET", "HEAD"]})

        root = self.server.app.paths.frontend_dir.resolve()
        relative = request.path.lstrip("/") or "index.html"
        if relative.rstrip("/") == "log":
            relative = "page/log.html"
        target = (root / relative).resolve()
        if target != root and root not in target.parents:
            raise ApiError(404, "not_found", "资源不存在")
        if target.is_dir():
            target = target / "index.html"
        if not target.is_file():
            raise ApiError(404, "not_found", "资源不存在")

        body = target.read_bytes()
        content_type = mimetypes.guess_type(target.name)[0] or "application/octet-stream"
        if content_type.startswith("text/") or content_type in {"application/javascript", "application/json"}:
            content_type += "; charset=utf-8"

        headers = dict(_SECURITY_HEADERS)
        is_page = target.suffix.lower() in {".html", ".htm"}
        headers["Cache-Control"] = "no-store" if is_page else "no-cache"
        if is_page and self.server.app.token:
            headers["Set-Cookie"] = security.session_cookie(self.server.app.token)
        return ApiResponse(status=200, body=body, content_type=content_type, headers=headers)

    def _send(self, response: ApiResponse, *, head_only: bool) -> None:
        body, content_type = response.encode()
        self.send_response(response.status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        for key, value in _SECURITY_HEADERS.items():
            if key not in response.headers:
                self.send_header(key, value)
        for key, value in response.headers.items():
            self.send_header(key, value)
        self.end_headers()
        if not head_only and body:
            self.wfile.write(body)
