/* Wayne OS Desktop —— 浏览器工作台脚本
   边界：浏览器只承载业务工作台；配置、首次配置引导、系统信息与日志都在桌面端软件中。
   原则：
   1. 只渲染接口返回的真实数据；模块未迁移就显示空状态，不造数字；
   2. 浏览器不持有访问 Token：鉴权靠首页下发的同源 HttpOnly Cookie；
   3. 服务未启动 / 不可用（PRD WEB-005/006）时只引导用户打开桌面端软件，不在浏览器里做配置；
   4. 所有请求失败都要可见（顶部离线引导 + toast），不允许静默吞错。 */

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
};

const state = {
  config: null,
  status: null,
  tasks: [],
  version: '—',
  view: 'today',
  online: false,
};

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
  let response;
  try {
    response = await fetch(path, {
      method,
      credentials: 'same-origin',
      headers: body ? { 'Content-Type': 'application/json' } : undefined,
      body: body ? JSON.stringify(body) : undefined,
    });
  } catch {
    const error = new Error('无法连接本地服务');
    error.network = true;
    throw error;
  }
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

/* ---------------------------------------------------------------- 在线状态（WEB-005/006） */

function markOnline(online, title, detail) {
  state.online = online;
  const banner = $('#offline');
  banner.hidden = online;
  if (!online) {
    if (title) $('#offline-title').textContent = title;
    if (detail) $('#offline-detail').textContent = detail;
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
    if (error.network) {
      markOnline(
        false,
        '后台服务未启动',
        '无法连接本地服务。请打开 Wayne OS Desktop 软件启动服务，然后点击「重新检测」。',
      );
    } else {
      markOnline(
        false,
        '后台服务不可用',
        `${error.message}。请打开桌面端软件查看服务状态、失败原因与配置。`,
      );
    }
  }
}

async function loadConfig() {
  try {
    const data = await api('/api/config');
    state.config = data.config;
    renderConfig();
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
    ['端口', `<span class="mono">${esc(status.host)}:${esc(status.port)}</span>`],
    ['启动时间', fmtTime(status.started_at)],
    ['运行时长', fmtDuration(status.uptime_seconds)],
    ['调度器', status.scheduler_running ? '运行中' : '未运行'],
    ['数据版本', `schema v${status.schema_version}`],
  ].map(([key, value]) => `<div><dt>${key}</dt><dd>${value}</dd></div>`).join('');

  if (degraded) {
    toast(`以下任务最近执行失败：${status.degraded_tasks.join('、')}`, 'bad');
  }
}

function renderConfig() {
  const config = state.config;
  if (!config) return;
  const workspace = config.workspace || {};
  const vaultPath = (workspace.vault_path || '').trim();

  $('#assets-vault').innerHTML = `<div><dt>当前配置</dt><dd class="mono">${vaultPath
    ? esc(vaultPath)
    : '尚未配置，请在桌面端软件中设置'}</dd></div>`;

  $('#today-source').innerHTML = vaultPath
    ? `<div class="row"><div class="row-main"><span class="row-name">${esc(vaultPath)}</span></div><span class="tag is-muted">已配置</span></div>`
      + '<p class="hint">索引与统计尚未迁移，此处只显示路径配置；修改请到桌面端软件「设置 › 数据源」。</p>'
    : '<div class="row"><div class="row-main"><span class="row-name">尚未配置 Obsidian Vault</span></div><span class="tag is-warn">待配置</span></div>'
      + '<p class="hint">请打开桌面端软件，在「设置 › 数据源」或首次配置引导中配置 Vault 路径。</p>';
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
}

/* ---------------------------------------------------------------- 事件绑定 */

function bindEvents() {
  $('#nav').addEventListener('click', (event) => {
    const item = event.target.closest('.nav-item');
    if (item) switchView(item.dataset.view);
  });

  $('#retry-btn').addEventListener('click', () => refreshAll());
  $('#refresh-btn').addEventListener('click', () => refreshAll());

  window.addEventListener('hashchange', () => switchView(location.hash.replace('#', '')));
  window.addEventListener('online', () => refreshAll());
}

async function refreshAll() {
  await Promise.all([loadHealth(), loadStatus(), loadConfig(), loadTasks()]);
  schedulePolling();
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
}

document.addEventListener('DOMContentLoaded', init);
