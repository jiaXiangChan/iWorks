"""Wayne OS Desktop 后端应用包。

职责：配置、状态、日志、调度等桌面化基础设施。
不承担：原生层职责（托盘 / 自启动 / 权限），也不在此重写原有业务模块。
"""

APP_NAME = "Wayne OS Desktop"
APP_SLUG = "iworks"
APP_VERSION = "1.0.0-dev"

__all__ = ["APP_NAME", "APP_SLUG", "APP_VERSION"]
