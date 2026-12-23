/* 功能：日志查看页面控制器（/log）
   实现：调用 /api/logs/files 列出日志文件、/api/logs 读取最近日志并按纯文本渲染；
        每 5 秒自动刷新当前日志，支持切换文件与手动刷新。
   注意：主题切换会重挂页面骨架，需从 state 回填文件列表、当前选择与日志正文；
        所有日志内容只通过 textContent 写入，不拼 HTML。
   创建日期：2026-12-23
   修改内容：新增浏览器端日志查看页（替代桌面端日志栏）。 */
(function () {
  'use strict';

  const POLL_MS = 5000;
  const MAX_LINES = 400;

  const state = {
    files: [],
    current: 'backend.log',
    lines: [],
    meta: '等待读取…',
    error: '',
    loading: false,
    timer: null,
    active: true,
  };

  function $(selector) {
    return document.querySelector(selector);
  }

  function pad2(n) {
    return String(n).padStart(2, '0');
  }

  function fmtClock(value) {
    if (!value) return '';
    const d = new Date(value);
    if (Number.isNaN(d.getTime())) return '';
    return `${pad2(d.getHours())}:${pad2(d.getMinutes())}:${pad2(d.getSeconds())}`;
  }

  function renderFiles() {
    const select = $('#log-file');
    if (!select) return;
    const names = state.files.slice();
    if (!names.length) names.push('backend.log');
    select.innerHTML = names
      .map((name) => `<option value="${escapeHtml(name)}">${escapeHtml(name)}</option>`)
      .join('');
    select.value = names.includes(state.current) ? state.current : names[0];
  }

  function renderLog() {
    const view = $('#log-view');
    const meta = $('#log-meta');
    const refresh = $('#log-refresh');
    if (meta) meta.textContent = state.meta;
    if (refresh) {
      refresh.disabled = state.loading;
      refresh.classList.toggle('is-loading', state.loading);
    }
    if (!view) return;

    const nearBottom = view.scrollHeight - view.scrollTop - view.clientHeight < 48;
    if (state.error) {
      view.textContent = state.error;
      view.dataset.empty = '1';
      return;
    }
    delete view.dataset.empty;
    view.textContent = state.lines.length ? state.lines.join('\n') : '暂无日志记录。';
    if (nearBottom) view.scrollTop = view.scrollHeight;
  }

  async function loadFiles() {
    const r = await WayneAPI.logFiles();
    if (!r.ok) {
      state.files = [];
    } else {
      state.files = (r.files || []).map((item) => item.name).filter(Boolean);
    }
    if (!state.files.includes(state.current) && state.files.length) {
      state.current = state.files.includes('backend.log') ? 'backend.log' : state.files[0];
    }
    renderFiles();
  }

  async function loadLog(showLoading) {
    if (showLoading) {
      state.loading = true;
      renderLog();
    }
    const r = await WayneAPI.logContent(state.current, MAX_LINES);
    state.loading = false;
    if (!r.ok) {
      state.error = `读取日志失败：${r.error || '请稍后重试'}`;
      state.meta = state.current;
      renderLog();
      return;
    }
    state.error = '';
    state.lines = r.lines || [];
    const updated = fmtClock(r.modified_at);
    const count = state.lines.length;
    state.meta = `${state.current} · ${count} 行${updated ? ` · 更新于 ${updated}` : ''}${r.truncated ? ' · 仅显示最近部分' : ''}`;
    renderLog();
  }

  async function refresh(showLoading) {
    await loadFiles();
    await loadLog(showLoading);
  }

  function schedule() {
    clearTimeout(state.timer);
    if (!state.active) return;
    state.timer = setTimeout(async () => {
      await refresh(false);
      schedule();
    }, POLL_MS);
  }

  function bindEvents(root) {
    if (!root) return;
    root.addEventListener('click', (event) => {
      if (event.target.closest('#log-refresh')) {
        refresh(true);
      }
    });
    root.addEventListener('change', (event) => {
      if (event.target && event.target.id === 'log-file') {
        state.current = event.target.value;
        state.lines = [];
        state.meta = `正在读取 ${state.current}…`;
        renderLog();
        loadLog(true);
      }
    });
    document.addEventListener('visibilitychange', () => {
      state.active = !document.hidden;
      if (state.active) {
        refresh(false);
        schedule();
      } else {
        clearTimeout(state.timer);
      }
    });
  }

  function init() {
    const root = $('#page-root');
    if (!root) return;
    bindEvents(root);
    renderFiles();
    renderLog();
    WayneView.onThemeChange(() => {
      renderFiles();
      renderLog();
    });
    refresh(true).then(schedule);
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
