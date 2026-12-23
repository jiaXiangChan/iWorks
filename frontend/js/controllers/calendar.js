/* 功能：系统日历页面控制器
   实现：沿用原项目 page + views + controllers 分层：月视图 / 选中日详情模板取 WayneView.use('calendar').c，
        接口走 WayneAPI（返回 { ok, ... }）；事件在 #page-root 上委托，主题切换重挂骨架后仍有效。
        月视图 + 选中日详情 + 手动同步 + 新建事件（仅创建，无改 / 删）。
        数据来自后端日历缓存（/api/calendar/events）；EventKit 读取 / 创建由桌面端代理执行。
   注意：#cal-today 仅工具栏「今天」按钮；头部今日日程统计节点为 #cal-today-count。
   创建日期：2026-12-17
   修改内容：从旧 SPA 单页迁移为独立页面控制器，改用 { ok } 接口约定与视图组件模板。 */
(function () {
  'use strict';

  const V = () => WayneView.use('calendar');
  const esc = (s) => escapeHtml(s);

  let curDate = new Date();
  let selectedDate = new Date();
  let events = [];
  let calendars = [];
  let syncedAt = '';
  let agent = { connected: false, last_seen_at: '' };
  let loadFailed = false;
  let syncing = false;

  function el(id) {
    return document.getElementById(id);
  }

  /* ---------------------------------------------------------------- 日期工具 */

  function dateKey(d) {
    return `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`;
  }

  function parseEventDate(value) {
    if (!value) return null;
    const d = new Date(String(value).replace(' ', 'T'));
    return Number.isNaN(d.getTime()) ? null : d;
  }

  function onDate(ev, d) {
    const start = parseEventDate(ev.start);
    return !!start && dateKey(start) === dateKey(d);
  }

  function pad2(n) {
    return String(n).padStart(2, '0');
  }

  /* ---------------------------------------------------------------- 渲染 */

  function renderStatus() {
    const status = el('cal-status');
    const dot = el('cal-dot');
    if (!status || !dot) return;
    dot.classList.remove('is-idle', 'is-busy');
    if (syncing) {
      dot.classList.add('is-busy');
      status.textContent = '正在同步系统日历…';
      return;
    }
    if (loadFailed) {
      dot.classList.add('is-idle');
      status.textContent = '日程暂时无法读取，请稍后重试';
      return;
    }
    if (agent.connected) {
      status.textContent = syncedAt ? `桌面端已连接 · 同步于 ${syncedAt}` : '桌面端已连接 · 尚未同步日程';
      return;
    }
    dot.classList.add('is-idle');
    status.textContent = syncedAt
      ? `同步于 ${syncedAt} · 桌面端未连接，可能不是最新`
      : '尚未同步 · 请保持桌面端软件运行并授予日历权限';
  }

  function renderStats() {
    const total = el('cal-total');
    if (total) total.textContent = String(events.length);
    const todayCount = el('cal-today-count');
    if (todayCount) todayCount.textContent = String(events.filter((ev) => onDate(ev, new Date())).length);
  }

  function renderCalendars() {
    const box = el('cal-calendars');
    if (!box) return;
    box.hidden = !calendars.length;
    box.innerHTML = calendars
      .map((name) => `<span class="cal-chip">${esc(name)}</span>`)
      .join('');
  }

  function renderAll() {
    const comp = V().c;
    const title = el('cal-title');
    if (title) title.textContent = comp.title(curDate);
    const grid = el('calendar-grid');
    if (grid) grid.innerHTML = comp.grid(curDate, selectedDate, events);
    const detail = comp.detail(selectedDate, events);
    const detailTitle = el('detail-title');
    const detailCount = el('detail-count');
    const box = el('cal-events');
    if (detailTitle) detailTitle.textContent = detail.title;
    if (detailCount) detailCount.textContent = detail.count;
    if (box) box.innerHTML = detail.html;
    renderCalendars();
    renderStats();
    renderStatus();
  }

  /* ---------------------------------------------------------------- 数据 */

  async function loadEvents() {
    const r = await WayneAPI.calendarEvents();
    if (r.ok) {
      events = Array.isArray(r.list) ? r.list : [];
      calendars = Array.isArray(r.calendars) ? r.calendars : [];
      syncedAt = r.synced_at || '';
      agent = r.agent || { connected: false, last_seen_at: '' };
      loadFailed = false;
    } else {
      loadFailed = true;
    }
    renderAll();
  }

  async function syncNow() {
    if (syncing) return;
    syncing = true;
    const btn = el('cal-sync');
    if (btn) {
      btn.disabled = true;
      btn.textContent = '同步中…';
    }
    renderStatus();
    try {
      const r = await WayneAPI.calendarSync();
      if (r.ok) {
        toast(`同步完成：${r.count ?? 0} 条日程`);
        syncing = false;
        await loadEvents();
      } else {
        toast(r.error || '同步失败，请检查日历授权');
        syncing = false;
        renderStatus();
      }
    } catch (e) {
      toast(e.message || '同步失败，请检查日历授权');
      syncing = false;
      renderStatus();
    } finally {
      syncing = false;
      if (btn) {
        btn.disabled = false;
        btn.innerHTML = `${WayneView.icon('refresh', 12)} 同步日程`;
      }
    }
  }

  /* ---------------------------------------------------------------- 新建事件（仅创建） */

  function openEventModal() {
    const mask = el('cal-event-mask');
    if (!mask) return;
    mask.hidden = false;
    const start = el('cev-start');
    if (start && !start.value) {
      const d = new Date();
      d.setMinutes(0, 0, 0);
      d.setHours(d.getHours() + 1);
      const base = selectedDate || new Date();
      const sameDay = base.getFullYear() === d.getFullYear()
        && base.getMonth() === d.getMonth()
        && base.getDate() === d.getDate();
      const y = sameDay ? d.getFullYear() : base.getFullYear();
      const m = sameDay ? d.getMonth() : base.getMonth();
      const day = sameDay ? d.getDate() : base.getDate();
      start.value = `${y}-${pad2(m + 1)}-${pad2(day)}T${pad2(d.getHours())}:${pad2(d.getMinutes())}`;
    }
    const title = el('cev-title');
    if (title) title.focus();
  }

  function closeEventModal() {
    const mask = el('cal-event-mask');
    if (mask) mask.hidden = true;
  }

  async function saveEvent() {
    const val = (id) => (el(id) || {}).value || '';
    const body = {
      title: val('cev-title').trim(),
      start: val('cev-start'),
      end: val('cev-end'),
      notes: val('cev-notes').trim(),
      calendar: val('cev-calendar').trim(),
      all_day: !!(el('cev-allday') || {}).checked,
    };
    if (!body.title) {
      toast('标题不能为空');
      return;
    }
    if (!body.start) {
      toast('开始时间不能为空');
      return;
    }
    const btn = el('btn-cev-save');
    if (btn) {
      btn.disabled = true;
      btn.textContent = '创建中…';
    }
    try {
      const r = await WayneAPI.calendarCreateEvent(body);
      if (!r.ok) {
        toast(r.error || '创建失败');
        return;
      }
      toast('事件已创建');
      closeEventModal();
      await loadEvents();
    } catch (e) {
      toast(e.message || '创建失败');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = '创建';
      }
    }
  }

  /* ---------------------------------------------------------------- 事件委托与初始化 */

  function bindEvents(root) {
    root.addEventListener('click', (ev) => {
      const t = ev.target;

      if (t.closest('#cal-event-mask')) {
        const mask = el('cal-event-mask');
        if (t === mask) {
          closeEventModal();
          return;
        }
        if (t.closest('#btn-cev-save')) {
          saveEvent();
          return;
        }
        if (t.closest('#btn-cev-cancel') || t.closest('#btn-cal-ev-close')) closeEventModal();
        return;
      }

      if (t.closest('#cal-prev')) {
        curDate = new Date(curDate.getFullYear(), curDate.getMonth() - 1, 1);
        renderAll();
        return;
      }
      if (t.closest('#cal-next')) {
        curDate = new Date(curDate.getFullYear(), curDate.getMonth() + 1, 1);
        renderAll();
        return;
      }
      if (t.closest('#cal-today')) {
        curDate = new Date();
        selectedDate = new Date();
        renderAll();
        return;
      }
      if (t.closest('#cal-sync')) {
        syncNow();
        return;
      }
      if (t.closest('#cal-new-event')) {
        openEventModal();
        return;
      }
      const cell = t.closest('.cal-day');
      if (cell && cell.dataset.d) {
        const parts = cell.dataset.d.split('-').map(Number);
        selectedDate = new Date(parts[0], parts[1], parts[2]);
        renderAll();
      }
    });

    document.addEventListener('keydown', (ev) => {
      if (ev.key !== 'Escape') return;
      const m = el('cal-event-mask');
      if (m && !m.hidden) closeEventModal();
    });

    document.addEventListener('iworks:data-refresh', () => {
      loadEvents();
    });
  }

  function rerender() {
    renderAll();
  }

  function init() {
    if (!document.getElementById('page-root')) return;
    const root = document.getElementById('page-root');
    if (root) bindEvents(root);
    rerender();
    WayneView.onThemeChange(rerender);
    loadEvents();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
