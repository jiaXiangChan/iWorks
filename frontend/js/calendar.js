/* Wayne OS —— 系统日历页控制器（从原项目 controllers/calendar.js + view.js 日历模板移植）
   月视图 + 选中日详情 + 手动同步 + 新建事件（仅创建，无改 / 删）。
   数据来自后端日历缓存（/api/calendar/events）；EventKit 读取 / 创建由桌面端代理执行：
   「同步日程 / 创建事件」会阻塞等待桌面端完成（通常 1 秒内），无桌面端响应时给出明确提示。 */
(function () {
  'use strict';

  const api = window.iworks.api;
  const toast = window.iworks.toast;
  const esc = window.iworks.escapeHtml;

  const ICON_PIN = '<svg class="ico" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/></svg>';
  const ICON_REFRESH = '<svg class="ico" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/></svg>';
  const ICON_PLUS = '<svg class="ico" width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/></svg>';

  let curDate = new Date();
  let selectedDate = new Date();
  let events = [];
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
    return isNaN(d.getTime()) ? null : d;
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
    const todayCount = el('cal-today');
    if (todayCount) todayCount.textContent = String(events.filter((ev) => onDate(ev, new Date())).length);
  }

  function gridHtml() {
    const y = curDate.getFullYear();
    const m = curDate.getMonth();
    const today = new Date();
    let html = ['一', '二', '三', '四', '五', '六', '日']
      .map((w) => `<div class="cal-weekday">${w}</div>`)
      .join('');
    const lead = (new Date(y, m, 1).getDay() + 6) % 7;
    const daysInMonth = new Date(y, m + 1, 0).getDate();
    const cell = (d, out) => {
      const dayEvents = events.filter((ev) => onDate(ev, d));
      const cls = ['cal-day'];
      if (out) cls.push('out');
      if (dateKey(d) === dateKey(today)) cls.push('today');
      if (dateKey(d) === dateKey(selectedDate)) cls.push('selected');
      const dots = dayEvents.length
        ? `<div class="cal-dots">${dayEvents.slice(0, 4).map(() => '<span class="cal-dot"></span>').join('')}${dayEvents.length > 4 ? '<span class="cal-more">…</span>' : ''}</div>`
        : '';
      const firstTitle = dayEvents.length ? `<div class="cal-day-title">${esc(dayEvents[0].title)}</div>` : '';
      return `
        <button type="button" class="${cls.join(' ')}" data-d="${d.getFullYear()}-${d.getMonth()}-${d.getDate()}">
          <span class="cal-day-num">${d.getDate()}</span>
          ${dots}
          ${firstTitle}
        </button>`;
    };
    for (let i = lead - 1; i >= 0; i -= 1) html += cell(new Date(y, m, -i), true);
    for (let i = 1; i <= daysInMonth; i += 1) html += cell(new Date(y, m, i), false);
    const totalCells = Math.ceil((lead + daysInMonth) / 7) * 7;
    let nextDay = 1;
    for (let i = lead + daysInMonth; i < totalCells; i += 1) html += cell(new Date(y, m + 1, nextDay++), true);
    return html;
  }

  function detailHtml() {
    const fmtHM = (value) => {
      const d = parseEventDate(value);
      return d ? `${pad2(d.getHours())}:${pad2(d.getMinutes())}` : '--';
    };
    if (!selectedDate) {
      return { title: '请选择日期', count: '', html: '<div class="cal-empty">点击上方任意日期，查看该日日程</div>' };
    }
    const ymd = `${selectedDate.getFullYear()} 年 ${selectedDate.getMonth() + 1} 月 ${selectedDate.getDate()} 日`;
    const dayEvents = events.filter((ev) => onDate(ev, selectedDate));
    if (!dayEvents.length) {
      return { title: ymd, count: '共 0 条日程', html: '<div class="cal-empty">当天暂无日程</div>' };
    }
    const html = dayEvents.map((ev) => {
      let time;
      if (ev.all_day) {
        time = '全天';
      } else {
        const s = parseEventDate(ev.start);
        const e = parseEventDate(ev.end);
        if (!s) time = '--';
        else if (e && dateKey(e) !== dateKey(s)) time = fmtHM(ev.start);
        else time = e ? `${fmtHM(ev.start)}–${fmtHM(ev.end)}` : fmtHM(ev.start);
      }
      const loc = ev.location ? `<div class="ev-sub">${ICON_PIN} ${esc(ev.location)}</div>` : '';
      const note = ev.notes ? `<div class="ev-sub">${esc(ev.notes)}</div>` : '';
      return `
        <div class="cal-event">
          <div class="ev-time">${time}</div>
          <div class="ev-main">
            <div class="ev-title">${esc(ev.title || '（无标题）')}</div>
            ${loc}${note}
          </div>
          ${ev.calendar ? `<span class="ev-cal">${esc(ev.calendar)}</span>` : ''}
        </div>`;
    }).join('');
    return { title: ymd, count: `共 ${dayEvents.length} 条日程`, html };
  }

  function renderAll() {
    const title = el('cal-title');
    if (title) title.textContent = `${curDate.getFullYear()} 年 ${curDate.getMonth() + 1} 月`;
    const grid = el('calendar-grid');
    if (grid) grid.innerHTML = gridHtml();
    const detail = detailHtml();
    const dt = el('detail-title');
    const dc = el('detail-count');
    const box = el('cal-events');
    if (dt) dt.textContent = detail.title;
    if (dc) dc.textContent = detail.count;
    if (box) box.innerHTML = detail.html;
    renderStats();
    renderStatus();
  }

  /* ---------------------------------------------------------------- 数据 */

  async function loadEvents() {
    try {
      const r = await api('/api/calendar/events');
      events = Array.isArray(r.list) ? r.list : [];
      syncedAt = r.synced_at || '';
      agent = r.agent || { connected: false, last_seen_at: '' };
      loadFailed = false;
    } catch (e) {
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
      const r = await api('/api/calendar/sync', { method: 'POST', body: '{}' });
      toast(`同步完成：${r.count} 条日程`);
      syncing = false;
      await loadEvents();
    } catch (e) {
      toast(e.message || '同步失败，请检查日历授权');
      syncing = false;
      renderStatus();
    } finally {
      syncing = false;
      if (btn) {
        btn.disabled = false;
        btn.innerHTML = `${ICON_REFRESH} 同步日程`;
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
      await api('/api/calendar/events', { method: 'POST', body: JSON.stringify(body) });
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

  function bindEvents() {
    const page = document.querySelector('.calendar-page');
    if (page) {
      page.addEventListener('click', (ev) => {
        const t = ev.target;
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
    }

    const mask = el('cal-event-mask');
    if (mask) {
      mask.addEventListener('click', (ev) => {
        const t = ev.target;
        if (t === mask) {
          closeEventModal();
          return;
        }
        if (t.closest('#btn-cev-save')) {
          saveEvent();
          return;
        }
        if (t.closest('#btn-cev-cancel') || t.closest('#btn-cal-ev-close')) closeEventModal();
      });
    }

    document.addEventListener('keydown', (ev) => {
      if (ev.key !== 'Escape') return;
      const m = el('cal-event-mask');
      if (m && !m.hidden) closeEventModal();
    });

    document.addEventListener('viewchange', (ev) => {
      if (ev.detail && ev.detail.view === 'calendar') {
        loadEvents();
      }
    });
  }

  function init() {
    if (!el('calendar-grid')) return;
    bindEvents();
    renderAll();
  }

  document.addEventListener('DOMContentLoaded', init);
})();
