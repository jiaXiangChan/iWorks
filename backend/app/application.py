"""应用装配与生命周期（TAS 6.1 启动流程 / 6.3 异常恢复）。

启动顺序（每一步失败都有明确出口，不让「配置坏了 → 整个软件打不开」发生）：
    建目录 → 装日志 → 初始化数据库 → 读配置（坏则回落默认并告警）→ 生成/复用 Token
    → 重装日志 → 装配调度器 → 绑定端口（占用则退出码 2 并给出中文原因）
    → 启动调度器 → serve_forever → 收到信号/重启请求 → 停止调度器 → 关 socket
"""

from __future__ import annotations

import errno
import json
import logging
import os
import signal
import sqlite3
import sys
import threading
import time
from datetime import datetime
from pathlib import Path

from api.http_server import IWorksServer
from app import APP_NAME, APP_VERSION
from app import security, settings
from app import setup as setup_module
from app.database import Database
from app.errors import StartupError
from app.logging_setup import setup_logging
from app.paths import RuntimePaths
from scheduler import Scheduler, build_specs
from services.assets import AssetCenter
from services.calendar import CalendarCenter
from services.launcher import LauncherService


class Application:
    #: 重启约定：子进程以 75 退出，原生管理层据此重新拉起（TAS 6.3 / PRD SERVICE-005）
    RESTART_EXIT_CODE = 75

    def __init__(
        self,
        paths: RuntimePaths,
        *,
        port: int | None = None,
        host: str | None = None,
        log_level: str | None = None,
    ) -> None:
        self.paths = paths
        self.version = APP_VERSION
        self.config: dict = {}
        self.defaults: dict = {}
        self.config_warnings: list[dict[str, str]] = []
        self.token = ""
        self.db: Database | None = None
        self.scheduler: Scheduler | None = None
        self.assets: AssetCenter | None = None
        self.launcher: LauncherService | None = None
        self.calendar: CalendarCenter | None = None
        self.server: IWorksServer | None = None
        self.exit_code = 0
        #: 实际绑定的端口。与 config.service.port 可能短暂不一致（改端口未重启），
        #: Host/Origin 校验必须以真实监听端口为准，否则保存新端口后立即 403 锁死。
        self.bound_port: int | None = None

        #: 首次启动判定与自检快照（PRD APP-003/004），由 prepare() 填充
        self.boot: dict = {}
        self.checks: dict = {}
        self.init_completed_at: str | None = None

        self._cli_port = port
        self._cli_host = host
        self._cli_log_level = log_level
        self._started_monotonic = time.monotonic()
        self.started_at = datetime.now().astimezone()
        self._shutdown_done = False
        self.logger = logging.getLogger("iworks")

    # ------------------------------------------------------------ 装配
    def prepare(self) -> None:
        self.paths.ensure()

        self.defaults = settings.load_defaults()
        default_logging = self.defaults["logging"]
        self.logger = setup_logging(
            self.paths.logs_dir,
            level=default_logging["level"],
            max_bytes=default_logging["max_bytes"],
            backup_count=default_logging["backup_count"],
        )

        self.db = Database(self.paths.database_path)
        try:
            self.db.initialize()
        except sqlite3.Error as exc:
            raise StartupError(f"数据库初始化失败：{exc}") from exc

        # APP-003：记录本次启动。首次启动（无 first_run_at）时同时写入首次启动时间，
        # 后续启动只累加启动次数，不再重复初始化。
        self.boot = setup_module.record_boot(self.db)

        stored = self.db.load_config()
        config = settings.normalize(stored, self.defaults)
        errors, warnings = settings.validate(config)
        if errors:
            # PRD CONFIG-008：配置损坏要能恢复。这里不覆盖磁盘上的原配置，
            # 只是本次运行回落默认值，并把问题写进日志与 GET /api/config 的 warnings。
            self.logger.warning("stored config rejected", extra={"errors": errors})
            config = settings.normalize({}, self.defaults)
            warnings = errors
        if not stored:
            self.db.save_config(config)

        if self._cli_port is not None:
            config["service"]["port"] = int(self._cli_port)
        if self._cli_host:
            config["service"]["host"] = self._cli_host
        if self._cli_log_level:
            config["logging"]["level"] = str(self._cli_log_level).upper()

        cli_errors, _ = settings.validate(config, check_paths=False)
        if cli_errors:
            raise StartupError("；".join(item["message"] for item in cli_errors))

        self.config = config
        self.config_warnings = warnings
        self.token = security.ensure_token(self.paths.token_path)

        logging_config = self.config["logging"]
        self.logger = setup_logging(
            self.paths.logs_dir,
            level=logging_config["level"],
            max_bytes=logging_config["max_bytes"],
            backup_count=logging_config["backup_count"],
        )

        self.scheduler = Scheduler(self, build_specs())
        # 数字资产中心：载入索引缓存、初始化分类规则；轮询线程在 serve() 绑端口后启动
        self.assets = AssetCenter(self.paths, self.config)
        # 启动器与系统日历：数据都在用户数据目录下，首次启动从旧项目只读导入一份快照
        self.launcher = LauncherService(self.paths)
        self.calendar = CalendarCenter(self.paths, self.config)
        self._import_legacy_data()

        # 目录 / 库 / 配置 / Token / 调度器都已就绪 → 落初始化完成标记（只写一次）。
        self.init_completed_at = setup_module.mark_initialized(self.db)
        # APP-004：启动即自检一次；结果随 /api/setup 与菜单栏状态一起展示。
        # 自检失败不阻断启动——除数据库无法打开外，其余都要能进界面看原因（SERVICE-010）。
        self.checks = setup_module.run_checks(self)
        if not self.checks["ok"]:
            self.logger.warning(
                "preflight checks failed",
                extra={
                    "failed": [item["id"] for item in self.checks["items"] if item["status"] == "fail"],
                    "summary": self.checks["summary"],
                },
            )

        self.logger.info(
            "application prepared",
            extra={
                "version": self.version,
                "data_dir": str(self.paths.data_dir),
                "port": self.port,
                "host": self.host,
                "schema_version": self.db.schema_version(),
                "first_run": self.boot.get("first_run", False),
                "boot_count": self.boot.get("boot_count", 0),
                "checks_ok": self.checks["ok"],
            },
        )
        if not self.paths.frontend_dir.is_dir():
            self.logger.warning("frontend directory missing", extra={"path": str(self.paths.frontend_dir)})

    def _import_legacy_data(self) -> None:
        """首次启动从旧项目只读复制启动器数据与日历缓存（新目录已有数据时跳过）。"""
        assert self.launcher is not None and self.calendar is not None
        launcher_ready = (self.launcher.dir / "launchers.json").exists()
        calendar_ready = self.calendar.cache_path.exists()
        if launcher_ready and calendar_ready:
            return
        try:
            roots = setup_module.legacy_roots()
        except Exception:  # 旧目录探测失败不能影响启动
            self.logger.exception("legacy roots scan failed")
            return
        if not launcher_ready:
            try:
                source = self.launcher.import_legacy(roots)
                if source:
                    self.logger.info("legacy launcher data imported", extra={"source": source})
            except Exception:
                self.logger.exception("legacy launcher import failed")
        if not calendar_ready:
            try:
                source = self.calendar.import_legacy(roots)
                if source:
                    self.logger.info("legacy calendar cache imported", extra={"source": source})
            except Exception:
                self.logger.exception("legacy calendar import failed")

    # ------------------------------------------------------------ 运行时属性
    @property
    def port(self) -> int:
        return int(self.config["service"]["port"])

    @property
    def request_port(self) -> int:
        """安全校验用的端口：已绑定则用真实监听端口，否则用配置端口。"""
        return self.bound_port if self.bound_port is not None else self.port

    @property
    def host(self) -> str:
        return str(self.config["service"]["host"])

    @property
    def base_url(self) -> str:
        host = self.host
        if ":" in host:  # IPv6 字面量
            host = f"[{host}]"
        return f"http://{host}:{self.port}"

    @property
    def started_at_iso(self) -> str:
        return self.started_at.isoformat(timespec="seconds")

    def uptime_seconds(self) -> float:
        return time.monotonic() - self._started_monotonic

    @staticmethod
    def now_iso() -> str:
        return datetime.now().astimezone().isoformat(timespec="seconds")

    # ------------------------------------------------------------ 请求分发
    def dispatch(self, request):  # noqa: ANN001 - 避免 http_server ↔ router 循环引用
        from api.router import dispatch

        return dispatch(self, request)

    # ------------------------------------------------------------ 配置变更
    def apply_config(self, new_config: dict) -> list[str]:
        """保存并热应用配置；返回扁平化差异键。"""
        before = self.config
        changed = settings.diff_paths(before, new_config)
        if not changed:
            return []

        assert self.db is not None
        self.backup_config("auto")
        self.db.save_config(new_config)
        self.config = new_config

        if any(key.startswith("logging.") for key in changed):
            logging_config = new_config["logging"]
            self.logger = setup_logging(
                self.paths.logs_dir,
                level=logging_config["level"],
                max_bytes=logging_config["max_bytes"],
                backup_count=logging_config["backup_count"],
            )
        if self.scheduler is not None and any(key.startswith(("tasks.", "polling.")) for key in changed):
            self.scheduler.reconfigure()
        if self.assets is not None and any(
            key.startswith("workspace.") or key == "polling.vault_poll_seconds" for key in changed
        ):
            try:
                self.assets.apply_config(new_config)
            except Exception:  # 索引重扫失败不能影响配置保存结果
                self.logger.exception("asset center reconfigure failed")
        if self.calendar is not None and any(key.startswith("calendar.") for key in changed):
            self.calendar.apply_config(new_config)

        self.logger.info("config applied", extra={"changed": changed})
        return changed

    def backup_config(self, tag: str) -> Path:
        """写一份配置备份（0600）。升级/改配置前的保护动作，PRD CONFIG-004。"""
        assert self.db is not None
        timestamp = datetime.now().strftime("%Y%m%d-%H%M%S")
        path = self.paths.backups_dir / f"config-{timestamp}-{tag}.json"
        payload = {
            "exported_at": self.now_iso(),
            "app": "iworks",
            "version": self.version,
            "config": self.config,
        }
        descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(payload, handle, ensure_ascii=False, indent=2)
        self.logger.info("config backup written", extra={"path": str(path), "tag": tag})
        return path

    # ------------------------------------------------------------ 初始化状态 / 自检
    def refresh_checks(self) -> dict:
        """重跑自检（APP-004）。用户改完配置或修完权限后可手动触发。"""
        self.checks = setup_module.run_checks(self)
        self.logger.info(
            "preflight checks rerun",
            extra={"ok": self.checks["ok"], "summary": self.checks["summary"]},
        )
        return self.checks

    def setup_snapshot(self, *, include_legacy: bool = True) -> dict:
        """首次启动 / 自检 / 旧配置状态快照（GET /api/setup）。"""
        return setup_module.setup_state(self, include_legacy=include_legacy)

    def complete_onboarding(self, *, source: str = "app") -> dict:
        """首次配置引导完成（APP-006）。幂等，完成后写 meta 并留日志。"""
        state = setup_module.complete_onboarding(self.db, source=source)
        self.logger.info("onboarding completed", extra={"onboarding": state})
        return state

    # ------------------------------------------------------------ 服务控制
    def request_restart(self, *, reason: str) -> None:
        self.exit_code = self.RESTART_EXIT_CODE
        self.logger.info("restart requested", extra={"reason": reason, "exit_code": self.exit_code})
        threading.Thread(target=self._shutdown_after, args=(0.6,), name="iworks-restart", daemon=True).start()

    def _shutdown_after(self, delay: float) -> None:
        time.sleep(delay)
        server = self.server
        if server is not None:
            server.shutdown()

    def serve(self) -> int:
        address = (self.host, self.port)
        try:
            self.server = IWorksServer(address, self)
            self.bound_port = int(self.server.server_address[1])
        except OSError as exc:
            if exc.errno in {errno.EADDRINUSE, getattr(errno, "WSAEADDRINUSE", -1)}:
                message = "服务端口已被占用，请更换端口或关闭占用端口的程序后重试"
            else:
                message = "服务启动失败，请查看运行日志"
            self.logger.error(
                "bind failed",
                extra={"host": self.host, "port": self.port, "errno": exc.errno, "error": str(exc)},
            )
            print(f"✗ {message}", file=sys.stderr)
            return 2

        self._install_signal_handlers()
        assert self.scheduler is not None
        self.scheduler.start()
        if self.assets is not None:
            self.assets.start()

        self.logger.info(
            "service ready",
            extra={
                "url": self.base_url,
                "pid": os.getpid(),
                "data_dir": str(self.paths.data_dir),
                "frontend": str(self.paths.frontend_dir),
            },
        )
        print(
            f"{APP_NAME} {self.version}\n"
            f"  地址   {self.base_url}\n"
            f"  数据   {self.paths.data_dir}\n"
            f"  日志   {self.paths.log_path}\n"
            f"  令牌   {self.paths.token_path}（0600，浏览器走同源会话 Cookie）",
            flush=True,
        )

        try:
            self.server.serve_forever(poll_interval=0.5)
        except KeyboardInterrupt:
            self.logger.info("keyboard interrupt")
        finally:
            self.shutdown("serve_forever returned")
        return self.exit_code

    def shutdown(self, reason: str) -> None:
        if self._shutdown_done:
            return
        self._shutdown_done = True
        self.logger.info("shutting down", extra={"reason": reason})
        if self.assets is not None:
            self.assets.stop()
        if self.scheduler is not None:
            self.scheduler.stop()
        if self.server is not None:
            try:
                self.server.server_close()
            except OSError:
                pass
        self.logger.info("stopped", extra={"exit_code": self.exit_code})

    def _install_signal_handlers(self) -> None:
        def handle(signum, _frame):  # noqa: ANN001
            self.logger.info("signal received", extra={"signal": signum})
            server = self.server
            if server is not None:
                # serve_forever 在调用线程里跑，不能在信号处理器内直接调 shutdown（会死锁）
                threading.Thread(target=server.shutdown, name="iworks-signal", daemon=True).start()

        for sig in (signal.SIGTERM, signal.SIGINT):
            try:
                signal.signal(sig, handle)
            except (ValueError, OSError):
                continue
