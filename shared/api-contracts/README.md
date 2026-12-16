# 本机 API 契约 v1

> 与 `backend/api/router.py` 的路由表一一对应。改接口必须同时改这里、`docs/API.md` 和前端调用处。
> 结构定义见 `shared/schemas/`。

## 传输

| 项 | 约定 |
|---|---|
| 协议 | HTTP/1.1 + JSON（UTF-8） |
| 监听 | 仅回环：`127.0.0.1` / `localhost` / `::1`（TAS 5.3） |
| 基地址 | `http://127.0.0.1:{port}`，端口来自配置，默认 8787 |
| 请求体上限 | 2 MB |
| 错误信封 | `{"error":{"code":"...","message":"...","details":...}}` |

## 鉴权

- `/api/health` 免鉴权（只读、无敏感信息，供原生层探活）。
- 其余接口二选一：
  - `Authorization: Bearer <token>`：桌面管理层读 `config/api-token`（0600）；
  - `Cookie: iworks_session=<token>`：浏览器由 `GET /` 响应下发，HttpOnly + SameSite=Strict，前端 JS 读不到。
- 所有请求校验 `Host` 必须是回环地址；带 `Origin` 时必须是同源回环。
- `security.require_token=false` 时关闭鉴权，仅用于本地排障，不建议长期使用。

## 端点

| 方法 | 路径 | 用途 | 关键字段 |
|---|---|---|---|
| GET | `/api/health` | 健康检查 | `status` `version` `pid` `uptime_seconds` |
| GET | `/api/system/info` | 系统与路径信息 | `app` `platform`（含 `os_version` `cpu_count`）`runtime` `paths` |
| GET | `/api/config` | 读取配置 | `config` `warnings` `updated_at` |
| PUT | `/api/config` | 局部更新配置（深合并） | `changed` `warnings` `requires_restart` |
| POST | `/api/config/export` | 备份当前配置 | `path` `exported_at` |
| POST | `/api/config/import` | 整份替换配置 | 同 PUT |
| GET | `/api/datasources` | 数据源清单 + 探测 | `sources[].report` |
| POST | `/api/datasources/test` | 探测单个路径 | `report` |
| GET | `/api/service/status` | 服务自身状态 | `state` `scheduler_running` `degraded_tasks` |
| POST | `/api/service/restart` | 请求重启（202） | `exit_code=75` |
| GET | `/api/tasks` | 任务清单 + 最近记录 | `tasks` `recent_runs` |
| POST | `/api/tasks/{id}/run` | 手动触发；未迁移任务返回 409 | `task` |
| GET | `/api/task-runs` | 任务执行历史 | `runs` |
| GET | `/api/logs/files` | 日志文件列表 | `files` `directory` |
| GET | `/api/logs?name=&lines=` | 日志尾部 | `lines` `truncated` |
| GET | `/api/setup` | 首次启动状态 + 环境自检 + 旧配置扫描 + 引导状态 | `first_run` `boot_count` `onboarding` `checks` `legacy` `migrations` |
| POST | `/api/setup/checks` | 重跑运行环境自检（8 项） | `checks` |
| POST | `/api/setup/import-legacy` | 导入旧版本配置；无源 404 / 校验失败 422 | `applied` `changed` `plan` `requires_restart` |
| POST | `/api/setup/onboarding/complete` | 首次配置引导完成（幂等；桌面端调用，默认来源 app） | `onboarding.completed` `completed_at` `source` |
| GET | `/api/assets/stats` | 数字资产统计与扫描状态 | `total` `by_type` `scanned_at` `rev` `notes_count` `vault_configured` `vault_ready` |
| GET | `/api/assets/meta` | 分类展示元数据 | `labels.{type}.{name,icon,hidden,seq}` |
| GET | `/api/assets?type=&page=&pageSize=` | 资产列表（空 type = 全部） | `list[].{id,name,path,type,size,mtime,status,has_note}` `total` `page` |
| GET | `/api/assets/notes` | 有备注的文档列表 | `list[]` `total` |
| POST | `/api/assets/scan` | 强制全量重扫并清理孤儿备注 | `changed` `total` `scanned_at` `removed_notes` |
| GET | `/api/assets/{id}/content` | 读取 Markdown 正文 | `content` `path` `extension` `size` `mtime` |
| GET | `/api/assets/{id}/note` | 读取本地备注 | `asset_id` `content` `created_at` `updated_at` |
| PUT | `/api/assets/{id}/note` | 保存 / 清空本地备注（不写回 Vault） | `asset_id` `deleted` `updated_at` |
| POST | `/api/assets/{id}/open` | 在 Obsidian 中打开（仅 macOS） | `opened` |
| GET | `/api/launchers` | 启动器全量（启动器组 + 应用池 + 分类） | `list[]` `apps[]` `cats[]` |
| PUT | `/api/launchers` | 整表保存分类与启动器组（应用单归属） | `cats[].{id,name,app_ids}` `items[].{id,name,app_ids}` |
| POST | `/api/launcher-apps` | 新增应用（201） | `app.{id,type,value,label,icon,cat}` |
| PUT | `/api/launcher-apps/{id}` | 修改应用 | `app` |
| DELETE | `/api/launcher-apps/{id}` | 删除应用并移除组内引用 | `deleted` |
| POST | `/api/launcher-apps/{id}/launch` | 启动单个应用 / 打开链接或文件（仅 macOS） | `launched` `message` |
| POST | `/api/launcher-apps/fetch-icon` | 抓取站点图标并入库 | `icon` `name` |
| POST | `/api/launchers` | 新增启动器组（201） | `launcher` |
| GET | `/api/launchers/{id}` | 读取单个启动器组 | `launcher` |
| PUT | `/api/launchers/{id}` | 修改启动器组 | `launcher` |
| DELETE | `/api/launchers/{id}` | 删除启动器组（应用保留） | `deleted` |
| POST | `/api/launchers/{id}/launch` | 一键启动整组 | `launched` `results[].{ok,label,message}` |
| POST | `/api/launchers/{id}/items/{index}/launch` | 启动组内单个应用 | `launched` `message` |
| GET | `/api/calendar/events` | 日历缓存 + 桌面端代理状态 | `list[]` `count` `synced_at` `range` `source` `agent.{connected,last_seen_at}` |
| POST | `/api/calendar/sync` | 请求桌面端同步系统日历（阻塞等待 ≤10 秒） | `synced` `count` `synced_at` `range` `source` |
| POST | `/api/calendar/events` | 请求桌面端新建日程事件（201，仅创建） | `event.{title,start,end,all_day,calendar,event_id}` |
| GET | `/api/calendar/agent/next?wait=` | 桌面端长轮询领取命令 + 同步提示 | `command.{id,type,payload}` `sync.{start,end,interval_seconds}` |
| POST | `/api/calendar/agent/result` | 桌面端回传命令结果 | `id` `type` `status` `error` `result` |
| POST | `/api/calendar/snapshot` | 桌面端上传日程快照（假空保护 409） | `saved` `count` `synced_at` `range` |

## 状态枚举

服务：`Stopped` / `Starting` / `Running` / `Degraded` / `Restarting` / `Error`（TAS 6.2）。
后端自报只可能 `running` 或 `degraded`，其余状态由桌面管理层维护。

## 重启语义

`POST /api/service/restart` 返回 202 后，后端约 0.6 秒内以退出码 **75** 退出。
桌面管理层监听退出码并重新拉起；没有管理层时需手动启动（接口响应里也有说明）。
