"""统一错误类型。

API 错误一律走 ApiError：HTTP 层只负责把 code / message / details 序列化成 JSON 信封，
避免每个 handler 自己拼错误格式。
"""

from __future__ import annotations

from typing import Any


class ApiError(Exception):
    """可预期的接口错误（配置非法、资源不存在、未授权等）。"""

    def __init__(
        self,
        status: int,
        code: str,
        message: str,
        details: Any | None = None,
    ) -> None:
        super().__init__(message)
        self.status = status
        self.code = code
        self.message = message
        self.details = details

    def to_payload(self) -> dict[str, Any]:
        error: dict[str, Any] = {"code": self.code, "message": self.message}
        if self.details is not None:
            error["details"] = self.details
        return {"error": error}


class StartupError(RuntimeError):
    """启动期不可恢复错误（配置损坏、端口占用、目录不可写）。

    与 ApiError 区分：这类错误发生在 HTTP 服务存在之前，只能写日志 + 返回进程退出码。
    """
