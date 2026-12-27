# iWorks

跨平台本地 AI 个人工作台：**原生桌面管理层 + 本地 Python 后端 + 浏览器访问工作台**。

- **产品名**：iWorks
- **目标平台**：macOS 13+ / Windows（TAS 3.1 / 3.2）
- **核心模式**：Native Desktop Manager + Local Backend Service + Browser Access
- **需求基线**：`docs/PRD.md`、`docs/TAS.md`、`docs/API.md`
- **当前阶段**：Phase 1 后端标准化 + Phase 2 macOS 管理层（PRD 4.1 运行环境与首次引导、4.2 自启动、4.3 服务管理已落地）

---

## 一、现在能跑什么

| 能力 | 状态 |
|---|---|
| `python3 backend/main.py` 独立启动本地服务 | ✅ 零三方依赖（标准库） |
| 健康检查 / 服务状态 / 系统信息 | ✅ |
| 配置读写（SQLite + JSON 备份，端口/路径校验） | ✅ |
| 数据源探测（存在、可读、可写、Markdown 计数） | ✅ |
| 结构化日志 + 按大小轮转 + 日志查询接口 | ✅ |
| 任务注册表 + 调度器（维护任务、Obsidian 索引任务真实执行，其余业务任务登记为「未迁移」） | ✅ |
| 数字资产（资产中心）：Obsidian Vault 扫描 / 增量轮询 / 分类规则热重载 / Markdown 预览 / 本地备注 | ✅ 从原项目迁入 |
| 启动器：应用池 / 分类板块（可收起）/ 启动器组一键启动 / 站点图标抓取与上传 | ✅ 从原项目迁入（应用调用仅 macOS；分类与启动器组在浏览器管理） |
| 日历：月视图 / 当日日程详情 / 同步日程 / 新建事件（仅创建） | ✅ 从原项目迁入（EventKit 由 macOS 桌面端代理执行） |
| 优雅退出、重启约定（退出码 75）、端口冲突提示（退出码 2） | ✅ |
| Token 鉴权、Host/Origin 校验、目录穿越防护 | ✅ |
| 浏览器工作台壳层（8 个业务模块导航，只承载业务工作台） | ✅ |
| 首次启动初始化 / 8 项运行环境自检 / 旧版本配置只读扫描与映射导入 | ✅（PRD 4.1 APP-003/004/005） |
| 浏览器服务未启动 / 不可用引导（指向桌面端软件，不在浏览器配置） | ✅（WEB-005/006） |
| 首次配置引导（桌面端软件三步向导：环境与旧数据 → Vault 实测 → 完成） | ✅（APP-006） |
| 版本与系统信息（桌面端「关于」页：软件版本 / 当前系统 / 后端平台 / Python / 数据目录） | ✅（APP-007） |
| macOS 管理层：菜单栏、自启动、进程托管、异常恢复、权限、原生主窗口（侧边滑轨 + 工作区） | ✅ 构建通过 |
| macOS 打包：内置 Python / 后端 / 前端进 App、签名、公证、DMG | 🧱 脚本已就绪（待按下方「5. 打包 macOS 安装包」实测） |
| macOS 自启动失败原因、端口冲突与启动失败详情 | ✅（START-006 / SERVICE-008/009/010） |
| Windows 管理层（.NET 10 + WinUI 3） | 🧱 骨架，未在 Windows 编译 |
| 原有业务模块（简报 / 内容 / 摄影 / 学习 / 提醒） | ⏳ Phase 4 迁移，界面显示真实空状态 |

**验收口径**：未迁移的模块只显示「尚未迁移」和原因，不摆占位数据、不伪造接口结果。

---

## 二、架构

```text
macOS Native（Swift / SwiftUI / AppKit）      Windows Native（C# / WinUI 3）
菜单栏 · 主窗口 · 自启动 · 进程托管 · 权限        同一职责，接口一致
                    └──────────────┬──────────────┘
                                   │ HTTP + JSON（127.0.0.1）
                          Python Backend（唯一业务核心）
                    配置 · 日志 · 调度 · 数据源 · 本地 API
                                   │
                        HTML / CSS / JS（浏览器 localhost）
                                   │
                    Obsidian Vault / 本地文件 / SQLite
```

- 原生层**只做系统集成**，不重写业务（TAS 2.1）。
- 系统日历（EventKit）属于系统能力：后端不引入 PyObjC，桌面端原生代理长轮询领取命令并回传日程快照，浏览器只读后端缓存。
- 后端是 macOS 与 Windows 的共享核心，不能各写一套。
- 前端保留 HTML/CSS/JS，不强制上框架；排版工作台仍属 Web 层。
- SQLite 只存运行配置/状态/任务记录，**不取代 Obsidian 作为内容真相源**（TAS 3.5）。

---

## 三、目录

```text
iWorks/
├── apps/
│   ├── macos/                 # Swift 原生管理层（XcodeGen 工程）
│   └── windows/               # C# / WinUI 3 骨架（Phase 3）
├── backend/
│   ├── app/                   # 配置、路径、数据库、日志、安全、应用装配
│   ├── api/                   # HTTP 传输、路由表、接口实现
│   ├── services/              # 业务服务（已迁入：数字资产 yaml_lite / asset_rules / assets；启动器 launcher；日历 calendar；jsonstore）
│   ├── scheduler/             # 任务注册表 + 调度器
│   ├── config/default.json    # 默认配置（唯一默认值来源）
│   ├── data/                  # 空占位；运行数据在用户目录
│   └── main.py                # 统一启动入口
├── frontend/                  # 分页工作台：index.html（入口跳转）+ page/*.html + css/{style,paper,topbar,calendar}.css + js/{view,theme,theme-boot,app,api}.js + js/controllers/ + views/{default,paper,topbar}/view.js + vendor/（marked / DOMPurify）
├── shared/
│   ├── api-contracts/         # 接口契约说明
│   └── schemas/               # JSON Schema：配置、服务状态、任务、初始化
├── packaging/                 # macOS DMG / Windows EXE 打包资源（Phase 5）
└── docs/                      # PRD / TAS / API / 开发记录（本地，不入库）
```

---

## 四、快速开始

### 1. 启动后端（开发）

```bash
cd /Users/wayne/Projects/iWorks
python3 backend/main.py
# → http://127.0.0.1:8787
```

常用参数：

```bash
python3 backend/main.py --port 8899 --data-dir /tmp/iworks-dev --log-level DEBUG
```

- 端口被占用：退出码 2，并打印可读原因。
- 数据目录默认 `~/Library/Application Support/WayneOS/`（TAS 7.1）。
- 首次启动生成 `config/api-token`（0600），浏览器自动走同源 Cookie，无需手动填 Token。

### 2. 打开工作台

浏览器访问 `http://127.0.0.1:8787/`。
浏览器只承载业务工作台（今日简报 / 数字资产 / 启动器 / 内容中心 / 摄影中心 / 日历 / 学习中心 / 提醒）。
运行状态、端口、启停服务、数据源、自检、系统信息与日志都在桌面端软件主窗口中操作：
- 首次启动且引导未完成时，桌面端会自动弹出三步「首次配置引导」窗口；
- 主窗口左侧为导航滑轨，右侧为工作区：**iWorks 监控**（默认首页：运行状态 / 运行时长 / 端口 / 版本 / 数据源概览 / 启停服务）、数据源、运行环境、权限、日志、关于；菜单栏「打开主窗口」或 ⌘, 可随时打开；
- 关闭主窗口不会退出软件，菜单栏与后台服务继续运行；
- 浏览器只承载工作台业务页面；服务未启动或不可用时只提示去桌面端软件处理（WEB-005/006）。

数字资产页（首个迁入的业务模块）：在桌面端「数据源」配置 Obsidian Vault 后自动索引全部 Markdown 文档，
支持分类卡片 / 文档列表 / Markdown 预览 / 本地备注 / 在 Obsidian 打开；后台按 `polling.vault_poll_seconds` 增量轮询。
分类规则在 `<数据目录>/config/asset_rules.yaml`（可手改，下一轮轮询自动重新分类），备注存 `<数据目录>/notes/`，
索引缓存存 `<数据目录>/cache/assets/`，全程只读 Vault、不写回任何文件。

启动器与日历页（同批迁入）：

- **启动器**：应用按分类标签分板块展示（板块可收起，折叠状态记在浏览器本地），点磁贴启动应用 / 打开链接或文件；
  「＋ 新增应用」维护应用池（类型 / 链接或路径 / 显示名称 / 所属分类 / 图标，网址可抓取站点图标，也可上传 SVG / PNG / JPG），
  「管理分类与启动器」维护分类标签（一个应用只能属于一个分类）与启动器组（一键启动整组）；
  数据存 `<数据目录>/launcher/launchers.json` 与 `icons.json`。应用 / 文件 / 文件夹调用由后端 `open` 执行，仅 macOS 可用。
- **日历**：月视图 + 选中日日程详情，数据读后端缓存 `<数据目录>/calendar/calendar.json`；
  「同步日程 / 新建事件」经后端命令队列由桌面端原生代理用 EventKit 执行（需要 iWorks 在运行）；
  首次同步 / 新建时若系统尚未询问过会弹出日历授权提示；被拒绝后可在桌面端「权限」页点击「打开系统设置」前往「隐私与安全性 › 日历」开启；
  桌面端启动后立即同步一次，并按 `tasks.calendar_sync.interval_seconds`（默认 1800 秒）周期同步（后台同步不主动弹授权提示）；
  同步范围由配置 `calendar.start_date / end_date / forward_days` 决定，`calendar.names` 按日历名过滤，`calendar.write_calendar` 指定写入日历（留空用系统默认日历），
  本次读到 0 条而旧缓存非空时默认保留原缓存（假空保护）。
- 首次启动若新数据目录缺少上述数据文件，会从旧项目 `WayneOS_Data/launcher/`、`WayneOS_Data/calendar/calendar.json` 只读导入一次（原文件不动）。

### 3. 构建 macOS 管理层

```bash
cd apps/macos
xcodegen generate
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project iWorks.xcodeproj -scheme iWorks -configuration Debug \
           -derivedDataPath .build build
open .build/Build/Products/Debug/iWorks.app
```

- 生成的 App 是菜单栏应用（`LSUIElement`），无 Dock 图标；启动后自动拉起后端，手动打开时弹出原生主窗口（登录项后台启动不弹窗）。
- 服务就绪后，桌面端内置的系统日历代理（EventKit）开始长轮询日历命令并周期上传日程快照；已授权时启动即同步，未授权时后台不弹窗、不读写，手动同步 / 新建事件会触发系统授权提示或返回明确的中文原因，不影响其他功能。
- 退出 App 会同步回收后端子进程（SIGTERM → 3s → SIGKILL）。
- 构建必须**非沙箱**执行：SwiftUI 宏插件需要写 `~/.swiftpm`（历史踩坑）。
- `.build/` 是编译产物，可随时删除。

### 4. Windows

进入 `apps/windows/README.md`，按「首次构建清单」在 Windows 环境校正包版本后再构建。
当前开发机为 macOS，无 .NET SDK，**未编译验证**，不声称可用。

### 5. 打包 macOS 安装包（DMG）

```bash
# 本机验证（ad-hoc 签名，无需开发者账号，仅本机/测试用）
packaging/macos/build-dmg.sh
# → packaging/macos/build/iWorks-1.0.0-arm64.dmg

# 对外分发（Developer ID 签名 + 公证；凭据只需保存一次）
xcrun notarytool store-credentials iworks-notary \
  --apple-id "你的 Apple ID" --team-id "TEAMID" --password "App 专用密码"
SIGN_IDENTITY="Developer ID Application: 你的名字 (TEAMID)" \
NOTARY_PROFILE=iworks-notary \
packaging/macos/build-dmg.sh
```

- 资源装配在 Xcode Build Phase（`apps/macos/Scripts/stage-resources.sh`）完成：Xcode 里 **Debug / Release / Archive** 构建出的 `iWorks.app` 都会自动带上 `Resources/{backend,frontend,python}`，开发期的 App 也是自包含的。内置 Python 由 `packaging/macos/prepare-python.sh` 按架构下载并用官方 SHA256SUMS 校验，缓存到 `packaging/macos/.cache/`（首次约 23 MB）；后端零三方依赖，不需要 pip。修改后端/前端源码后重新构建即可更新包内副本；终端里单独跑 `python3 backend/main.py` 仍直接读仓库目录。
- `build-dmg.sh` 只负责 Xcode 构建之后的发布步骤：逐个重签 `Resources/python` 内的 Mach-O 二进制 → 带 entitlements 签 App → 可选公证/staple → 生成带 `/Applications` 软链的 DMG。对外分发必须用它（Xcode 不会给 `Resources` 里的嵌套二进制做 Developer ID 签名）。
- 打包后 App 只使用包内 `Resources/{python,backend,frontend}`，不再回落系统 Python 或开发机仓库。服务生命周期仍由 `PythonHost` 托管：App 启动即拉起后端，App 正常退出 / 菜单「停止服务」/ 重启服务时同步回收（SIGTERM → 3 秒 → SIGKILL）。
- Release 默认 `ONLY_ACTIVE_ARCH = YES`（单架构，与内置 Python 匹配）；Intel 机器用 `ARCH=x86_64` 单独出一份 DMG（内置 Python 为单架构，暂不产出 universal2；多架构构建会在资源装配阶段明确报错）。
- 未签名/未公证的 DMG 在别的 Mac 上会被 Gatekeeper 拦截；对外发布需要 Apple Developer Program 的 **Developer ID Application** 证书并完成公证（Apple Distribution 证书不能用于公证）。「开机自启动」依赖 `SMAppService`，需把 App 放入 `/Applications` 且已正确签名。
- 打包前提：Xcode、`xcodegen`，以及能访问 GitHub Releases；首次打包约下载 23 MB 运行时。

---

## 五、数据与安全

| 项 | 位置 / 约定 |
|---|---|
| 用户数据 | `~/Library/Application Support/WayneOS/{config,database,logs,cache,backups}` |
| SQLite | `database/iworks.sqlite`（配置、任务记录、迁移留痕；schema 版本 2） |
| 启动器数据 | `launcher/launchers.json`（应用池 / 分类 / 启动器组，schema_version 3）+ `launcher/icons.json`（图标库） |
| 日历缓存 | `calendar/calendar.json`（桌面端同步的日程快照，浏览器与后续模块只读） |
| 日志 | `logs/backend.log`（JSON Lines，5MB × 3 轮转）、`logs/launcher.log`（子进程输出） |
| Token | `config/api-token`（0600，原生层读取；前端拿不到） |
| 网络 | 仅监听 `127.0.0.1`；校验 Host / Origin；拒绝 `"null"` Origin |
| 用户文件 | 只读写用户选择的目录；不移动、不复制、不删除原始笔记 |

安全边界细节见 `docs/API.md` 第 1 节；原生层不绕过 macOS/Windows 权限机制。

---

## 六、开发约定

1. **接口三方对齐**：`backend/api/router.py` ↔ `docs/API.md` ↔ `shared/schemas/`，改一处必须改三处。
2. **未迁移不造假**：没有实现的模块返回真实空状态；任务 `available=false` 时手动触发返回 409。
3. **不改用户数据**：任何扫描/整理逻辑默认只读；写操作必须显式、原子、可回滚。
4. **路径与凭据**：路径从 `RuntimePaths` 取，凭据从文件/Keychain 取，不写死在代码和前端。
5. **验证方式**：后端 `python3 -m compileall` + 真实 curl；macOS `xcodebuild` 必须通过；
   未经实机验证的能力在文档里标注，不当作已完成。

---

## 七、文档

- `docs/PRD.md`：产品需求（V1.0 验收标准、里程碑）
- `docs/TAS.md`：技术架构（分层、目录、通信、生命周期）
- `docs/API.md`：本机接口契约与退出码
- `docs/DEV.md`：开发记录与已知阻塞
- `docs/legacy/`：上一版方向的设计稿（仅归档，不作为当前依据）
