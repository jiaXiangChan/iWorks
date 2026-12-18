/* 功能：启动器页面控制器
   实现：沿用原项目 page + views + controllers 分层：页面骨架与动态模板取 WayneView.use('launcher')，
        接口走 LauncherAPI（返回 { ok, ... }）；事件在 #page-root 上委托，主题切换重挂骨架后仍有效。
        - 应用按分类分板块展示，板块可展开 / 收起，折叠状态记在 localStorage；
        - 磁贴点击 = 单应用启动，hover 出现编辑 / 删除；
        - 「管理分类与启动器」弹窗：分类标签（应用单归属）+ 启动器组（一键启动工作流）。
   注意：弹窗位于 #page-root 内，主题切换重挂后被清空，需同步清理编辑态。
   创建日期：2026-12-17
   修改内容：从旧 SPA 单页迁移为独立页面控制器，改用 { ok } 接口约定与视图组件模板。 */
(function () {
  'use strict';

  const FOLD_KEY = 'iworks-lc-folded';
  const MAX_ICON_FILE_BYTES = 200 * 1024;

  const V = () => WayneView.use('launcher');
  const esc = (s) => escapeHtml(s);

  let cats = []; // 分类标签 [{id, name}]
  let apps = []; // 应用池
  let items = []; // 启动器组
  let editingId = null; // null = 新增应用
  let naIcon = ''; // 弹窗图标值（dataURL / 图标库引用名 / 内置名）
  let loading = false;

  function el(id) {
    return document.getElementById(id);
  }

  function isIconName(name) {
    return !!(name && Array.isArray(WayneView.iconNames) && WayneView.iconNames.includes(name));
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
  }

  function renderBoards() {
    const box = el('launcher-cards');
    if (!box) return;
    box.innerHTML = V().c.boards(cats, apps);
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
      const r = await LauncherAPI.list();
      if (!r.ok) throw new Error(r.error || '请稍后重试');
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

  function setNaIcon(ref, dataUrl) {
    /* ref = 存进应用的图标标识（内置名 / 图标库引用名 / dataURL）；dataUrl 仅用于预览 */
    naIcon = ref || '';
    const preview = el('na-icon-preview');
    const builtin = el('na-icon-builtin');
    if (builtin) builtin.value = isIconName(naIcon) ? naIcon : '';
    if (!preview) return;
    const shown = dataUrl || '';
    if (shown) {
      preview.innerHTML = `<img class="app-icon-thumb" src="${esc(shown)}" alt="">`;
    } else if (isIconName(naIcon)) {
      preview.innerHTML = WayneView.icon(naIcon, 20);
    } else if (naIcon.startsWith('data:')) {
      preview.innerHTML = `<img class="app-icon-thumb" src="${esc(naIcon)}" alt="">`;
    } else {
      preview.innerHTML = '<span class="app-icon-auto">自动</span>';
    }
  }

  function openAppModal(app) {
    editingId = app ? app.id : null;
    const title = el('modal-title');
    if (title) title.textContent = app ? '编辑应用' : '新增应用';
    const typeSel = el('na-type');
    if (typeSel) typeSel.value = app ? (app.type || 'url') : 'url';
    const valueInput = el('na-value');
    if (valueInput) valueInput.value = app ? (app.value || '') : '';
    const labelInput = el('na-label');
    if (labelInput) labelInput.value = app ? (app.label || '') : '';
    fillCatSelect(app ? (app.cat || '') : '');
    const ref = app ? (app.icon_ref || app.icon || '') : '';
    const dataUrl = ref.startsWith('data:') ? ref : (app && String(app.icon || '').startsWith('data:') ? app.icon : '');
    setNaIcon(ref, dataUrl);
    const saveBtn = el('btn-modal-save');
    if (saveBtn) saveBtn.textContent = app ? '保存修改' : '加入应用库';
    const modal = el('app-modal');
    if (modal) modal.hidden = false;
    if (!app && valueInput) valueInput.focus();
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
    const valueInput = el('na-value');
    const url = valueInput ? valueInput.value.trim() : '';
    if (!url) {
      toast('先填链接再抓取站点图标');
      return;
    }
    const btn = el('btn-na-fetch');
    if (btn) {
      btn.disabled = true;
      btn.textContent = '抓取中…';
    }
    try {
      const r = await LauncherAPI.fetchIcon(url);
      if (!r.ok) {
        toast(r.error || '抓取失败，可手动上传图标');
        return;
      }
      if (r.icon) {
        setNaIcon(r.name || r.icon, r.icon);
        toast('已抓取站点图标');
      }
    } catch (e) {
      toast(e.message || '抓取失败，可手动上传图标');
    } finally {
      if (btn) {
        btn.disabled = false;
        btn.textContent = '抓取站点图标';
      }
    }
  }

  async function saveApp() {
    const data = {
      type: (el('na-type') || {}).value || 'url',
      value: ((el('na-value') || {}).value || '').trim(),
      label: ((el('na-label') || {}).value || '').trim(),
      cat: (el('na-cat') || {}).value || '',
      icon: naIcon,
    };
    if (!data.value) {
      toast('请填写应用名、链接或路径');
      return;
    }
    const btn = el('btn-modal-save');
    if (btn) btn.disabled = true;
    const wasEdit = !!editingId;
    const id = editingId;
    try {
      const r = wasEdit
        ? await LauncherAPI.update(id, data)
        : await LauncherAPI.create(data);
      if (!r.ok) {
        toast(r.error || '保存失败');
        return;
      }
      closeAppModal();
      await loadBoard();
      const name = (r.app && (r.app.label || r.app.value)) || data.value;
      toast(wasEdit ? '已更新' : `「${name}」已加入应用库`);
    } catch (e) {
      toast(e.message || '保存失败');
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  async function deleteApp(id) {
    const app = apps.find((x) => x.id === id);
    if (!app) return;
    if (!window.confirm(`从应用库删除「${app.label || app.value}」？启动器组里的引用会一并移除。`)) return;
    try {
      const r = await LauncherAPI.remove(id);
      if (!r.ok) {
        toast(r.error || '删除失败');
        return;
      }
      await loadBoard();
      toast('已删除');
    } catch (e) {
      toast(e.message || '删除失败');
    }
  }

  /* ---------------------------------------------------------------- 启动 */

  async function launchAppById(id) {
    try {
      const r = await LauncherAPI.launchApp(id);
      if (!r.ok) {
        toast(r.error || '启动失败');
        return;
      }
      toast(r.message || (r.launched ? '已启动' : '启动失败'));
    } catch (e) {
      toast(e.message || '启动失败');
    }
  }

  async function launchGroupById(id) {
    try {
      const r = await LauncherAPI.launch(id);
      if (!r.ok) {
        toast(r.error || '启动失败');
        return;
      }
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

  function openManageModal() {
    const catsBox = el('manage-cats');
    const itemsBox = el('manage-items');
    if (!catsBox || !itemsBox) return;
    catsBox.innerHTML = cats.length
      ? cats.map((c) => V().c.catRow(
        c,
        apps,
        apps.filter((a) => a.cat === c.id).map((a) => a.id),
      )).join('')
      : '<p class="muted-line" id="manage-cats-empty">还没有分类，点下方「＋ 添加分类」新建一个板块。</p>';
    itemsBox.innerHTML = items.length
      ? items.map((item) => V().c.itemRow(item, apps, items.some((x) => x.id === item.id))).join('')
      : '<p class="muted-line" id="manage-items-empty">还没有启动器组，可把多个应用组成一键启动的工作流。</p>';
    const modal = el('manage-modal');
    if (modal) modal.hidden = false;
    const tip = el('manage-tip');
    if (tip) tip.textContent = '';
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
      const tip = el('manage-tip');
      if (tip) tip.textContent = e.message;
      return;
    }
    const btn = el('btn-manage-save');
    if (btn) btn.disabled = true;
    try {
      const r = await LauncherAPI.bulkSave(payload);
      if (!r.ok) {
        const tip = el('manage-tip');
        if (tip) tip.textContent = r.error || '保存失败';
        return;
      }
      cats = Array.isArray(r.cats) ? r.cats : cats;
      apps = Array.isArray(r.apps) ? r.apps : apps;
      items = Array.isArray(r.list) ? r.list : items;
      closeManageModal();
      renderBoards();
      renderCounts();
      toast('已保存');
    } catch (e) {
      const tip = el('manage-tip');
      if (tip) tip.textContent = e.message || '保存失败';
    } finally {
      if (btn) btn.disabled = false;
    }
  }

  /* ---------------------------------------------------------------- 事件委托 */

  function bindEvents(root) {
    root.addEventListener('click', (ev) => {
      const t = ev.target;

      // —— 应用弹窗
      if (t.closest('#app-modal')) {
        const appModal = el('app-modal');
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
          const fileInput = el('na-icon-file');
          if (fileInput) fileInput.click();
          return;
        }
        // 预览块点击 = 清除自定义图标、恢复「按类型自动」
        if (t.closest('#na-icon-preview')) setNaIcon('');
        if (t.closest('#btn-modal-save')) saveApp();
        return;
      }

      // —— 管理弹窗
      if (t.closest('#manage-modal')) {
        const manageModal = el('manage-modal');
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
          el('manage-cats').insertAdjacentHTML('beforeend', V().c.catRow({ id: genId(), name: '' }, apps, []));
          const rows = el('manage-cats').querySelectorAll('.manage-row');
          const last = rows[rows.length - 1];
          if (last) last.querySelector('[data-field="name"]').focus();
          return;
        }
        if (t.closest('#sc-lc-additem')) {
          const empty = el('manage-items-empty');
          if (empty) empty.remove();
          el('manage-items').insertAdjacentHTML('beforeend', V().c.itemRow({ id: genId(), name: '', app_ids: [] }, apps, false));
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
        const groupLaunchBtn = t.closest('[data-group-launch]');
        if (groupLaunchBtn) {
          const row = groupLaunchBtn.closest('.manage-row');
          if (row && row.dataset.saved === '1') launchGroupById(row.dataset.itemId);
        }
        return;
      }

      // —— 主页面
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

    root.addEventListener('change', (ev) => {
      const t = ev.target;
      if (t.id === 'na-icon-builtin') {
        setNaIcon(t.value);
        return;
      }
      if (t.id === 'na-icon-file') {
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
        return;
      }
      if (!t.matches || !t.matches('input[data-ref]')) return;
      const row = t.closest('.manage-row');
      if (!row) return;
      // 分类：单归属 —— 勾进一个分类自动从其他分类移除
      if (row.dataset.catId && t.checked) {
        const appId = t.dataset.ref;
        const manageModal = el('manage-modal');
        if (manageModal) {
          manageModal.querySelectorAll('.manage-row[data-cat-id]').forEach((other) => {
            if (other === row) return;
            const box = other.querySelector(`input[data-ref="${appId}"]`);
            if (box && box.checked) {
              box.checked = false;
              syncRowApps(other);
            }
          });
        }
      }
      syncRowApps(row);
    });

    document.addEventListener('iworks:data-refresh', () => {
      loadBoard();
    });
  }

  function rerender() {
    renderBoards();
    renderCounts();
  }

  function init() {
    if (!document.getElementById('page-root')) return;
    const root = document.getElementById('page-root');
    if (root) bindEvents(root);
    rerender();
    WayneView.onThemeChange(() => {
      editingId = null;
      naIcon = '';
      rerender();
    });
    loadBoard();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
