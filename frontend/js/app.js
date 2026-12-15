/* Wayne OS Desktop —— 工作台壳层脚本
   原则：
   1. 只渲染接口返回的真实数据；模块未迁移就显示空状态，不造数字；
   2. 浏览器不持有访问 Token：鉴权靠首页下发的同源 HttpOnly Cookie；
   3. 所有请求失败都要可见（顶部离线条 + toast），不允许静默吞错。 */

'use strict';

const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));

const VIEWS = {
  today: { title: '今日简报', sub: '本机运行 · 数据来自本地服务' },
  assets: { title: '数字资产', sub: 'Obsidian Vault 与内容索引' },
  launcher: { title: '启动器', sub: '应用、网址、文件与文件夹' },
  content: { title: '内容中心', sub: '内容创作与发布管理' },
  photo: { title: '摄影中心', sub: '拍摄 · 筛片 · 修图 · 发布' },
  calendar: { title: '日历', sub: '日程与任务安排' },
  learn: { title: '学习中心', sub: '英语学习与学习内容' },
  reminders: { title: '提醒', sub: '待办与重要事项' },
  data: { title: '数据管理', sub: '数据源、轮询与配置' },
  settings: { title: '设置', sub: '服务状态与运行日志' },
};

const state = {
  config: null,
  status: null,
  tasks: [],
  sources: [],
  setup: null,
  systemInfo: null,
  version: '—',
  view: 'today',
  online: false,
};

const SETUP_DISMISS_KEY = 'iworks.setup.banner.dismissed';
const ONBOARDING_SNOOZE_KEY = 'iworks.onboarding.snoozed';

/* ---------------------------------------------------------------- 基础工具 */

function esc(value) {
  return String(value ?? '').replace(/[&<>"']/g, (ch) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  }[ch]));
}

function fmtDuration(seconds) {
  const total = Math.max(0, Math.floor(Number(seconds) || 0));
  const day = Math.floor(total / 86400);
  const hour = Math.floor((total % 86400) / 3600);
  const minute = Math.floor((total % 3600) / 60);
  if (day) return `${day} 天 ${hour} 小时`;
  if (hour) return `${hour} 小时 ${minute} 分`;
  if (minute) return `${minute} 分 ${total % 60} 秒`;
  return `${total} 秒`;
}

function fmtTime(iso) {
  if (!iso) return '—';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return iso;
  const pad = (n) => String(n).padStart(2, '0');
  return `${date.getMonth() + 1}/${date.getDate()} ${pad(date.getHours())}:${pad(date.getMinutes())}`;
}

function fmtBytes(bytes) {
  const value = Number(bytes) || 0;
  if (value < 1024) return `${value} B`;
  if (value < 1024 * 1024) return `${(value / 1024).toFixed(1)} KB`;
  return `${(value / 1024 / 1024).toFixed(1)} MB`;
}

function greeting() {
  const hour = new Date().getHours();
  if (hour < 6) return '夜深了';
  if (hour < 11) return '早上好';
  if (hour < 14) return '中午好';
  if (hour < 18) return '下午好';
  return '晚上好';
}

function toast(message, kind = '') {
  const stack = $('#toast-stack');
  const node = document.createElement('div');
  node.className = `toast${kind ? ` is-${kind}` : ''}`;
  node.textContent = message;
  stack.appendChild(node);
  setTimeout(() => node.remove(), 4200);
}

async function api(path, { method = 'GET', body } = {}) {
  const response = await fetch(path, {
    method,
    credentials: 'same-origin',
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await response.text();
  let data = {};
  try {
    data = text ? JSON.parse(text) : {};
  } catch {
    data = { error: { message: `响应不是 JSON（HTTP ${response.status}）` } };
  }
  if (!response.ok) {
    const error = data.error || {};
    const details = error.details && error.details.errors
      ? '：' + error.details.errors.map((item) => item.message).join('；')
      : '';
    throw new Error((error.message || `请求失败（HTTP ${response.status}）`) + details);
  }
  return data;
}

/* ---------------------------------------------------------------- 在线状态 */

function markOnline(online, detail) {
  state.online = online;
  $('#offline').hidden = online;
  if (!online && detail) $('#offline-detail').textContent = detail;
  if (!online) {
    $('#service-label').textContent = '未连接';
    $('#service-pill .dot').className = 'dot is-bad';
    $('#rail-state').textContent = '未连接';
    $('#rail-dot').className = 'dot is-bad';
  }
}

/* ---------------------------------------------------------------- 视图切换 */

function switchView(name) {
  if (!VIEWS[name]) return;
  state.view = name;
  $$('.nav-item').forEach((item) => item.classList.toggle('is-active', item.dataset.view === name));
  $$('.view').forEach((section) => section.classList.toggle('is-active', section.dataset.page === name));
  $('#view-title').textContent = VIEWS[name].title;
  $('#view-sub').textContent = VIEWS[name].sub;
  if (location.hash !== `#${name}`) history.replaceState(null, '', `#${name}`);
  $('.views').scrollTop = 0;
}

/* ---------------------------------------------------------------- 数据加载 */

async function loadHealth() {
  try {
    const data = await api('/api/health');
    state.version = data.version || '—';
    $('#rail-version').textContent = state.version;
  } catch {
    /* 在线状态由 loadStatus 统一标记 */
  }
}

async function loadStatus() {
  try {
    const data = await api('/api/service/status');
    state.status = data;
    markOnline(true);
    renderStatus();
  } catch (error) {
    markOnline(false, error.message);
  }
}

async function loadConfig() {
  try {
    const data = await api('/api/config');
    state.config = data.config;
    renderConfig(data.warnings || []);
  } catch (error) {
    if (state.online) toast(`读取配置失败：${error.message}`, 'bad');
  }
}

async function loadTasks() {
  try {
    const data = await api('/api/tasks');
    state.tasks = data.tasks || [];
    renderTasks();
  } catch {
    /* 在线状态由 loadStatus 统一标记 */
  }
}

async function loadSources() {
  try {
    const data = await api('/api/datasources');
    state.sources = data.sources || [];
  } catch {
    state.sources = [];
  }
}

async function loadLogFiles() {
  try {
    const data = await api('/api/logs/files');
    const select = $('#log-file');
    select.innerHTML = (data.files || [])
      .map((file) => `<option value="${esc(file.name)}">${esc(file.name)} · ${fmtBytes(file.size)}</option>`)
      .join('') || '<option value="backend.log">backend.log</option>';
    if (data.files && data.files.length) await loadLog();
  } catch {
    /* 忽略：日志读取失败不阻塞主界面 */
  }
}

async function loadLog() {
  const name = $('#log-file').value || 'backend.log';
  try {
    const data = await api(`/api/logs?name=${encodeURIComponent(name)}&lines=200`);
    const view = $('#log-view');
    view.textContent = (data.lines || []).join('\n') || '（日志为空）';
    view.scrollTop = view.scrollHeight;
  } catch (error) {
    $('#log-view').textContent = `读取失败：${error.message}`;
  }
}

/* ---------------------------------------------------------------- 首次启动 / 自检 */

async function loadSetup() {
  try {
    const data = await api('/api/setup');
    state.setup = data;
    renderSetup();
  } catch (error) {
    if (state.online) toast(`读取初始化状态失败：${error.message}`, 'bad');
  }
}

function statusTag(status) {
  if (status === 'ok') return '<span class="tag is-ok">正常</span>';
  if (status === 'warn') return '<span class="tag is-warn">注意</span>';
  if (status === 'fail') return '<span class="tag is-bad">失败</span>';
  return '<span class="tag is-muted">未知</span>';
}

/** 长路径截断显示，避免把整行撑爆；完整值仍在配置页可见。 */
function shortValue(value, limit = 58) {
  const text = String(value ?? '');
  if (text.length <= limit) return text;
  return `${text.slice(0, 18)}…${text.slice(-(limit - 19))}`;
}

function renderSetup() {
  const setup = state.setup;
  if (!setup) return;

  const checks = setup.checks || { items: [], summary: {} };
  const items = checks.items || [];
  const summary = checks.summary || {};
  const fails = items.filter((item) => item.status === 'fail');
  const warns = items.filter((item) => item.status === 'warn');

  renderSetupBanner(setup, fails);

  $('#checks-summary').innerHTML = [
    `最近检测 ${esc(fmtTime(checks.checked_at))}`,
    `${summary.ok || 0}/${summary.total || 0} 项通过`,
    warns.length ? `${warns.length} 项注意` : '',
    fails.length ? `<span style="color: var(--danger)">${fails.length} 项失败</span>` : '',
    `第 ${setup.boot_count} 次启动`,
    `schema v${setup.schema_version}`,
    setup.init_completed_at ? `初始化于 ${esc(fmtTime(setup.init_completed_at))}` : '尚未完成初始化',
    setup.onboarding?.completed ? '首次引导已完成' : '首次引导未完成',
  ].filter(Boolean).join(' · ');

  $('#check-list').innerHTML = items.length
    ? items.map((item) => `
      <div class="row">
        <div class="row-main">
          <span class="dot ${item.status === 'ok' ? 'is-ok' : item.status === 'warn' ? 'is-warn' : 'is-bad'}"></span>
          <span class="row-name">${esc(item.label)}</span>
          ${statusTag(item.status)}
        </div>
        <span class="check-detail">${esc(item.detail)}${item.hint ? `<em>${esc(item.hint)}</em>` : ''}</span>
      </div>`).join('')
    : '<p class="hint">自检结果为空</p>';

  renderLegacy(setup.legacy || {});
}

function renderSetupBanner(setup, fails) {
  const banner = $('#setup-banner');
  const dismissed = sessionStorage.getItem(SETUP_DISMISS_KEY) === '1';

  if (fails.length) {
    banner.hidden = false;
    banner.classList.add('is-bad');
    $('#setup-banner-title').textContent = '运行环境自检未通过';
    $('#setup-banner-detail').textContent = fails
      .map((item) => `${item.label}：${item.detail}`)
      .join('；');
    return;
  }

  banner.classList.remove('is-bad');
  if (setup.first_run && !dismissed) {
    const summary = (setup.checks && setup.checks.summary) || {};
    banner.hidden = false;
    $('#setup-banner-title').textContent = '首次启动初始化完成';
    $('#setup-banner-detail').textContent =
      `数据目录、数据库、配置与访问令牌已就绪 · 自检 ${summary.ok || 0}/${summary.total || 0} 项通过 · 第 ${setup.boot_count} 次启动`;
    return;
  }
  banner.hidden = true;
}

function renderLegacy(legacy) {
  const source = legacy.source;
  const button = $('#legacy-import');
  const box = $('#legacy-detail');

  if (!source) {
    button.hidden = true;
    $('#legacy-summary').textContent = legacy.note || '未发现旧版本配置';
    const roots = legacy.roots || [];
    box.innerHTML = roots.length
      ? `<p class="hint">已扫描位置：${esc(roots.join('、'))}</p>`
      : '<p class="hint">没有可扫描的旧项目位置</p>';
    return;
  }

  button.hidden = false;
  $('#legacy-summary').textContent =
    `检测到 ${source.config_file}（修改于 ${fmtTime(source.modified_at)}）· 只读取，不改原文件`;
  const sections = (source.sections || []).filter((item) => item.exists).map((item) => item.label);
  box.innerHTML = `
    <div class="row">
      <div class="row-main"><span class="row-name">旧数据目录</span></div>
      <span class="row-meta mono">${esc(source.data_dir)}</span>
    </div>
    <div class="row">
      <div class="row-main"><span class="row-name">已有内容</span></div>
      <span class="row-meta">${sections.length ? esc(sections.join(' · ')) : '无'}</span>
    </div>
    <p class="hint">导入只映射可确定字段（Vault 路径、端口、轮询间隔），其余键保持原样并逐项给出原因；Obsidian 文件不会被移动或复制。</p>`;
}

function renderLegacyReport(report) {
  const plan = report.plan || {};
  const mapped = plan.mapped || [];
  const skipped = plan.skipped || [];
  $('#legacy-summary').textContent = `已导入 ${mapped.length} 项 · 原文件未被修改`;
  $('#legacy-import').hidden = true;

  $('#legacy-detail').innerHTML = [
    ...mapped.map((item) => `<div class="row">
      <div class="row-main"><span class="row-name">${esc(item.label)}</span></div>
      <span class="legacy-mapped">${esc(item.field)} = ${esc(shortValue(item.value))}${item.adjusted ? ` · <em class="legacy-adjust">${esc(item.adjusted)}</em>` : ''}</span>
    </div>`),
    skipped.length
      ? `<p class="hint">未迁移 ${skipped.length} 项：${esc(skipped.slice(0, 6).map((item) => `${item.key}（${item.reason}）`).join('；'))}${skipped.length > 6 ? ' 等' : ''}</p>`
      : '',
    (report.requires_restart || []).length
      ? `<p class="hint" style="color: var(--gold)">${esc(report.requires_restart.join('、'))} 需重启服务后生效</p>`
      : '',
  ].join('');
}

async function rerunChecks() {
  try {
    const data = await api('/api/setup/checks', { method: 'POST' });
    if (state.setup) state.setup.checks = data.checks;
    renderSetup();
    toast(data.checks.ok ? '自检全部通过' : '自检仍有未通过项', data.checks.ok ? 'ok' : 'bad');
  } catch (error) {
    toast(error.message, 'bad');
  }
}

async function importLegacy() {
  const button = $('#legacy-import');
  button.disabled = true;
  try {
    const report = await api('/api/setup/import-legacy', { method: 'POST', body: {} });
    if (!report.applied) {
      toast(report.reason || '旧配置中没有可迁移字段', '');
      return;
    }
    renderLegacyReport(report);
    toast(`已导入 ${(report.plan.mapped || []).length} 项旧配置`, 'ok');
    await Promise.all([loadConfig(), loadStatus()]);
  } catch (error) {
    toast(error.message, 'bad');
  } finally {
    button.disabled = false;
  }
}

/* ---------------------------------------------------------------- 渲染 */

function renderStatus() {
  const status = state.status;
  if (!status) return;
  const degraded = Array.isArray(status.degraded_tasks) && status.degraded_tasks.length > 0;
  const label = status.state === 'running' ? '运行中' : status.state === 'degraded' ? '部分异常' : status.state;

  $('#service-label').textContent = label;
  $('#service-pill .dot').className = `dot ${degraded ? 'is-warn' : 'is-ok'}`;
  $('#rail-state').textContent = label;
  $('#rail-dot').className = `dot ${degraded ? 'is-warn' : 'is-ok'}`;
  $('#hero-state').textContent = label;
  $('#hero-uptime').textContent = `已运行 ${fmtDuration(status.uptime_seconds)}`;

  $('#today-runtime').innerHTML = [
    ['进程', `PID ${status.pid}`],
    ['端口', `<span class="mono">${esc(status.host)}:${status.port}</span>`],
    ['启动时间', fmtTime(status.started_at)],
    ['运行时长', fmtDuration(status.uptime_seconds)],
    ['调度器', status.scheduler_running ? '运行中' : '未运行'],
    ['数据版本', `schema v${status.schema_version}`],
  ].map(([key, value]) => `<div><dt>${key}</dt><dd>${value}</dd></div>`).join('');

  $('#settings-runtime').innerHTML = [
    ['状态', `<span class="tag ${degraded ? 'is-warn' : 'is-ok'}">${esc(label)}</span>`],
    ['地址', `<span class="mono">${esc(status.url)}</span>`],
    ['PID / 端口', `<span class="mono">${status.pid} · ${status.port}</span>`],
    ['启动时间', fmtTime(status.started_at)],
    ['运行时长', fmtDuration(status.uptime_seconds)],
    ['Token 校验', status.token_required ? '已启用（本机）' : '已关闭'],
    ['配置更新时间', fmtTime(status.config_updated_at)],
  ].map(([key, value]) => `<div><dt>${key}</dt><dd>${value}</dd></div>`).join('');

  if (degraded) {
    toast(`以下任务最近执行失败：${status.degraded_tasks.join('、')}`, 'bad');
  }
}

function renderConfig(warnings) {
  const config = state.config;
  if (!config) return;
  const form = $('#config-form');
  const workspace = config.workspace || {};
  const polling = config.polling || {};

  const setValue = (name, value) => {
    const input = form.elements[name];
    if (input) input.value = value ?? '';
  };
  setValue('vault_path', workspace.vault_path);
  setValue('notes_dir', workspace.notes_dir);
  setValue('content_dir', workspace.content_dir);
  setValue('inspiration_dir', workspace.inspiration_dir);
  setValue('material_dir', workspace.material_dir);
  setValue('vault_poll_seconds', polling.vault_poll_seconds);
  setValue('auto_refresh_seconds', polling.auto_refresh_seconds);
  setValue('port', config.service?.port);

  $('#assets-path').value = workspace.vault_path || '';

  const warningBox = $('#config-warnings');
  const messages = (warnings || []).map((item) => item.message);
  warningBox.hidden = messages.length === 0;
  warningBox.innerHTML = messages.length
    ? `<strong>待处理</strong><ul>${messages.map((message) => `<li>${esc(message)}</li>`).join('')}</ul>`
    : '';

  $('#today-source').innerHTML = workspace.vault_path
    ? `<div class="row"><div class="row-main"><span class="row-name">${esc(workspace.vault_path)}</span></div><span class="tag is-muted">已配置</span></div>`
      + '<p class="hint">索引与统计尚未迁移，此处只显示路径配置。</p>'
    : '<div class="row"><div class="row-main"><span class="row-name">尚未配置 Obsidian Vault</span></div>'
      + '<button class="tag" data-goto="data">去配置</button></div>';

  renderPaths(state.systemInfo?.paths || {});
}

/* ---------------------------------------------------------------- 系统信息（APP-007） */

async function loadSystemInfo() {
  try {
    const data = await api('/api/system/info');
    state.systemInfo = data;
    renderSystemInfo(data);
    renderPaths(data.paths || {});
  } catch {
    $('#sysinfo-list').innerHTML = '<div><dt>系统信息</dt><dd>读取失败</dd></div>';
    $('#paths-list').innerHTML = '<div><dt>用户数据</dt><dd>读取失败</dd></div>';
  }
}

function renderSystemInfo(info) {
  const list = $('#sysinfo-list');
  if (!list) return;
  const platform = info.platform || {};
  const runtime = info.runtime || {};
  const app = info.app || {};
  const systemName = platform.system === 'Darwin' ? 'macOS' : (platform.system || '—');
  const systemVersion = platform.os_version || platform.release || '';
  const arch = platform.machine || '—';

  list.innerHTML = [
    ['软件名称', esc(app.name || 'Wayne OS')],
    ['版本号', `v${esc(app.version || '—')}`],
    ['当前系统', `${esc(systemName)} ${esc(systemVersion)}（${esc(arch)}）`],
    ['CPU 核心', esc(platform.cpu_count ?? '—')],
    ['Python', esc(platform.python || '—')],
    ['后端进程', `PID ${esc(runtime.pid ?? '—')} · <span class="mono">${esc(runtime.host || '127.0.0.1')}:${esc(runtime.port ?? '—')}</span>`],
    ['数据版本', `schema v${esc(runtime.schema_version ?? '—')}`],
    ['第三方依赖', '无（仅 Python 标准库）'],
  ].map(([key, value]) => `<div><dt>${key}</dt><dd>${value}</dd></div>`).join('');
}

function renderPaths(paths) {
  const list = $('#paths-list');
  if (!list) return;
  list.innerHTML = [
    ['用户数据', paths.data_dir],
    ['配置', paths.config_dir],
    ['数据库', paths.database],
    ['日志', paths.logs],
    ['缓存', paths.cache],
    ['备份', paths.backups],
    ['前端资源', paths.frontend],
  ].map(([key, value]) => `<div><dt>${key}</dt><dd class="mono">${esc(value ?? '—')}</dd></div>`).join('');
}

function taskTag(task) {
  if (!task.available) return '<span class="tag is-muted">未迁移</span>';
  if (!task.enabled) return '<span class="tag is-muted">已停用</span>';
  if (task.last_status === 'failed') return '<span class="tag is-bad">失败</span>';
  if (task.last_status === 'ok') return '<span class="tag is-ok">正常</span>';
  return '<span class="tag">待首次执行</span>';
}

function taskRow(task) {
  const detail = task.available
    ? (task.next_run_in_seconds != null ? `下次 ${fmtDuration(task.next_run_in_seconds)} 后` : '未排期')
    : '等待迁移';
  return `<div class="row">
    <div class="row-main"><span class="row-name">${esc(task.name)}</span>${taskTag(task)}</div>
    <span class="row-meta">${esc(detail)}</span>
  </div>`;
}

function renderTasks() {
  const tasks = state.tasks || [];
  $('#today-tasks').innerHTML = tasks.slice(0, 3).map(taskRow).join('') || '<p class="hint">暂无任务</p>';
  $('#settings-tasks').innerHTML = tasks.map((task) => {
    const meta = task.available
      ? `${task.last_run_at ? fmtTime(task.last_run_at) : '未执行'} · 每 ${task.interval_seconds}s`
      : '登记但未实现';
    return `<div class="row">
      <div class="row-main"><span class="row-name">${esc(task.name)}</span>${taskTag(task)}</div>
      <span class="row-meta">${esc(meta)}</span>
    </div>`;
  }).join('') || '<p class="hint">暂无任务</p>';
}

function renderReport(report) {
  const box = $('#assets-report');
  box.hidden = false;
  if (!report) {
    box.innerHTML = '<span style="color: var(--danger)">未返回探测结果</span>';
    return;
  }
  const ok = report.exists && report.is_dir && report.readable;
  const rows = [
    ['路径', `<span class="mono">${esc(report.path)}</span>`],
    ['存在 / 目录', `${report.exists ? '是' : '否'} / ${report.is_dir ? '是' : '否'}`],
    ['读取 / 写入', `${report.readable ? '可读' : '不可读'} / ${report.writable ? '可写' : '只读'}`],
    ['Markdown 文件', report.md_files == null ? '—' : `${report.md_files}${report.truncated ? '+' : ''} 篇`],
    ['结论', ok ? '<span class="tag is-ok">可用</span>' : `<span class="tag is-bad">${esc(report.error || '不可用')}</span>`],
  ];
  box.innerHTML = rows.map(([key, value]) => `<div><strong>${key}</strong>：${value}</div>`).join('');
}

/* ---------------------------------------------------------------- 首次配置引导（APP-006） */

const ONBOARDING_STEPS = [
  { eyebrow: '首次配置引导 · 1 / 3', title: '欢迎使用 Wayne OS', next: '下一步' },
  { eyebrow: '首次配置引导 · 2 / 3', title: '配置 Obsidian Vault', next: '保存并继续' },
  { eyebrow: '首次配置引导 · 3 / 3', title: '准备就绪', next: '完成并进入工作台' },
];

const ob = { step: 0, legacyReport: null };

function openOnboarding(step = 0) {
  ob.step = Math.max(0, Math.min(step, ONBOARDING_STEPS.length - 1));
  ob.legacyReport = null;
  $('#onboarding').hidden = false;
  renderOnboarding();
}

function closeOnboarding() {
  $('#onboarding').hidden = true;
}

function maybeOpenOnboarding() {
  if (!state.setup) return;
  const forced = new URLSearchParams(location.search).get('onboarding') === '1';
  const completed = Boolean(state.setup.onboarding?.completed);
  const snoozed = sessionStorage.getItem(ONBOARDING_SNOOZE_KEY) === '1';
  if (forced || (!completed && !snoozed)) openOnboarding(0);
}

function renderOnboarding() {
  const meta = ONBOARDING_STEPS[ob.step];
  const setup = state.setup || {};
  $('#ob-eyebrow').textContent = meta.eyebrow;
  $('#ob-title').textContent = meta.title;
  $('#ob-version').textContent = `v${state.version}`;
  $('#ob-next').textContent = meta.next;
  $('#ob-back').hidden = ob.step === 0;
  $('#ob-skip').hidden = ob.step === 2;
  $('#ob-steps').innerHTML = ONBOARDING_STEPS.map((_, index) => {
    const cls = index < ob.step ? 'is-done' : index === ob.step ? 'is-current' : '';
    return `<span class="${cls}"></span>`;
  }).join('');

  const body = $('#ob-body');
  if (ob.step === 0) body.innerHTML = onboardingWelcomeHtml(setup);
  else if (ob.step === 1) body.innerHTML = onboardingVaultHtml();
  else body.innerHTML = onboardingFinishHtml(setup);
}

function onboardingWelcomeHtml(setup) {
  const checks = setup.checks || { items: [], summary: {} };
  const items = checks.items || [];
  const summary = checks.summary || {};
  const fails = items.filter((item) => item.status === 'fail');
  const legacy = setup.legacy || {};
  const source = legacy.source;

  const checksHtml = items.length
    ? items.map((item) => `
      <div class="row">
        <div class="row-main">
          <span class="dot ${item.status === 'ok' ? 'is-ok' : item.status === 'warn' ? 'is-warn' : 'is-bad'}"></span>
          <span class="row-name">${esc(item.label)}</span>
          ${statusTag(item.status)}
        </div>
        <span class="check-detail">${esc(item.detail)}${item.hint ? `<em>${esc(item.hint)}</em>` : ''}</span>
      </div>`).join('')
    : '<p class="hint">自检结果为空</p>';

  let legacyHtml;
  if (source) {
    const sections = (source.sections || []).filter((item) => item.exists).map((item) => item.label);
    const report = ob.legacyReport;
    if (report && report.applied) {
      legacyHtml = `<p class="card-copy">已导入 ${(report.plan?.mapped || []).length} 项，原文件未被修改。</p>
        ${(report.plan?.mapped || []).map((item) => `<div class="row">
          <div class="row-main"><span class="row-name">${esc(item.label)}</span></div>
          <span class="legacy-mapped">${esc(item.field)} = ${esc(shortValue(item.value))}${item.adjusted ? ` · <em class="legacy-adjust">${esc(item.adjusted)}</em>` : ''}</span>
        </div>`).join('')}`;
    } else {
      legacyHtml = `<p class="card-copy">检测到旧版本配置 <span class="mono">${esc(source.config_file || '')}</span>${sections.length ? `，已有内容：${esc(sections.join('、'))}` : ''}。只映射 Vault 路径、端口与轮询间隔，<strong>不改原文件</strong>。</p>
        <div class="field-row"><button class="btn btn-ghost" id="ob-import" type="button">导入旧配置</button></div>`;
    }
  } else {
    legacyHtml = '<p class="card-copy">未发现旧版本配置，将从全新配置开始。</p>';
  }

  return `
    <p>这是首次配置引导，共三步：确认运行环境与旧数据 → 指定 Obsidian Vault → 完成。</p>
    <div class="wizard-summary">
      <div><dt>软件版本</dt><dd>v${esc(setup.version || state.version)}</dd></div>
      <div><dt>启动次数</dt><dd>第 ${esc(setup.boot_count ?? 1)} 次</dd></div>
      <div><dt>初始化</dt><dd>${setup.init_completed_at ? '已完成' : '进行中'}</dd></div>
    </div>
    <div class="wizard-block">
      <div class="wizard-block-head">
        <strong>运行环境自检</strong>
        <span class="tag ${checks.ok ? 'is-ok' : 'is-bad'}">${summary.ok || 0}/${summary.total || 0} 通过</span>
      </div>
      <div class="check-list">${checksHtml}</div>
      ${fails.length ? '<p class="hint">失败项不阻断使用，可稍后在「设置 › 运行环境自检」重新检测。</p>' : ''}
    </div>
    <div class="wizard-block">
      <div class="wizard-block-head">
        <strong>旧版本配置</strong>
        ${source ? '<span class="tag is-warn">检测到</span>' : '<span class="tag is-muted">未发现</span>'}
      </div>
      ${legacyHtml}
    </div>`;
}

function onboardingVaultHtml() {
  const current = state.config?.workspace?.vault_path || '';
  return `
    <p>指定 Obsidian Vault 的文件夹路径。Wayne OS 只读取该目录下的 Markdown 与素材，<strong>不会移动、改名或删除</strong>原始文件。</p>
    <div class="wizard-block">
      <div class="field-row">
        <input id="ob-vault" type="text" placeholder="/Users/you/Documents/Obsidian Vault" value="${esc(current)}" autocomplete="off" spellcheck="false">
        <button class="btn btn-ghost" id="ob-test" type="button">测试连接</button>
      </div>
      <div class="report" id="ob-report" hidden></div>
    </div>
    <p class="hint">暂时没有路径可点「稍后再说」关闭引导，稍后在「数字资产」页填写；路径保存前会先做有效性检测（DATA-008）。</p>`;
}

function onboardingFinishHtml(setup) {
  const checks = setup.checks || {};
  const workspace = state.config?.workspace || {};
  const url = state.status?.url || location.origin;
  const notice = setup.onboarding?.completed
    ? `<p class="hint">重新打开的引导不会重置首次完成时间（${esc(setup.onboarding.completed_at || '—')}）。</p>`
    : '';
  return `
    <p>必要配置已就绪，可以开始使用工作台。</p>
    <div class="wizard-summary">
      <div><dt>运行环境</dt><dd>${checks.ok ? '自检通过' : '有未通过项'}</dd></div>
      <div><dt>Vault</dt><dd class="mono">${workspace.vault_path ? esc(shortValue(workspace.vault_path, 30)) : '尚未配置'}</dd></div>
      <div><dt>访问地址</dt><dd class="mono">${esc(url)}</dd></div>
    </div>
    <div class="wizard-block">
      <div class="wizard-block-head">
        <strong>开机自启动</strong>
        <span class="tag is-muted">默认关闭</span>
      </div>
      <p class="card-copy">按要求不默认开启。需要随系统登录自动启动时，在桌面端菜单栏图标 › 设置 › 权限 中打开「登录时自动启动」；浏览器无法申请该项授权（START-001…004）。</p>
    </div>
    ${notice}`;
}

function renderObReport(report) {
  const box = $('#ob-report');
  if (!box) return;
  box.hidden = false;
  if (!report) {
    box.innerHTML = '<span style="color: var(--danger)">未返回探测结果</span>';
    return;
  }
  const ok = report.exists && report.is_dir && report.readable;
  const rows = [
    ['路径', `<span class="mono">${esc(report.path)}</span>`],
    ['存在 / 目录', `${report.exists ? '是' : '否'} / ${report.is_dir ? '是' : '否'}`],
    ['读取 / 写入', `${report.readable ? '可读' : '不可读'} / ${report.writable ? '可写' : '只读'}`],
    ['Markdown 文件', report.md_files == null ? '—' : `${report.md_files}${report.truncated ? '+' : ''} 篇`],
    ['结论', ok ? '<span class="tag is-ok">可用</span>' : `<span class="tag is-bad">${esc(report.error || '不可用')}</span>`],
  ];
  box.innerHTML = rows.map(([key, value]) => `<div><strong>${key}</strong>：${value}</div>`).join('');
}

async function obTestVault() {
  const path = ($('#ob-vault')?.value || '').trim();
  if (!path) {
    toast('请先填写 Vault 路径', 'bad');
    return;
  }
  try {
    const data = await api('/api/datasources/test', { method: 'POST', body: { path } });
    renderObReport(data.report);
  } catch (error) {
    toast(error.message, 'bad');
  }
}

async function obImportLegacy() {
  const button = $('#ob-import');
  if (button) button.disabled = true;
  try {
    const report = await api('/api/setup/import-legacy', { method: 'POST', body: {} });
    if (!report.applied) {
      toast(report.reason || '旧配置中没有可迁移字段', '');
      return;
    }
    ob.legacyReport = report;
    await Promise.all([loadConfig(), loadStatus(), loadSetup()]);
    renderOnboarding();
    toast(`已导入 ${(report.plan?.mapped || []).length} 项旧配置`, 'ok');
  } catch (error) {
    toast(error.message, 'bad');
  } finally {
    if (button) button.disabled = false;
  }
}

async function onboardingNext() {
  if (ob.step === 0) {
    ob.step = 1;
    renderOnboarding();
    return;
  }
  if (ob.step === 1) {
    const path = ($('#ob-vault')?.value || '').trim();
    if (!path) {
      toast('请填写 Vault 路径，或点「稍后再说」稍后配置', 'bad');
      return;
    }
    const button = $('#ob-next');
    button.disabled = true;
    try {
      const test = await api('/api/datasources/test', { method: 'POST', body: { path } });
      renderObReport(test.report);
      const report = test.report || {};
      if (!(report.exists && report.is_dir && report.readable)) {
        toast('路径未通过检测，请修正后再继续', 'bad');
        return;
      }
      const saved = await api('/api/config', { method: 'PUT', body: { workspace: { vault_path: path } } });
      state.config = saved.config;
      renderConfig(saved.warnings || []);
      ob.step = 2;
      renderOnboarding();
    } catch (error) {
      toast(error.message, 'bad');
    } finally {
      button.disabled = false;
    }
    return;
  }
  await finishOnboarding();
}

async function finishOnboarding() {
  const button = $('#ob-next');
  button.disabled = true;
  try {
    const data = await api('/api/setup/onboarding/complete', { method: 'POST', body: { source: 'web' } });
    if (state.setup) state.setup.onboarding = data.onboarding;
    sessionStorage.setItem(SETUP_DISMISS_KEY, '1');
    sessionStorage.removeItem(ONBOARDING_SNOOZE_KEY);
    if (new URLSearchParams(location.search).has('onboarding')) {
      const url = new URL(location.href);
      url.searchParams.delete('onboarding');
      history.replaceState(null, '', url.pathname + url.search + url.hash);
    }
    closeOnboarding();
    renderSetup();
    switchView('today');
    toast('首次配置引导已完成', 'ok');
  } catch (error) {
    toast(error.message, 'bad');
  } finally {
    button.disabled = false;
  }
}

/* ---------------------------------------------------------------- 操作 */

async function saveWorkspacePath() {
  const path = $('#assets-path').value.trim();
  try {
    const result = await api('/api/config', { method: 'PUT', body: { workspace: { vault_path: path } } });
    state.config = result.config;
    renderConfig(result.warnings || []);
    toast('Vault 路径已保存', 'ok');
  } catch (error) {
    toast(error.message, 'bad');
  }
}

async function testWorkspacePath() {
  const path = $('#assets-path').value.trim();
  if (!path) {
    toast('请先填写 Vault 路径', 'bad');
    return;
  }
  try {
    const data = await api('/api/datasources/test', { method: 'POST', body: { path } });
    renderReport(data.report);
  } catch (error) {
    toast(error.message, 'bad');
  }
}

async function saveConfigForm(event) {
  event.preventDefault();
  const form = $('#config-form');
  const value = (name) => form.elements[name].value.trim();
  const payload = {
    service: { port: Number(value('port')) },
    workspace: {
      vault_path: value('vault_path'),
      notes_dir: value('notes_dir'),
      content_dir: value('content_dir'),
      inspiration_dir: value('inspiration_dir'),
      material_dir: value('material_dir'),
    },
    polling: {
      vault_poll_seconds: Number(value('vault_poll_seconds')),
      auto_refresh_seconds: Number(value('auto_refresh_seconds')),
    },
  };
  try {
    const result = await api('/api/config', { method: 'PUT', body: payload });
    state.config = result.config;
    renderConfig(result.warnings || []);
    await loadStatus();
    const restart = result.requires_restart || [];
    toast(restart.length ? `已保存；${restart.join('、')} 需重启服务生效` : '配置已保存', restart.length ? '' : 'ok');
  } catch (error) {
    toast(error.message, 'bad');
  }
}

async function exportConfig() {
  try {
    const data = await api('/api/config/export', { method: 'POST' });
    toast(`备份已写入 ${data.path}`, 'ok');
  } catch (error) {
    toast(error.message, 'bad');
  }
}

/* ---------------------------------------------------------------- 事件绑定 */

function bindEvents() {
  $('#nav').addEventListener('click', (event) => {
    const item = event.target.closest('.nav-item');
    if (item) switchView(item.dataset.view);
  });

  document.addEventListener('click', (event) => {
    const goto = event.target.closest('[data-goto]');
    if (goto) switchView(goto.dataset.goto);
  });

  $('#retry-btn').addEventListener('click', () => refreshAll());
  $('#refresh-btn').addEventListener('click', () => refreshAll());
  $('#assets-save').addEventListener('click', saveWorkspacePath);
  $('#assets-test').addEventListener('click', testWorkspacePath);
  $('#config-form').addEventListener('submit', saveConfigForm);
  $('#config-reset').addEventListener('click', () => loadConfig());
  $('#backup-btn').addEventListener('click', exportConfig);
  $('#log-refresh').addEventListener('click', loadLog);
  $('#log-file').addEventListener('change', loadLog);
  $('#checks-rerun').addEventListener('click', rerunChecks);
  $('#legacy-import').addEventListener('click', importLegacy);
  $('#setup-goto').addEventListener('click', () => switchView('settings'));
  $('#setup-dismiss').addEventListener('click', () => {
    sessionStorage.setItem(SETUP_DISMISS_KEY, '1');
    $('#setup-banner').hidden = true;
  });

  $('#ob-next').addEventListener('click', onboardingNext);
  $('#ob-back').addEventListener('click', () => {
    if (ob.step > 0) {
      ob.step -= 1;
      renderOnboarding();
    }
  });
  $('#ob-skip').addEventListener('click', () => {
    sessionStorage.setItem(ONBOARDING_SNOOZE_KEY, '1');
    closeOnboarding();
  });
  $('#onboarding-reopen').addEventListener('click', () => openOnboarding(0));
  $('#ob-body').addEventListener('click', (event) => {
    if (event.target.closest('#ob-import')) obImportLegacy();
    else if (event.target.closest('#ob-test')) obTestVault();
  });

  window.addEventListener('hashchange', () => switchView(location.hash.replace('#', '')));
  window.addEventListener('online', () => loadStatus());
}

async function refreshAll() {
  await Promise.all([loadHealth(), loadStatus(), loadConfig(), loadTasks(), loadSources(), loadSetup(), loadSystemInfo()]);
  schedulePolling();
  if (state.view === 'settings') await loadLogFiles();
}

let pollingTimers = [];

/** 刷新节奏跟随后端配置（polling.auto_refresh_seconds），不写死在前端。 */
function schedulePolling() {
  pollingTimers.forEach((timer) => clearInterval(timer));
  pollingTimers = [];
  const seconds = Math.max(5, Number(state.config?.polling?.auto_refresh_seconds) || 15);
  pollingTimers.push(setInterval(loadStatus, seconds * 1000));
  pollingTimers.push(setInterval(loadTasks, Math.max(seconds, 30) * 1000));
}

function renderDate() {
  const now = new Date();
  const date = new Intl.DateTimeFormat('zh-CN', {
    year: 'numeric', month: 'long', day: 'numeric', weekday: 'long',
  }).format(now);
  const pad = (n) => String(n).padStart(2, '0');
  $('#today-date').textContent = `${date} · ${pad(now.getHours())}:${pad(now.getMinutes())}`;
  $('#greeting').textContent = `${greeting()}，Wayne`;
}

async function init() {
  bindEvents();
  renderDate();
  switchView(VIEWS[location.hash.replace('#', '')] ? location.hash.replace('#', '') : 'today');
  await refreshAll();
  await loadLogFiles();
  maybeOpenOnboarding();
}

document.addEventListener('DOMContentLoaded', init);
