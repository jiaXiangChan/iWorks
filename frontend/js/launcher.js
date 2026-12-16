/* Wayne OS —— 启动器页控制器
   从原项目 www/js/controllers/launcher.js + views/default/view.js（启动器模板）移植：
   - 应用按「分类标签」分板块展示（仅分类收纳，可展开 / 收起，折叠状态记在 localStorage）；
   - 磁贴点击 = 单应用启动，hover 出现编辑 / 删除；
   - 「管理分类与启动器」弹窗：分类标签（应用单归属）+ 启动器组（一键启动工作流，原系统设置里的部分）；
   - 后端接口：/api/launchers（含整表保存 PUT）、/api/launcher-apps（含图标抓取与单应用启动）。 */
(function () {
  'use strict';

  const api = window.iworks.api;
  const toast = window.iworks.toast;
  const esc = window.iworks.escapeHtml;

  const FOLD_KEY = 'iworks-lc-folded';
  const TYPE_ICONS = { app: 'monitor', url: 'link', folder: 'folder', file: 'file-text' };
  const MAX_ICON_FILE_BYTES = 200 * 1024;

  // 与原项目一致的内联 SVG 图标库（Lucide 风格，stroke=currentColor）
  const ICONS = {
    home: '<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><polyline points="9 22 9 12 15 12 15 22"/>',
    zap: '<polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"/>',
    layers: '<polygon points="12 2 2 7 12 12 22 7 12 2"/><polyline points="2 17 12 22 22 17"/><polyline points="2 12 12 17 22 12"/>',
    pen: '<path d="M12 20h9"/><path d="M16.5 3.5a2.12 2.12 0 0 1 3 3L7 19l-4 1 1-4Z"/>',
    camera: '<path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z"/><circle cx="12" cy="13" r="3"/>',
    calendar: '<rect x="3" y="4" width="18" height="18" rx="2"/><line x1="16" y1="2" x2="16" y2="6"/><line x1="8" y1="2" x2="8" y2="6"/><line x1="3" y1="10" x2="21" y2="10"/>',
    bell: '<path d="M6 8a6 6 0 0 1 12 0c0 7 3 9 3 9H3s3-2 3-9"/><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0"/>',
    palette: '<circle cx="13.5" cy="6.5" r=".5"/><circle cx="17.5" cy="10.5" r=".5"/><circle cx="8.5" cy="7.5" r=".5"/><circle cx="6.5" cy="12.5" r=".5"/><path d="M12 2C6.5 2 2 6.5 2 12s4.5 10 10 10c.926 0 1.648-.746 1.648-1.688 0-.437-.18-.835-.437-1.125-.29-.289-.438-.652-.438-1.125a1.64 1.64 0 0 1 1.668-1.668h1.996c3.051 0 5.555-2.503 5.555-5.554C21.965 6.012 17.461 2 12 2z"/>',
    refresh: '<polyline points="23 4 23 10 17 10"/><polyline points="1 20 1 14 7 14"/><path d="M3.51 9a9 9 0 0 1 14.85-3.36L23 10M1 14l4.64 4.36A9 9 0 0 0 20.49 15"/>',
    'list-checks': '<path d="m3 17 2 2 4-4"/><path d="m3 7 2 2 4-4"/><path d="M13 6h8"/><path d="M13 12h8"/><path d="M13 18h8"/>',
    lightbulb: '<line x1="9" y1="18" x2="15" y2="18"/><line x1="10" y1="22" x2="14" y2="22"/><path d="M15.09 14c.18-.98.65-1.74 1.41-2.5A4.65 4.65 0 0 0 18 8 6 6 0 0 0 6 8c0 1 .23 2.23 1.5 3.5.76.76 1.23 1.52 1.41 2.5"/>',
    alert: '<path d="m10.29 3.86-8.47 14.14A2 2 0 0 0 3.53 21h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"/><line x1="12" y1="9" x2="12" y2="13"/><line x1="12" y1="17" x2="12.01" y2="17"/>',
    inbox: '<polyline points="22 12 16 12 14 15 10 15 8 12 2 12"/><path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/>',
    'file-text': '<path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"/><polyline points="14 2 14 8 20 8"/><line x1="16" y1="13" x2="8" y2="13"/><line x1="16" y1="17" x2="8" y2="17"/>',
    trash: '<polyline points="3 6 5 6 21 6"/><path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6m3 0V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>',
    pause: '<rect x="6" y="4" width="4" height="16"/><rect x="14" y="4" width="4" height="16"/>',
    play: '<polygon points="5 3 19 12 5 21 5 3"/>',
    plus: '<line x1="12" y1="5" x2="12" y2="19"/><line x1="5" y1="12" x2="19" y2="12"/>',
    chevron: '<polyline points="6 9 12 15 18 9"/>',
    monitor: '<rect x="2" y="3" width="20" height="14" rx="2"/><line x1="8" y1="21" x2="16" y2="21"/><line x1="12" y1="17" x2="12" y2="21"/>',
    link: '<path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/>',
    folder: '<path d="M22 19a2 2 0 0 1-2 2H4a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h5l2 3h9a2 2 0 0 1 2 2z"/>',
    book: '<path d="M4 19.5A2.5 2.5 0 0 1 6.5 17H20"/><path d="M6.5 2H20v20H6.5A2.5 2.5 0 0 1 4 19.5v-15A2.5 2.5 0 0 1 6.5 2z"/>',
    box: '<path d="m21 8-9-5-9 5v8l9 5 9-5V8Z"/><path d="m3.3 7 8.7 5 8.7-5"/><path d="M12 22V12"/>',
    video: '<path d="m22 8-6 4 6 4V8Z"/><rect x="2" y="6" width="14" height="12" rx="2"/>',
    chat: '<path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/>',
    paperclip: '<path d="m21.44 11.05-9.19 9.19a6 6 0 0 1-8.49-8.49l8.57-8.57A4 4 0 1 1 18 8.84l-8.59 8.57a2 2 0 0 1-2.83-2.83l8.49-8.48"/>',
    pin: '<path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/>',
    volume: '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><path d="M15.54 8.46a5 5 0 0 1 0 7.07"/>',
    'volume-x': '<polygon points="11 5 6 9 2 9 2 15 6 15 11 19 11 5"/><line x1="23" y1="9" x2="17" y2="15"/><line x1="17" y1="9" x2="23" y2="15"/>',
  };

  function icon(name, size) {
    const s = size || 16;
    return `<svg class="ico" width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ''}</svg>`;
  }

  /* ---------------------------------------------------------------- 状态 */

  let cats = []; // 分类标签 [{id, name}]
  let apps = []; // 应用池
  let items = []; // 启动器组
  let editingId = null; // null = 新增应用
  let naIcon = ''; // 弹窗图标值（dataURL / 图标库引用名 / 内置名）
  let loading = false;

  function el(id) {
    return document.getElementById(id);
  }

  /* ---------------------------------------------------------------- 折叠记忆 */

  function getFolded() {
    try {
      const list = JSON.parse(localStorage.getItem(FOLD_KEY) || '[]');
      return Array.isArray(list) ? list : [];
    } catch (e) {
      return [];
    }
  }

  function setFolded(arr) {
    try {
      localStorage.setItem(FOLD_KEY, JSON.stringify(arr));
    } catch (e) {
      /* 隐私模式忽略 */
    }
  }

  function foldBoard(section, folded) {
    section.classList.toggle('folded', folded);
  }

  function toggleFold(section) {
    const folded = !section.classList.contains('folded');
    foldBoard(section, folded);
    const id = section.dataset.cat;
    const arr = getFolded().filter((x) => x !== id);
    if (folded) arr.push(id);
    setFolded(arr);
    updateFoldAllBtn();
  }

  function updateFoldAllBtn() {
    const btn = el('btn-fold-all');
    if (!btn) return;
    const anyOpen = !!document.querySelector('#launcher-cards .lc-board:not(.folded)');
    btn.textContent = anyOpen ? '全部收起' : '全部展开';
  }

  function foldAll() {
    const box = el('launcher-cards');
    if (!box) return;
    const sections = Array.from(box.querySelectorAll('.lc-board'));
    const anyOpen = sections.some((s) => !s.classList.contains('folded'));
    sections.forEach((s) => foldBoard(s, anyOpen));
    setFolded(anyOpen ? sections.map((s) => s.dataset.cat) : []);
    updateFoldAllBtn();
  }

  /* ---------------------------------------------------------------- 渲染 */

  function renderCounts() {
    const count = el('launcher-count');
    if (count) count.textContent = `应用库 ${apps.length} 个应用 · ${cats.length} 个分类`;
    const appCount = el('launcher-app-count');
    if (appCount) appCount.textContent = String(apps.length);
    const catCount = el('launcher-cat-count');
    if (catCount) catCount.textContent = String(cats.length);
  }

  function tileIcon(app) {
    const value = String(app.icon || '');
    if (value.startsWith('data:')) {
      return `<img src="${esc(value)}" alt="">`;
    }
    if (value && ICONS[value]) return icon(value, 26);
    return icon(TYPE_ICONS[app.type] || 'file-text', 26);
  }

  function tileHtml(app) {
    const label = app.label || app.value;
    return `
      <div class="app-tile" data-id="${esc(app.id)}">
        <div class="app-tile-box">
          <button type="button" class="app-tile-launch" title="点击启动：${esc(app.value)}">${tileIcon(app)}</button>
        </div>
        <span class="app-tile-tools">
          <button type="button" class="app-tile-tool" data-edit title="编辑应用">✎</button>
          <button type="button" class="app-tile-tool" data-del title="从应用库删除">✕</button>
        </span>
        <div class="app-tile-name" title="${esc(label)}">${esc(label)}</div>
      </div>`;
  }

  function boardHtml(id, name, list) {
    return `
      <section class="card lc-board" data-cat="${esc(id)}">
        <div class="lc-board-head" title="点击展开 / 收起">
          <h3>${esc(name)}<span class="lc-board-count">${list.length}</span></h3>
          <span class="lc-chevron">${icon('chevron', 14)}</span>
        </div>
        <div class="lc-apps">${list.length
          ? list.map(tileHtml).join('')
          : '<span class="lc-empty-tip">该分类暂无应用，新增应用时选择此分类即可归入</span>'}</div>
      </section>`;
  }

  function emptyStateHtml() {
    return `
      <div class="launcher-empty">
        <div class="launcher-empty-ico">${icon('zap', 34)}</div>
        <p>还没有应用和分类</p>
        <p class="muted-line">先点「＋ 新增应用」把常用应用、网址或文件夹加进来；再到「管理分类与启动器」新建分类板块。</p>
      </div>`;
  }

  function renderBoards() {
    const box = el('launcher-cards');
    if (!box) return;
    if (!cats.length && !apps.length) {
      box.innerHTML = emptyStateHtml();
      updateFoldAllBtn();
      return;
    }
    const known = new Set(cats.map((c) => c.id));
    let html = cats.map((c) => boardHtml(c.id, c.name, apps.filter((a) => (a.cat || '') === c.id))).join('');
    const loose = apps.filter((a) => !a.cat || !known.has(a.cat));
    if (loose.length) html += boardHtml('__none', '未分类', loose);
    box.innerHTML = html;
    const folded = getFolded();
    box.querySelectorAll('.lc-board').forEach((section) => {
      if (folded.includes(section.dataset.cat)) foldBoard(section, true);
    });
    updateFoldAllBtn();
  }

  async function loadBoard() {
    if (loading) return;
    loading = true;
    try {
      const r = await api('/api/launchers');
      cats = Array.isArray(r.cats) ? r.cats : [];
      apps = Array.isArray(r.apps) ? r.apps : [];
      items = Array.isArray(r.list) ? r.list : [];
      renderBoards();
      renderCounts();
    } catch (e) {
      const box = el('launcher-cards');
      if (box) {
        box.innerHTML = `<div class="launcher-empty"><p>启动器暂时无法读取</p><p class="muted-line">${esc(e.message || '请稍后重试')}</p></div>`;
      }
    } finally {
      loading = false;
    }
  }

  /* ---------------------------------------------------------------- 新增 / 编辑应用弹窗 */

  function fillCatSelect(selected) {
    const sel = el('na-cat');
    if (!sel) return;
    sel.innerHTML = '<option value="">未分类</option>'
      + cats.map((c) => `<option value="${esc(c.id)}" ${c.id === selected ? 'selected' : ''}>${esc(c.name)}</option>`).join('');
  }

  function fillBuiltinIcons() {
    const sel = el('na-icon-builtin');
    if (!sel) return;
    sel.innerHTML = '<option value="">按类型自动</option>'
      + Object.keys(ICONS).map((n) => `<option value="${esc(n)}">${esc(n)}</option>`).join('');
  }

  function setNaIcon(ref, dataUrl) {
    /* ref = 存进应用的图标标识（内置名 / 图标库引用名 / dataURL）；dataUrl 仅用于预览 */
    naIcon = ref || '';
    const preview = el('na-icon-preview');
    const builtin = el('na-icon-builtin');
    if (builtin) builtin.value = naIcon && ICONS[naIcon] ? naIcon : '';
    if (!preview) return;
    const shown = dataUrl || '';
    if (shown) {
      preview.innerHTML = `<img class="app-icon-thumb" src="${esc(shown)}" alt="">`;
    } else if (naIcon && ICONS[naIcon]) {
      preview.innerHTML = icon(naIcon, 20);
    } else if (naIcon && naIcon.startsWith('data:')) {
      preview.innerHTML = `<img class="app-icon-thumb" src="${esc(naIcon)}" alt="">`;
    } else {
      preview.innerHTML = '<span class="app-icon-auto">自动</span>';
    }
  }

  function openAppModal(app) {
    editingId = app ? app.id : null;
    el('modal-title').textContent = app ? '编辑应用' : '新增应用';
    el('na-type').value = app ? (app.type || 'url') : 'url';
    el('na-value').value = app ? (app.value || '') : '';
    el('na-label').value = app ? (app.label || '') : '';
    fillCatSelect(app ? (app.cat || '') : '');
    const ref = app ? (app.icon_ref || app.icon || '') : '';
    const dataUrl = ref.startsWith('data:') ? ref : (app && String(app.icon || '').startsWith('data:') ? app.icon : '');
    setNaIcon(ref, dataUrl);
    const saveBtn = el('btn-modal-save');
    if (saveBtn) saveBtn.textContent = app ? '保存修改' : '加入应用库';
    el('app-modal').hidden = false;
    if (!app) el('na-value').focus();
  }

  function closeAppModal() {
    const modal = el('app-modal');
    if (modal) modal.hidden = true;
  }

  /* 图标压缩：位图居中裁方 → 128×128 PNG dataURL（SVG 不走此路径，保留矢量原样） */
  function compressIconToSquare(dataUrl, size) {
    const target = size || 128;
    return new Promise((resolve) => {
      const img = new Image();
      img.onload = () => {
        const canvas = document.createElement('canvas');
        canvas.width = canvas.height = target;
        const ctx = canvas.getContext('2d');
        const side = Math.min(img.width, img.height);
        ctx.drawImage(img, (img.width - side) / 2, (img.height - side) / 2, side, side, 0, 0, target, target);
        resolve(canvas.toDataURL('image/png'));
      };
      img.onerror = () => resolve(dataUrl);
      img.src = dataUrl;
    });
  }

  async function fetchNaIcon() {
    const url = el('na-value').value.trim();
    if (!url) {
      toast('先填链接再抓取站点图标');
      return;
    }
    const btn = el('btn-na-fetch');
    btn.disabled = true;
    btn.textContent = '抓取中…';
    try {
      const r = await api('/api/launcher-apps/fetch-icon', { method: 'POST', body: JSON.stringify({ url }) });
      if (r && r.icon) {
        setNaIcon(r.name || r.icon, r.icon);
        toast('已抓取站点图标');
      }
    } catch (e) {
      toast(e.message || '抓取失败，可手动上传图标');
    } finally {
      btn.disabled = false;
      btn.textContent = '抓取站点图标';
    }
  }

  async function saveApp() {
    const data = {
      type: el('na-type').value,
      value: el('na-value').value.trim(),
      label: el('na-label').value.trim(),
      cat: el('na-cat').value,
      icon: naIcon,
    };
    if (!data.value) {
      toast('请填写应用名、链接或路径');
      return;
    }
    const btn = el('btn-modal-save');
    btn.disabled = true;
    try {
      const r = editingId
        ? await api(`/api/launcher-apps/${encodeURIComponent(editingId)}`, { method: 'PUT', body: JSON.stringify(data) })
        : await api('/api/launcher-apps', { method: 'POST', body: JSON.stringify(data) });
      closeAppModal();
      await loadBoard();
      toast(editingId ? '已更新' : `「${(r.app && (r.app.label || r.app.value)) || data.value}」已加入应用库`);
    } catch (e) {
      toast(e.message || '保存失败');
    } finally {
      btn.disabled = false;
    }
  }

  async function deleteApp(id) {
    const app = apps.find((x) => x.id === id);
    if (!app) return;
    if (!window.confirm(`从应用库删除「${app.label || app.value}」？启动器组里的引用会一并移除。`)) return;
    try {
      await api(`/api/launcher-apps/${encodeURIComponent(id)}`, { method: 'DELETE' });
      await loadBoard();
      toast('已删除');
    } catch (e) {
      toast(e.message || '删除失败');
    }
  }

  /* ---------------------------------------------------------------- 启动 */

  async function launchAppById(id) {
    try {
      const r = await api(`/api/launcher-apps/${encodeURIComponent(id)}/launch`, { method: 'POST', body: '{}' });
      toast(r.message || (r.launched ? '已启动' : '启动失败'));
    } catch (e) {
      toast(e.message || '启动失败');
    }
  }

  async function launchGroupById(id) {
    try {
      const r = await api(`/api/launchers/${encodeURIComponent(id)}/launch`, { method: 'POST', body: '{}' });
      const results = r.results || [];
      const failed = results.filter((x) => !x.ok);
      if (!failed.length) {
        toast(results.length ? `已启动全部 ${results.length} 个应用` : '该启动器组暂无应用');
      } else {
        toast(failed[0].message || '部分应用启动失败');
      }
    } catch (e) {
      toast(e.message || '启动失败');
    }
  }

  /* ---------------------------------------------------------------- 管理分类与启动器组 */

  function genId() {
    const alphabet = '0123456789abcdef';
    let id = '';
    do {
      id = '';
      for (let i = 0; i < 16; i += 1) id += alphabet[Math.floor(Math.random() * 16)];
    } while (document.querySelector(`#manage-modal [data-cat-id="${id}"], #manage-modal [data-item-id="${id}"]`));
    return id;
  }

  function appChecksHtml(selectedIds) {
    if (!apps.length) {
      return '<p class="muted-line">应用库为空，先在启动器页「＋ 新增应用」加入应用。</p>';
    }
    const chosen = new Set(selectedIds || []);
    return `<div class="manage-checks">${apps.map((a) => `
      <label class="manage-check">
        <input type="checkbox" data-ref="${esc(a.id)}" ${chosen.has(a.id) ? 'checked' : ''}>
        <span>${esc(a.label || a.value)}</span>
      </label>`).join('')}</div>`;
  }

  function catRowHtml(cat, selectedIds) {
    const id = cat.id || genId();
    const ids = selectedIds || [];
    return `
      <div class="manage-row" data-cat-id="${esc(id)}" data-apps="${esc(ids.join(','))}">
        <div class="manage-row-head">
          <input type="text" class="input" data-field="name" value="${esc(cat.name || '')}" placeholder="分类名称，如 AI / 邮箱 / 后台" maxlength="40">
          <button type="button" class="btn btn-ghost btn-xs" data-row-del title="删除该分类（应用回落未分类）">删除</button>
        </div>
        <div class="manage-row-sub">包含应用（一个应用只能属于一个分类）</div>
        ${appChecksHtml(ids)}
      </div>`;
  }

  function itemRowHtml(item) {
    const id = item.id || genId();
    const ids = item.app_ids || [];
    const saved = items.some((x) => x.id === id);
    return `
      <div class="manage-row" data-item-id="${esc(id)}" data-apps="${esc(ids.join(','))}" data-saved="${saved ? '1' : '0'}">
        <div class="manage-row-head">
          <input type="text" class="input" data-field="name" value="${esc(item.name || '')}" placeholder="启动器组名称，如 开始写作" maxlength="50">
          <button type="button" class="btn btn-ghost btn-xs" data-group-launch title="启动该组全部应用" ${saved && ids.length ? '' : 'disabled'}>▶ 启动</button>
          <button type="button" class="btn btn-ghost btn-xs" data-row-del title="删除该启动器组（应用保留）">删除</button>
        </div>
        <div class="manage-row-sub">包含应用（一键启动整组）</div>
        ${appChecksHtml(ids)}
      </div>`;
  }

  function openManageModal() {
    const catsBox = el('manage-cats');
    const itemsBox = el('manage-items');
    if (!catsBox || !itemsBox) return;
    catsBox.innerHTML = cats.length
      ? cats.map((c) => catRowHtml(c, apps.filter((a) => a.cat === c.id).map((a) => a.id))).join('')
      : '<p class="muted-line" id="manage-cats-empty">还没有分类，点下方「＋ 添加分类」新建一个板块。</p>';
    itemsBox.innerHTML = items.length
      ? items.map(itemRowHtml).join('')
      : '<p class="muted-line" id="manage-items-empty">还没有启动器组，可把多个应用组成一键启动的工作流。</p>';
    el('manage-modal').hidden = false;
    el('manage-tip').textContent = '';
  }

  function closeManageModal() {
    const modal = el('manage-modal');
    if (modal) modal.hidden = true;
  }

  function syncRowApps(block) {
    const ids = Array.from(block.querySelectorAll('input[data-ref]:checked')).map((cb) => cb.dataset.ref);
    block.dataset.apps = ids.join(',');
    if (block.dataset.itemId) {
      const launchBtn = block.querySelector('[data-group-launch]');
      if (launchBtn) launchBtn.disabled = block.dataset.saved !== '1' || !ids.length;
    }
  }

  function collectManage() {
    const catRows = Array.from(document.querySelectorAll('#manage-cats .manage-row[data-cat-id]'));
    const itemRows = Array.from(document.querySelectorAll('#manage-items .manage-row[data-item-id]'));
    const outCats = [];
    for (const row of catRows) {
      const name = row.querySelector('[data-field="name"]').value.trim();
      if (!name) throw new Error('分类名称不能为空');
      outCats.push({
        id: row.dataset.catId,
        name,
        app_ids: (row.dataset.apps || '').split(',').filter(Boolean),
      });
    }
    const outItems = [];
    for (const row of itemRows) {
      const name = row.querySelector('[data-field="name"]').value.trim();
      if (!name) throw new Error('启动器组名称不能为空');
      const appIds = (row.dataset.apps || '').split(',').filter(Boolean);
      if (!appIds.length) throw new Error(`启动器「${name}」至少选择一个应用`);
      const prev = items.find((x) => x.id === row.dataset.itemId);
      outItems.push({
        id: row.dataset.itemId,
        name,
        app_ids: appIds,
        linked_project: prev ? (prev.linked_project || '') : '',
      });
    }
    return { cats: outCats, items: outItems };
  }

  async function saveManage() {
    let payload;
    try {
      payload = collectManage();
    } catch (e) {
      el('manage-tip').textContent = e.message;
      return;
    }
    const btn = el('btn-manage-save');
    btn.disabled = true;
    try {
      const r = await api('/api/launchers', { method: 'PUT', body: JSON.stringify(payload) });
      cats = Array.isArray(r.cats) ? r.cats : cats;
      apps = Array.isArray(r.apps) ? r.apps : apps;
      items = Array.isArray(r.list) ? r.list : items;
      closeManageModal();
      renderBoards();
      renderCounts();
      toast('已保存');
    } catch (e) {
      el('manage-tip').textContent = e.message || '保存失败';
    } finally {
      btn.disabled = false;
    }
  }

  /* ---------------------------------------------------------------- 事件委托 */

  function bindEvents() {
    const root = document.querySelector('.view[data-page="launcher"]');
    if (root) {
      root.addEventListener('click', (ev) => {
        const t = ev.target;
        if (t.closest('#btn-new-app')) {
          openAppModal(null);
          return;
        }
        if (t.closest('#btn-fold-all')) {
          foldAll();
          return;
        }
        if (t.closest('#btn-manage-launcher')) {
          openManageModal();
          return;
        }
        const boardEl = t.closest('.lc-board');
        if (boardEl && !t.closest('.app-tile') && !t.closest('.lc-apps')) {
          toggleFold(boardEl);
          return;
        }
        const toolBtn = t.closest('.app-tile-tool');
        if (toolBtn) {
          const tile = toolBtn.closest('.app-tile');
          const id = tile ? tile.dataset.id : '';
          if (toolBtn.dataset.edit !== undefined) {
            const app = apps.find((x) => x.id === id);
            if (app) openAppModal(app);
          } else if (id) {
            deleteApp(id);
          }
          return;
        }
        const launchBtn = t.closest('.app-tile-launch');
        if (launchBtn) {
          const tile = launchBtn.closest('.app-tile');
          if (tile && tile.dataset.id) launchAppById(tile.dataset.id);
        }
      });
    }

    // —— 应用弹窗
    const appModal = el('app-modal');
    if (appModal) {
      appModal.addEventListener('click', (ev) => {
        const t = ev.target;
        if (t === appModal) {
          closeAppModal();
          return;
        }
        if (t.closest('#modal-close') || t.closest('#btn-modal-cancel')) {
          closeAppModal();
          return;
        }
        if (t.closest('#btn-na-fetch')) {
          fetchNaIcon();
          return;
        }
        if (t.closest('#btn-na-upload')) {
          el('na-icon-file').click();
          return;
        }
        // 预览块点击 = 清除自定义图标、恢复「按类型自动」
        if (t.closest('#na-icon-preview')) setNaIcon('');
        if (t.closest('#btn-modal-save')) saveApp();
      });
      appModal.addEventListener('change', (ev) => {
        const t = ev.target;
        if (t.id === 'na-icon-builtin') {
          setNaIcon(t.value);
          return;
        }
        if (t.id !== 'na-icon-file') return;
        const file = t.files && t.files[0];
        t.value = '';
        if (!file) return;
        if (file.size > MAX_ICON_FILE_BYTES) {
          toast('图标文件过大（≤200KB）');
          return;
        }
        const reader = new FileReader();
        reader.onload = async () => {
          const dataUrl = String(reader.result || '');
          if (/^data:image\/(png|jpe?g)/.test(dataUrl)) {
            const squared = await compressIconToSquare(dataUrl, 128);
            setNaIcon(squared, squared);
          } else if (/^data:image\/svg\+xml/.test(dataUrl)) {
            setNaIcon(dataUrl, dataUrl);
          } else {
            toast('仅支持 SVG / PNG / JPG');
          }
        };
        reader.onerror = () => toast('读取失败');
        reader.readAsDataURL(file);
      });
    }

    // —— 管理弹窗
    const manageModal = el('manage-modal');
    if (manageModal) {
      manageModal.addEventListener('click', (ev) => {
        const t = ev.target;
        if (t === manageModal) {
          closeManageModal();
          return;
        }
        if (t.closest('#btn-manage-close') || t.closest('#btn-manage-cancel')) {
          closeManageModal();
          return;
        }
        if (t.closest('#btn-manage-save')) {
          saveManage();
          return;
        }
        if (t.closest('#sc-lc-addcat')) {
          const empty = el('manage-cats-empty');
          if (empty) empty.remove();
          el('manage-cats').insertAdjacentHTML('beforeend', catRowHtml({ id: genId(), name: '' }, []));
          const rows = el('manage-cats').querySelectorAll('.manage-row');
          const last = rows[rows.length - 1];
          if (last) last.querySelector('[data-field="name"]').focus();
          return;
        }
        if (t.closest('#sc-lc-additem')) {
          const empty = el('manage-items-empty');
          if (empty) empty.remove();
          el('manage-items').insertAdjacentHTML('beforeend', itemRowHtml({ id: genId(), name: '', app_ids: [] }));
          const rows = el('manage-items').querySelectorAll('.manage-row');
          const last = rows[rows.length - 1];
          if (last) last.querySelector('[data-field="name"]').focus();
          return;
        }
        const delBtn = t.closest('[data-row-del]');
        if (delBtn) {
          const row = delBtn.closest('.manage-row');
          if (row) row.remove();
          return;
        }
        const launchBtn = t.closest('[data-group-launch]');
        if (launchBtn) {
          const row = launchBtn.closest('.manage-row');
          if (row && row.dataset.saved === '1') launchGroupById(row.dataset.itemId);
        }
      });
      manageModal.addEventListener('change', (ev) => {
        const t = ev.target;
        if (!t.matches('input[data-ref]')) return;
        const row = t.closest('.manage-row');
        if (!row) return;
        // 分类：单归属 —— 勾进一个分类自动从其他分类移除
        if (row.dataset.catId && t.checked) {
          const appId = t.dataset.ref;
          manageModal.querySelectorAll('.manage-row[data-cat-id]').forEach((other) => {
            if (other === row) return;
            const box = other.querySelector(`input[data-ref="${appId}"]`);
            if (box && box.checked) {
              box.checked = false;
              syncRowApps(other);
            }
          });
        }
        syncRowApps(row);
      });
    }

    document.addEventListener('viewchange', (ev) => {
      if (ev.detail && ev.detail.view === 'launcher') {
        fillBuiltinIcons();
        loadBoard();
      }
    });
  }

  function init() {
    if (!el('launcher-cards')) return;
    fillBuiltinIcons();
    bindEvents();
  }

  document.addEventListener('DOMContentLoaded', init);
})();
