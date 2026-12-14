# Windows 原生管理层（Phase 3 骨架）

技术栈按 TAS 3.2：**C# / .NET 10 LTS / WinUI 3（Windows App SDK）**。
职责与 macOS 层完全一致：登录自启动、托盘、进程托管、服务状态、权限、打开工作台。
业务逻辑一律不在这里重写 —— Python 后端（`backend/`）是唯一业务核心。

## 现状

- 本目录是**工程骨架**，未在 Windows 环境编译验证（当前开发机为 macOS，无 .NET SDK）。
- `Platform/` 下五个管理类对应 TAS 4.2 的文件划分，接口以 `IPlatformServices` 统一。
- 首次在 Windows 上构建时，按 `README` 的「首次构建清单」校正包版本与清单文件。

## 目录

```
apps/windows/
├── iWorks.Manager.csproj       # net10.0-windows + WinUI 3
├── app.manifest                # 每显示器 DPI、Windows 10/11 支持声明
├── App.xaml / App.xaml.cs      # 应用入口（Launch 时拉起后台服务）
├── MainWindow.xaml(.cs)        # 最小管理面板：状态 + 启动/停止/重启 + 打开工作台
└── Platform/
    ├── IPlatformServices.cs    # TAS 4.1 统一能力接口
    ├── StartupManager.cs       # HKCU\...\Run（登录自启动）
    ├── ServiceManager.cs       # 拉起/探活/回收 Python 后端
    ├── CalendarManager.cs      # 系统日历（需 MSIX 身份，Phase 3 接入）
    ├── NotificationManager.cs  # Windows 通知（AppNotificationManager）
    └── TrayManager.cs          # 托盘（WinUI 3 无原生托盘，Phase 3 选型）
```

## 首次构建清单（在 Windows 上执行）

1. 安装 .NET 10 SDK 与 Windows App SDK 运行时；
2. `dotnet restore` 校正 `Microsoft.WindowsAppSDK` 包版本（当前为浮动 `1.7.*`）；
3. 核对 `TargetFramework` 与最低 Windows 版本（TAS 12 待确认项 9）；
4. 生成自签名证书或接入正式签名，验证 `StartupManager` 在注册表中的写入；
5. 用真实 `python.exe`（3.9+）跑通 `ServiceManager` 的启动与健康检查；
6. 验证卸载时清理启动项、保留 `%APPDATA%\WayneOS` 用户数据（UPDATE-005/007）。

## 与 macOS 的差异（允许）

- 不要求复刻 `SMAppService`，用注册表 Run 项实现同等用户体验；
- 托盘需要额外方案（H.NotifyIcon 或 Win32 `Shell_NotifyIcon`），Phase 3 定稿；
- 日历/通知需要包身份，未打包运行时降级为「不可用」，不得让其他模块崩溃。
