# iWorks

个人 AI 工作台的原生 macOS 版本。本地单用户、文件即真相、不依赖任何云服务即可运行。

- **迁移源**：`/Users/wayne/Projects/Wayne-os`（浏览器 Web 版，保留不动，作为对照与回退）
- **工程名 / App 名**：iWorks
- **Bundle ID**：`com.wayneiworks.app`
- **最低系统**：macOS 15.0
- **工程生成**：XcodeGen（`project.yml`），与 iMoney / iFreeze 同惯例

---

## 零、当前进度

> 需求基线已从「S1 先复用 Web」切换到 `docs/` 的原生全量方案。

| 模块 | 状态 |
|---|---|
| 数据底座（配置 / 扫描 / 规则 / 索引 / 监听） | ✅ 完成 |
| 首次体验：选库 + 目录映射提案 | ✅ 完成（AI Key / 示例库 / 日历授权未做） |
| 2.3 数字资产 | ✅ 完成 |
| 其余 7 个业务页 | ⏳ 显示「还没迁移到原生界面」，不摆假数据 |

**已落地的能力**

- 库扫描只认 `.md`，`asset_id = sha256(相对路径)[:16]`，`body_hash` 只覆盖正文（只改 frontmatter 不刷新 `body_changed_at`）；
- 目录映射规则：8 类枚举、`**` 兜底必须最后、第一条命中生效、改规则 1 秒内重分类、每篇可查「命中第几条规则」；
- 索引 SQLite（`assets` / `notes` / `meta`），增量以 `mtime + size` 比对，重建索引不丢备注；
- 文件监听 FSEvents + 500ms 去抖（软链路径会先解析，`/tmp`、外置盘、iCloud 软链都能监听到）；
- 配置 `config/user.yaml` 手改热更新，改坏回退 `.bak`；
- 备注只存本地、600ms 防抖写库、空内容即删；
- 只读 Markdown 预览（标题 / 段落 / 列表 / 引用 / 代码 / 分隔线 / 图片占位）。

**跑起来**

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodegen generate
xcodebuild -project iWorks.xcodeproj -scheme iWorks -configuration Debug \
           -derivedDataPath .build build
open .build/Build/Products/Debug/iWorks.app
```

跑测试（32 项，纯逻辑 + SQLite + 扫描 + 监听）：

```bash
xcodebuild -project iWorks.xcodeproj -scheme iWorks -configuration Debug \
           -derivedDataPath .build test
```

> 构建必须**非沙箱**执行：SwiftUI 宏插件要写 `~/.swiftpm`，沙箱会拦成 `swift-plugin-server produced malformed response`。

**数据落在哪**：`~/Library/Application Support/iWorks/`
（`iWorks.sqlite` 索引与备注、`config/user.yaml`、`media/`、`backup/`、`logs/`）。
`IWORKS_DATA_DIR` 可临时改指别的目录，只用于冒烟测试，界面不暴露。

---

## 一、架构：三层，明确边界

iWorks 不是「把网页塞进窗口」，也不是「从头重写」。它是**原生为主体、Web 为特例**的单进程 App。

| 层 | 承载 | 归入标准 |
|---|---|---|
| **原生层** SwiftUI | 8 个导航模块（今天 / 启动器 / 资产 / 内容 / 摄影 / 学习 / 日历 / 提醒）+ 设置 | 默认归属。任何新功能先问「能不能原生」 |
| **保留 Web 层** WKWebView | 公众号排版工作台（`doc`）及其 CSS 主题 | 仅当依赖 DOM 时才归此层。当前只有排版一处 |
| **数据底座** | Obsidian Vault（`.md` + frontmatter）、应用数据目录（JSON / YAML） | 两层共用同一份文件，零数据库、零同步协议 |

### 为什么排版必须留在 Web

排版引擎要做三件原生做不到的事：解析 Markdown（`marked`）→ 按规范文档生成**内联样式 HTML** → 把带格式的富文本写进剪贴板，粘到公众号编辑器。这整条链路的前提是有 DOM。SwiftUI 里没有等价物，硬做等于重写一个 HTML 生成器并失去所见即所得。**这一层永久保留，不作为技术债。**

### 为什么数据层值得先原生化

旧版数据层 100% 是文件读写（`.md` + JSON/YAML），没有数据库。这意味着 Swift 可以直接读写同一份文件，**不存在 schema 迁移**。而旧版的 macOS 集成反而是最脆弱的部分：`pyobjc` 读日历、`osascript` 发通知、`http.server` 当后端。S2 换掉它们，收益最大、风险最低。

---

## 二、目录结构

```
iWorks/
├── project.yml                 # 唯一事实来源：Target / sources / 依赖 / entitlements 路径
├── .gitignore                  # 忽略 iWorks.xcodeproj（生成物）、DerivedData 等
├── README.md
│
├── Config/                     # 构建配置（与 XcodeGen 配合）
│   ├── Shared.xcconfig         # 共享值：bundle id / 版本 / 签名 / 架构
│   ├── Debug.xcconfig          # #include Shared，-Onone、保留断言
│   ├── Release.xcconfig        # #include Shared，-O、wholemodule、dSYM
│   └── iWorks.entitlements     # 沙盒关闭（红线的落点）
│
├── iWorks/                     # 主 App 源码（target 的 sources）
│   ├── iWorksApp.swift         # @main 入口：Scene、窗口、菜单、⌘R
│   ├── App/
│   │   ├── AppModel.swift      # App 级状态：后端生命周期 / 当前页 / 重载信号
│   │   └── AppDelegate.swift   # 只做一件事：退出时同步回收 Python 子进程
│   ├── Features/
│   │   ├── Main/
│   │   │   ├── MainWindowView.swift   # 侧栏 + 内容区（启动中 / 失败 / Web）
│   │   │   └── SidebarView.swift      # 主导航 + 工具区
│   │   ├── Settings/
│   │   │   ├── SettingsView.swift
│   │   │   └── GeneralSettingsView.swift
│   │   └── Briefing/ Assets/ Launcher/ Calendar/ Reminders/
│   │       Photo/ Content/ Learn/ Doc/    # 各模块目录，S3 起逐个填充
│   ├── Services/               # 非 UI 逻辑
│   │   ├── RuntimePaths.swift  # App 内唯一路径事实来源
│   │   ├── PythonHost.swift    # 托管子进程：拉起、健康检查、SIGTERM→SIGKILL
│   │   ├── APIClient.swift     # 后端 REST 客户端（S1 仅健康检查）
│   │   ├── KeychainStore.swift # 通用密码项封装（api_key 迁移待决策）
│   │   └── Vault/ Store/ Config/ AI/   # S2 填充：扫描 / 原子写 / 配置 / 大模型
│   ├── Models/
│   │   └── AppPage.swift       # 侧栏导航项与旧版页面文件的唯一映射
│   ├── Theme/                  # 主题引擎（壳层可替换 + 逐级回落），S3 填充
│   ├── WebBridge/
│   │   └── WebView.swift       # WKWebView 容器，站内留、外链走浏览器
│   └── Resources/
│       ├── Assets.xcassets
│       ├── Info.plist          # 由 project.yml 的 info 段生成
│       └── legacy-web/         # 文件夹引用：S1 复用旧 www/，S3 逐步缩小
│
├── iWorksTests/
│   └── AppPageTests.swift      # 只测纯逻辑：页面映射这类"约定型"代码
│
├── Scripts/
│   └── post-generate.sh        # postGenCommand：生成后自检沙盒/ATS/标识
│
└── iWorks.xcodeproj/           # ← 生成物，不提交（已在 .gitignore）
```

**为什么值放 xcconfig、结构放 project.yml**：改 bundle id、版本号、签名身份是最频繁的操作，不该每次都动工程定义；反过来，sources 与依赖必须只有一个来源，否则两边易漂移。

**分层纪律**：`Features/*` 之间不允许互相 import，跨模块协作只能经由 `Services/` 或协议注入。这条规则是后面能把 Python 逐块换掉的前提。

**与通用模板的三处偏差**（都是有意的）：

1. `Services/` 下保留了 `Vault / Store / Config / AI` 四个子目录 —— 十个文件平铺会比子目录更难找；
2. 多出 `Theme/` —— 模板的 Features/Services 二分覆盖不到"跨模块的呈现基础设施"；
3. 没有 `UpdateService.swift` —— 自动更新要接 Sparkle 才有意义，现在留空文件只是噪音，等真做时再加。

---

## 三、迁移映射

旧项目 7489 行 Python + 8774 行前端（约 40 个 `/api` 端点），按 S2 / S3 分两批迁移。

### 后端 → 原生（S2）

| 旧文件 | 行数 | 新归属 | 备注 |
|---|---:|---|---|
| `scanner.py` | 297 | `Core/Vault/Scanner` | 增量索引 |
| `rules.py` | 124 | `Core/Vault/RuleEngine` | `asset_rules.yaml` 热更新 |
| `store.py` | 106 | `Core/Store/AtomicFile` | 原子写入 |
| `notes.py` | 117 | `Core/Store/NotesStore` | 空内容即删、孤儿清理 |
| `appconfig.py` | 62 | `Core/Config/AppConfig` | 配置唯一入口 |
| `ai.py` | 284 | `Core/AI` | URLSession 替代 requests |
| `tasks.py` | 291 | `Features/Briefing` | `- [ ]` ↔ `- [x]` 写回 |
| `eventcal.py` | 419 | `Features/Calendar` | **pyobjc → 原生 EventKit** |
| `notify.py` | 251 | `Features/Reminders` | **osascript → UNUserNotificationCenter** |
| `launcher.py` | 726 | `Features/Launcher` | **→ NSWorkspace** |
| `photography.py` | 382 | `Features/Photo` | 摄像事件识别 + 状态机 |
| `contentc.py` | 199 | `Features/Content` | 写回 frontmatter |
| `learn.py` | 1459 | `Features/Learn` | 体量最大，可拆两步 |
| `themes.py` | 139 | `Theme` | 照片主题持久化 |
| `inspiration.py` | 46 | `Features/Assets` | 写入 `00_Inbox/03_Fleeting_Notes` |
| `server.py` | 2567 | 拆分至上述模块 | 仅剩路由壳，S2 结束应消失 |
| `grant_calendar.py` | 20 | 删除 | 原生授权无需此脚本 |

### 前端 → 原生（S3）

| 旧文件 | 行数 | 处理 |
|---|---:|---|
| `views/default/view.js` | 1608 | 全量模板 → 各 Feature 的 SwiftUI 视图 |
| `views/paper|doodle|topbar` | 212 / 198 / 54 | 见下节「主题模型」 |
| `js/controllers/*.js` | ~2900 | 数据加工逻辑 → 搬进对应 Feature 的 ViewModel |
| `css/*.css` | 2400 | 视觉参数 → `Theme` 的 tokens |
| `js/doc.js` + `js/wxformat.js` + `js/sysconf.js` | 651 / 521 / 933 | **永久保留在 `Resources/legacy-web`** |

---

## 四、主题模型（关键设计）

三套主题的真实体量，决定了它们不该被当成「皮肤」：

| 视图模块 | 行数 | 实际覆写范围 |
|---|---:|---|
| `default` | 1608 | 全量（壳层 + 8 页 + 组件） |
| `paper` 纸面工作台 | 212 | **只覆写壳层**（88px Space Rail + 细顶栏）+ 简报页 |
| `doodle` 涂鸦 | 198 | **只覆写壳层** + 简报页 |
| `topbar` 墨面顶栏 | 54 | **只覆写壳层**，页面全部回落 default |

结论：**主题 = 导航壳形态 + 简报页重排**，其余 8 页永远继承 `default`。

因此 `iWorks/Theme/` 从第一天就要实现两个语义，而不是复制四份界面：

1. **壳层可替换**：`sidebar`（default）/ `spaceRail`（paper）/ `floatingBar`（topbar）/ `doodle`
2. **逐级回落**：先找当前主题的实现，缺失则回落 `default`。这与旧 `view.js` 里 `merged()` 的语义必须一致 —— 一旦改成「主题必须实现全部」，三套主题就退化成三份完整实现，维护成本立刻失控。

`Theme` 还要承载视觉令牌：色板（深空靛紫 #3C3489 / 暖金 #EF9F27 / 雾霭紫 #908DA3 / 幽灵浅紫 #DCD8F0）、字体、圆角、纸纹。

---

## 五、三阶段路线

| 阶段 | 目标 | 验收标准 |
|---|---|---|
| **S1 工程壳** | XcodeGen 工程 + SwiftUI 外壳 + WKWebView 加载现有 `www/`，Python 以后台子进程跑 | 双击 `iWorks.app` 能打开，8 个页面功能与旧版一致，不依赖终端手动启服务 |
| **S2 换芯** | Swift 接管数据层与全部系统集成 | Python 从 7489 行降到只剩排版服务；关掉 Python 后除排版页外全部可用；索引、日历、通知均由原生产出 |
| **S3 换脸** | 视图逐页原生化：今天 → 资产 → 摄影 → 内容 → 日历 → 提醒 → 学习 → 设置 | 除排版页外不加载任何 Web 视图；三套主题在原生层可切换 |

S1 的价值不在「能用」——旧版本来就能用。价值在于**先把工程化跑通**：签名、图标、数据目录、日志、菜单、崩溃捕获。这些不做，S2 / S3 无处落地。

---

## 六、数据层

详见本地 `docs/数据层设计.md`（含定价与上架策略，不入公开仓库）。三条要点：

1. **三类数据三种待遇**：Obsidian 存真源（不复制）、7 类用户数据必须迁移、其余缓存直接丢弃重建。需要迁移的总量约 800KB。
2. **数据目录**：目标态是 `~/Library/Application Support/iWorks/`，S2 接管写入时一次性迁移。
3. **S1 完全不碰数据**：`appconfig.py` 里 `DATA_DIR` 硬编码为「脚本同级目录」，没有环境变量入口。与其为了搬目录先去改后端，不如让 S1 沿用旧 `WayneOS_Data/`（仍是 Python 单写入者，零风险），等 S2 Swift 接管写入时一并搬。双写风险只在两个进程同时跑时出现，S1 的用法天然规避。

不可妥协的兼容契约：`asset_id = sha256(相对路径)[:16]`、时间保留原始表示不转 `Date`、`schema_version` 只增不改语义。

---

## 七、构建

```bash
cd /Users/wayne/Projects/iWorks
xcodegen generate          # 由 project.yml 生成 iWorks.xcodeproj，并跑 Scripts/post-generate.sh 自检
open iWorks.xcodeproj      # 在 Xcode 里 ⌘R
```

命令行构建（产物落在 `.build/`，点开头目录，平时看不见）：

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project iWorks.xcodeproj -scheme iWorks \
           -configuration Debug -derivedDataPath .build build
open .build/Build/Products/Debug/iWorks.app
```

`.build/` 是纯编译产物（当前约 140MB），可随时 `rm -rf .build`，下次构建自动重建，与源码无关。里面的 `Build/Products/Debug/` 是 Xcode 的固定布局，不是我设计的目录层数。

**生成后自检**（`Scripts/post-generate.sh`，由 `options.postGenCommand` 自动触发）会硬性检查三件"错了就白屏"的事：沙盒必须为 `false`、`NSAllowsLocalNetworking` 必须为 `true`、入口与 Info.plist 必须存在。这些键配错的表现是「App 能开但什么都加载不出来」，比编译错误难查得多。

### 三个已踩过的 XcodeGen 陷阱

| 现象 | 根因 | 正确做法 |
|---|---|---|
| entitlements 内容凭空消失，shell 脚本读不到键 | `entitlements:` 段会按 `properties` **重写**该文件；未给 `properties` 时直接清成 `<dict/>` | 改用 `settings.base.CODE_SIGN_ENTITLEMENTS` 引用，XcodeGen 只引用不改写 |
| `Cannot code sign because the target does not have an Info.plist` | 测试 bundle 没有 `info:` 段 | 测试 target 设 `GENERATE_INFOPLIST_FILE: YES` |
| `xcodebuild test` 只构建、一个测试都不跑 | XcodeGen 默认不把测试目标挂进 App 的 scheme | 显式声明 `schemes.iWorks.test.targets` |

校验 entitlements 时还要注意：`plutil -extract com.apple.security.app-sandbox` 会把键名里的点当 keypath 分隔符，必须用 `/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox"`。

### 已验证

```bash
xcodegen generate                                    # ✓ 生成成功
xcodebuild -scheme iWorks -configuration Debug build # ✓ BUILD SUCCEEDED
xcodebuild -scheme iWorks build-for-testing          # ✓ TEST BUILD SUCCEEDED
```

测试**已编译链接但未执行** —— 单元测试宿主是主 App，跑起来会连带拉起 Python 后端。要跑请在 Xcode 里按 ⌘U，或先接受后端启动的副作用。

**代码级验证**（不依赖 Xcode）：

```bash
xcrun swiftc -typecheck -parse-as-library -swift-version 5 \
  -target arm64-apple-macos15.0 -sdk "$(xcrun --show-sdk-path)" \
  $(find iWorks -name "*.swift")
```

**当前两个阻塞（需人工执行一次）：**

```bash
# 1) Xcode 已装，但工具链还指向 CommandLineTools，xcodebuild 直接报错
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer

# 2) 缺工程生成器
brew install xcodegen
```

### Python 后端的现状（已停用）

原生模块自己读写文件与索引，**启动时不再拉起 Python**。`PythonHost` / `APIClient` / `WebView` 三个文件保留，等「排版工作台」接入 Web 引擎时再用；下面这张表届时仍然适用：

| 项 | 默认值 | 覆盖方式 |
|---|---|---|
| 后端目录 | `~/Projects/Wayne-os` | 环境变量 `IWORKS_SERVER_ROOT` |
| 解释器 | `<后端目录>/.venv/bin/python3`，缺失回落 `/usr/bin/python3` | — |
| 端口 | 8787 | 与 `settings.yaml` 的 `port` 保持一致 |
| 日志 | `~/Library/Application Support/iWorks/logs/server.log` | 设置面板「打开日志」 |

---

## 八、边界：明确不做的事

- **不做沙盒**：必须直读 iCloud 下的任意 Vault 路径。
- **不把库放进数据库**：Obsidian 仍是唯一内容真相源；SQLite 只装**派生索引 + 本地备注**，删掉可重建（备注除外）。
- **不做多用户 / 云同步**：单机单用户。
- **不在原生层重写排版引擎**：见第一节。
- **不一次重写全部界面**：未迁移的页面显示「还没迁移」，不摆假数据。
