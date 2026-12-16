/* Wayne OS Desktop —— 浏览器工作台脚本
   边界：浏览器只承载业务工作台页面；运行状态、数据源、端口、版本、启停服务与配置
   全部在桌面端软件（Wayne OS Desktop）中呈现和操作。
   原则：
   1. 未迁移模块只显示真实空状态，不造数据；
   2. 浏览器不持有访问 Token；
   3. 只在服务不可用（PRD WEB-005/006）时给出前往桌面端软件的引导，不展示运行状态。 */

'use strict';

const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => Array.from(root.querySelectorAll(selector));

const VIEWS = {
  today: { title: '今日简报', sub: '今日重点 · 待办 · AI 建议' },
  assets: { title: '数字资产', sub: 'Obsidian Vault 与内容索引' },
  launcher: { title: '启动器', sub: '应用、网址、文件与文件夹' },
  content: { title: '内容中心', sub: '内容创作与发布管理' },
  photo: { title: '摄影中心', sub: '拍摄 · 筛片 · 修图 · 发布' },
  calendar: { title: '日历', sub: '日程与任务安排' },
  learn: { title: '学习中心', sub: '英语学习与学习内容' },
  reminders: { title: '提醒', sub: '待办与重要事项' },
};

/* ---------------------------------------------------------------- 视图切换 */

function switchView(name) {
  if (!VIEWS[name]) return;
  $$('.nav-item').forEach((item) => item.classList.toggle('is-active', item.dataset.view === name));
  $$('.view').forEach((section) => section.classList.toggle('is-active', section.dataset.page === name));
  $('#view-title').textContent = VIEWS[name].title;
  $('#view-sub').textContent = VIEWS[name].sub;
  if (location.hash !== `#${name}`) history.replaceState(null, '', `#${name}`);
  $('.views').scrollTop = 0;
  document.dispatchEvent(new CustomEvent('viewchange', { detail: { view: name } }));
}

/* ---------------------------------------------------------------- 连接检测（仅不可用时提示） */

function setOffline(title, detail) {
  $('#offline-title').textContent = title;
  $('#offline-detail').textContent = detail;
  $('#offline').hidden = false;
}

function setOnline() {
  $('#offline').hidden = true;
}

async function checkService() {
  let response;
  try {
    response = await fetch('/api/health', { cache: 'no-store', credentials: 'same-origin' });
  } catch {
    setOffline(
      '后台服务未启动',
      '无法连接本地服务。请打开 Wayne OS Desktop 软件，在「iWorks 监控」中启动服务，然后点击「重新检测」。',
    );
    return false;
  }
  if (!response.ok) {
    setOffline(
      '后台服务不可用',
      `本地服务返回 HTTP ${response.status}。请打开 Wayne OS Desktop 软件，在「iWorks 监控」中查看状态与失败原因。`,
    );
    return false;
  }
  setOnline();
  return true;
}

/* ---------------------------------------------------------------- 日期问候 */

function greeting() {
  const hour = new Date().getHours();
  if (hour < 6) return '夜深了';
  if (hour < 11) return '早上好';
  if (hour < 14) return '中午好';
  if (hour < 18) return '下午好';
  return '晚上好';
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

/* ---------------------------------------------------------------- 初始化 */

function bindEvents() {
  $('#nav').addEventListener('click', (event) => {
    const item = event.target.closest('.nav-item');
    if (item) switchView(item.dataset.view);
  });

  $('#retry-btn').addEventListener('click', () => checkService());

  $('#refresh-btn').addEventListener('click', async () => {
    if (await checkService()) location.reload();
  });

  window.addEventListener('hashchange', () => switchView(location.hash.replace('#', '')));
  window.addEventListener('online', () => checkService());
}

async function init() {
  bindEvents();
  renderDate();
  const initial = location.hash.replace('#', '');
  switchView(VIEWS[initial] ? initial : 'today');
  await checkService();
  // 只做连接探测：服务中途不可用时给出前往桌面端软件的引导，不在页面展示运行状态。
  setInterval(checkService, 20000);
}

document.addEventListener('DOMContentLoaded', init);
