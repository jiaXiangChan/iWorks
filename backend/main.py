#!/usr/bin/env python3
"""Wayne OS Desktop 后端统一启动入口（TAS 3.3 / Phase 1）。

用法：
    python3 backend/main.py                          # 默认端口 8787
    python3 backend/main.py --port 8899              # 原生层启动子进程时显式传端口
    python3 backend/main.py --data-dir /tmp/iworks   # 冒烟测试用，正式运行不要传

退出码（原生层据此决定是否重启）：
    0   正常退出
    1   启动失败（配置、数据库、目录不可写）
    2   端口被占用（SERVICE-009）
    75  收到 /api/service/restart，主动退出等待管理层拉起（SERVICE-005）

依赖：只用 Python 标准库，`python3 backend/main.py` 即可运行，无需 pip install。
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parent
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.application import Application  # noqa: E402  - 必须先修好 sys.path
from app.errors import StartupError  # noqa: E402
from app.paths import RuntimePaths  # noqa: E402


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="iworks-backend", description="Wayne OS Desktop 本地后端服务")
    parser.add_argument("--port", type=int, default=None, help="监听端口（覆盖配置，默认取配置 8787）")
    parser.add_argument(
        "--host",
        default=None,
        choices=["127.0.0.1", "localhost", "::1"],
        help="监听地址（仅允许回环，覆盖配置）",
    )
    parser.add_argument("--data-dir", default=None, help="用户数据目录（默认按平台约定，仅供开发/冒烟）")
    parser.add_argument(
        "--log-level",
        default=None,
        choices=["DEBUG", "INFO", "WARNING", "ERROR"],
        help="日志级别（覆盖配置）",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    paths = RuntimePaths(args.data_dir)
    app = Application(paths, port=args.port, host=args.host, log_level=args.log_level)

    try:
        app.prepare()
    except StartupError as exc:
        print(f"✗ 启动失败：{exc}", file=sys.stderr)
        return 1
    except Exception as exc:  # 兜底：把栈打出来，别让原生层只看到「已退出」
        import traceback

        print(f"✗ 未预期错误：{type(exc).__name__}: {exc}", file=sys.stderr)
        traceback.print_exc()
        return 1

    return app.serve()


if __name__ == "__main__":
    raise SystemExit(main())
