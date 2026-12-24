/* 功能：数字资产（资产中心）页面控制器
   实现：沿用原项目 page + views + controllers 分层：视图模板取 WayneView.use('assets').c，
        接口走 WayneAPI（返回 { ok, ... }）；事件在 #page-root 上委托，主题切换重挂骨架后仍有效。
        分类统计与分类卡片、文件列表、Markdown 预览、本地备注、在 Obsidian 打开、重新扫描与定时刷新。
        每 15s 轻量轮询统计（首轮扫描未完成时 1.5s），发现索引修订号变化才重拉当前列表。
   注意：主题切换会重挂页面骨架，需把预览正文 / 备注输入值 / 提示文案从 state 回填到新 DOM。
   创建日期：2026-12-17
   修改内容：从旧 SPA 单页迁移为独立页面控制器，改用 { ok } 接口约定与视图组件模板。 */
(function () {
  'use strict';

  const MAX_CAT_CARDS = 7;
  const POLL_IDLE_MS = 15000;
  const POLL_SCANNING_MS = 1500;
  const POLL_ERROR_MS = 5000;

  const V = () => WayneView.use('assets');
  const esc = (s) => escapeHtml(s);

  const state = {
    statsSig: '',
    lastStats: null,
    labels: {},
    currentType: '',
    currentList: [],
    currentAsset: null,
    listReady: false,
    listSeq: 0,
    openSeq: 0,
    pollTimer: null,
    active: false,
    previewOpen: false,
    previewHtml: '',
    pvName: '',
    pvMeta: '',
    noteValue: '',
    noteDisabled: true,
    noteHint: '',
    noteBtnDisabled: false,
    openBtnDisabled: false,
    scanBtnDisabled: false,
    scanText: '',
  };

  function $(selector) {
    return document.querySelector(selector);
  }

  function pad2(value) {
    return String(value).padStart(2, '0');
  }

  function fmtClock(ms) {
    if (!ms) return '—';
    const date = new Date(ms);
    if (Number.isNaN(date.getTime())) return '—';
    const now = new Date();
    if (date.toDateString() === now.toDateString()) {
      return `${pad2(date.getHours())}:${pad2(date.getMinutes())}:${pad2(date.getSeconds())}`;
    }
    const year = date.getFullYear() === now.getFullYear() ? '' : `${date.getFullYear()}-`;
    return `${year}${pad2(date.getMonth() + 1)}-${pad2(date.getDate())} ${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
  }

  /* ---------------------------------------------------------------- 统计 / 分类卡 */

  function vaultReady() {
    const stats = state.lastStats;
    return !!(stats && stats.vault_configured && stats.vault_ready);
  }

  function renderStats() {
    const stats = state.lastStats;
    const total = stats ? stats.total : 0;
    const totalValue = $('#total-value');
    if (totalValue) totalValue.textContent = stats ? String(total) : '—';
    const totalCount = $('#total-count');
    if (totalCount) totalCount.textContent = stats ? String(total) : '—';
    const noteValue = $('#note-value');
    if (noteValue) noteValue.textContent = stats ? String(stats.notes_count || 0) : '—';

    const stateNode = $('#scan-state');
    const dot = $('#scan-dot');
    let stateText;
    if (!stats) stateText = '等待扫描';
    else if (!stats.vault_configured) stateText = '未配置 Vault';
    else if (!stats.vault_ready) stateText = 'Vault 不可读';
    else if (!stats.scanned_at) stateText = '正在扫描…';
    else stateText = `扫描于 ${fmtClock(stats.scanned_at)}`;
    if (state.scanText) stateText = state.scanText;
    if (stateNode) stateNode.textContent = stateText;
    if (dot) {
      dot.classList.toggle('is-idle', !(stats && stats.vault_ready && stats.scanned_at));
      dot.classList.toggle('is-busy', !!(stats && stats.vault_ready && !stats.scanned_at));
    }
    const scanBtn = $('#scan-btn');
    if (scanBtn) scanBtn.disabled = !!state.scanBtnDisabled;
  }

  function renderCatCards() {
    const cardBox = $('#cat-cards');
    if (!cardBox) return;
    const stats = state.lastStats;
    const visible = Object.entries(state.labels)
      .filter(([, label]) => label && !label.hidden)
      .sort((a, b) => (Number(a[1].seq) || 0) - (Number(b[1].seq) || 0))
      .slice(0, MAX_CAT_CARDS);

    const showCards = vaultReady() && visible.length > 0;
    cardBox.hidden = !showCards;
    if (!showCards) {
      cardBox.innerHTML = '';
      const noteCard = $('#note-card');
      if (noteCard) noteCard.classList.remove('active');
      return;
    }

    const total = stats.total || 0;
    cardBox.innerHTML = visible.map(([type, label]) => {
      const count = (stats.by_type && stats.by_type[type]) || 0;
      const rawIcon = typeof label.icon === 'string' ? label.icon : '';
      const isSymbol = rawIcon.startsWith('sf:');
      const iconHtml = (!rawIcon || isSymbol) ? WayneView.typeIcon(type) : esc(rawIcon);
      const iconColor = typeof label.icon_color === 'string' ? label.icon_color : '';
      return V().c.catCard(
        type,
        iconHtml,
        label.name || type,
        count,
        total,
        state.currentType === type,
        iconColor,
      );
    }).join('');
    const noteCard = $('#note-card');
    if (noteCard) noteCard.classList.toggle('active', state.currentType === 'note');
  }

  function renderNotice() {
    const stats = state.lastStats;
    const notice = $('#assets-notice');
    const noticeText = $('#assets-notice-text');
    const browse = $('#browse');
    if (!notice || !noticeText) return;
    let message = '';
    if (stats && !stats.vault_configured) {
      message = '尚未配置 Obsidian Vault。请在桌面端软件的「数据源」中选择 Vault 目录，保存后回到这里查看。';
    } else if (stats && !stats.vault_ready) {
      message = '无法读取 Obsidian Vault 当前路径。请在桌面端软件的「数据源」中检查路径是否有效。';
    }
    notice.hidden = !message;
    noticeText.textContent = message;
    if (browse) browse.hidden = !!message || !stats;
    if (message) {
      collapsePreview();
      renderCatCards();
    }
  }

  /* ---------------------------------------------------------------- 文件列表 */

  function renderFileList() {
    const box = $('#file-list');
    if (!box) return;
    const stats = state.lastStats;

    let emptyText = '';
    if (!stats || !stats.vault_configured) {
      emptyText = '配置 Obsidian Vault 后会自动开始索引';
    } else if (!stats.vault_ready) {
      emptyText = 'Vault 暂时不可读';
    } else if (!state.listReady) {
      emptyText = '正在加载…';
    } else if (!state.currentList.length) {
      if (state.currentType === 'note') emptyText = '还没有为任何文档添加备注';
      else if (!state.currentType && !stats.total) emptyText = 'Vault 中还没有 Markdown 文档';
      else emptyText = '该分类下暂无文档';
    }

    if (emptyText) {
      box.innerHTML = `<div class="empty">${esc(emptyText)}</div>`;
      return;
    }

    box.innerHTML = state.currentList.map((asset) => {
      const active = !!(state.currentAsset && state.currentAsset.id === asset.id);
      return V().c.fileRow(asset, active);
    }).join('');
  }

  async function loadList(type) {
    const seq = ++state.listSeq;
    let data;
    if (type === 'note') {
      data = await WayneAPI.notesList();
    } else {
      data = await WayneAPI.list(type, 1, 200);
    }
    if (seq !== state.listSeq) return;
    if (!data.ok) throw new Error(data.error || '无法加载列表');
    state.currentList = Array.isArray(data.list) ? data.list : [];
    if (type === 'note') {
      state.currentList.forEach((item) => { item.has_note = true; });
    }
    state.listReady = true;
    renderFileList();
    if (state.currentAsset && !state.currentList.some((item) => item.id === state.currentAsset.id)) {
      collapsePreview();
    }
  }

  async function selectType(type) {
    state.currentType = type;
    collapsePreview();
    renderCatCards();
    try {
      await loadList(type);
    } catch (error) {
      state.listReady = true;
      state.currentList = [];
      const box = $('#file-list');
      if (box) box.innerHTML = `<div class="empty">${esc(`无法加载列表：${error.message || '请稍后重试'}`)}</div>`;
    }
  }

  async function refreshStats() {
    const [statsRes, metaRes] = await Promise.all([WayneAPI.stats(), WayneAPI.meta()]);
    if (!statsRes.ok) throw new Error(statsRes.error || '无法读取统计');
    const stats = statsRes;
    const meta = metaRes.ok ? metaRes : {};
    const sig = JSON.stringify([
      stats.rev,
      stats.total,
      stats.by_type,
      stats.notes_count,
      stats.vault_configured,
      stats.vault_ready,
    ]);
    const changed = sig !== state.statsSig;
    state.statsSig = sig;
    state.lastStats = stats;
    state.labels = meta.labels || {};
    renderStats();
    renderNotice();
    renderCatCards();
    return changed;
  }

  /* ---------------------------------------------------------------- 预览 / 备注 */

  function showPreviewNotice(message) {
    const html = `<p class="pv-placeholder">${esc(message)}</p>`;
    state.previewHtml = html;
    const body = $('#pv-body');
    if (body) body.innerHTML = html;
  }

  function applyPreviewDom() {
    if (!state.previewOpen || !state.currentAsset) return;
    const preview = $('#preview');
    if (preview) preview.hidden = false;
    const nameNode = $('#pv-name');
    if (nameNode) nameNode.textContent = state.pvName;
    const metaNode = $('#pv-meta');
    if (metaNode) metaNode.textContent = state.pvMeta;
    const body = $('#pv-body');
    if (body) body.innerHTML = state.previewHtml;
    const hint = $('#note-hint');
    if (hint) hint.textContent = state.noteHint;
    const input = $('#note-input');
    if (input) {
      input.value = state.noteValue;
      input.disabled = state.noteDisabled;
    }
    const noteBtn = $('#btn-note');
    if (noteBtn) noteBtn.disabled = state.noteBtnDisabled;
    const openBtn = $('#btn-open');
    if (openBtn) openBtn.disabled = state.openBtnDisabled;
  }

  function collapsePreview() {
    state.currentAsset = null;
    state.previewOpen = false;
    state.previewHtml = '';
    state.pvName = '';
    state.pvMeta = '';
    state.noteValue = '';
    state.noteDisabled = true;
    state.noteHint = '';
    state.openSeq += 1;
    const preview = $('#preview');
    if (preview) preview.hidden = true;
    const body = $('#pv-body');
    if (body) body.innerHTML = '';
    const hint = $('#note-hint');
    if (hint) hint.textContent = '';
    const input = $('#note-input');
    if (input) {
      input.value = '';
      input.disabled = true;
    }
    renderFileList();
  }

  async function openFile(asset) {
    const seq = ++state.openSeq;
    state.currentAsset = asset;
    state.previewOpen = true;
    state.pvName = asset.name;
    const folder = String(asset.path || '').split('/').slice(0, -1).join('/');
    state.pvMeta = `${folder || 'Vault 根目录'} · ${fmtTime(asset.mtime)}`;
    state.noteValue = '';
    state.noteDisabled = true;
    state.noteHint = '';
    renderFileList();

    const preview = $('#preview');
    if (preview) preview.hidden = false;
    const nameNode = $('#pv-name');
    if (nameNode) nameNode.textContent = state.pvName;
    const metaNode = $('#pv-meta');
    if (metaNode) metaNode.textContent = state.pvMeta;
    const hint = $('#note-hint');
    if (hint) hint.textContent = '';
    const noteInput = $('#note-input');
    if (noteInput) {
      noteInput.value = '';
      noteInput.disabled = true;
    }
    showPreviewNotice('加载中…');

    try {
      const content = await WayneAPI.content(asset.id);
      if (seq !== state.openSeq) return;
      if (!content.ok) {
        showPreviewNotice(content.error || '无法预览该文档');
        state.noteDisabled = false;
        if (noteInput) noteInput.disabled = false;
        return;
      }
      const raw = typeof content.content === 'string' ? content.content : '';
      const markdown = raw.replace(/^---\s*\n[\s\S]*?\n---\s*\n?/, '');
      let html;
      if (markdown) {
        if (window.marked && window.DOMPurify) {
          html = sanitizedHtml(window.marked.parse(markdown, { breaks: true, gfm: true }));
        } else {
          html = `<pre class="pv-plain">${esc(markdown)}</pre>`;
        }
      } else if (raw) {
        html = '<p class="pv-placeholder">（无正文，仅 frontmatter）</p>';
      } else {
        html = `<p class="pv-placeholder">${esc(content.note || '（空白文档）')}</p>`;
      }
      state.previewHtml = html;
      const body = $('#pv-body');
      if (body) body.innerHTML = html;

      const note = await WayneAPI.noteGet(asset.id);
      if (seq !== state.openSeq) return;
      state.noteValue = note.ok ? (note.content || '') : '';
      state.noteDisabled = false;
      const input = $('#note-input');
      if (input) {
        input.value = state.noteValue;
        input.disabled = false;
      }
    } catch (error) {
      if (seq !== state.openSeq) return;
      showPreviewNotice(error.message || '无法预览该文档');
      state.noteDisabled = false;
      if (noteInput) noteInput.disabled = false;
    }
  }

  async function saveNote() {
    const asset = state.currentAsset;
    if (!asset) return;
    const button = $('#btn-note');
    const hint = $('#note-hint');
    const input = $('#note-input');
    if (!input) return;
    state.noteBtnDisabled = true;
    if (button) button.disabled = true;
    state.noteHint = '保存中…';
    if (hint) hint.textContent = state.noteHint;
    try {
      const result = await WayneAPI.notePut(asset.id, input.value);
      if (!result.ok) {
        state.noteHint = result.error || '保存失败';
      } else {
        state.noteHint = result.deleted ? '已清空备注' : '已保存';
        state.noteValue = result.deleted ? '' : input.value;
        if (result.deleted) input.value = '';
        await refreshStats();
        await loadList(state.currentType);
      }
      if (hint) hint.textContent = state.noteHint;
    } catch (error) {
      state.noteHint = error.message || '保存失败';
      if (hint) hint.textContent = state.noteHint;
    } finally {
      state.noteBtnDisabled = false;
      if (button) button.disabled = false;
    }
  }

  async function openCurrentInObsidian() {
    const asset = state.currentAsset;
    if (!asset) return;
    const button = $('#btn-open');
    const hint = $('#note-hint');
    state.openBtnDisabled = true;
    if (button) button.disabled = true;
    state.noteHint = '正在唤起 Obsidian…';
    if (hint) hint.textContent = state.noteHint;
    try {
      const r = await WayneAPI.open(asset.id);
      state.noteHint = r.ok ? '已在 Obsidian 中打开' : (r.error || '打开失败');
    } catch (error) {
      state.noteHint = error.message || '打开失败';
    } finally {
      if (hint) hint.textContent = state.noteHint;
      state.openBtnDisabled = false;
      if (button) button.disabled = false;
    }
  }

  async function rescan() {
    const button = $('#scan-btn');
    const stateNode = $('#scan-state');
    state.scanBtnDisabled = true;
    state.scanText = '正在重新扫描…';
    if (button) button.disabled = true;
    if (stateNode) stateNode.textContent = state.scanText;
    try {
      const r = await WayneAPI.scan();
      if (!r.ok) {
        state.scanText = `扫描失败：${r.error || '请稍后重试'}`;
        if (stateNode) stateNode.textContent = state.scanText;
        return;
      }
      state.scanText = '';
      await refreshStats();
      if (vaultReady()) await loadList(state.currentType);
      renderStats();
    } catch (error) {
      state.scanText = `扫描失败：${error.message || '请稍后重试'}`;
      if (stateNode) stateNode.textContent = state.scanText;
    } finally {
      state.scanBtnDisabled = false;
      if (button) button.disabled = false;
    }
  }

  /* ---------------------------------------------------------------- 定时刷新 */

  function schedulePoll(delay) {
    clearTimeout(state.pollTimer);
    state.pollTimer = setTimeout(pollTick, delay);
  }

  async function pollTick() {
    if (!state.active) return;
    let next = POLL_IDLE_MS;
    try {
      const changed = await refreshStats();
      const stats = state.lastStats;
      if (stats && stats.vault_ready && !stats.scanned_at) {
        next = POLL_SCANNING_MS;
      } else if (changed && stats && stats.vault_ready) {
        await loadList(state.currentType);
      }
    } catch (error) {
      next = POLL_ERROR_MS;
    }
    if (state.active) schedulePoll(next);
  }

  async function syncNow() {
    try {
      await refreshStats();
      if (!vaultReady()) {
        state.listReady = false;
        state.currentList = [];
        renderFileList();
        return;
      }
      await loadList(state.currentType);
    } catch (error) {
      if (!state.listReady) {
        const box = $('#file-list');
        if (box) box.innerHTML = `<div class="empty">${esc(`暂时无法加载数字资产：${error.message || '请稍后重试'}`)}</div>`;
      }
    }
  }

  function activate() {
    state.active = true;
    clearTimeout(state.pollTimer);
    syncNow().finally(() => {
      if (!state.active) return;
      const stats = state.lastStats;
      schedulePoll(stats && stats.vault_ready && !stats.scanned_at ? POLL_SCANNING_MS : POLL_IDLE_MS);
    });
  }

  /* ---------------------------------------------------------------- 渲染入口 / 事件 */

  function renderAll() {
    renderStats();
    renderNotice();
    renderCatCards();
    renderFileList();
    applyPreviewDom();
  }

  function rerender() {
    renderAll();
  }

  function bindEvents(root) {
    root.addEventListener('click', (event) => {
      const t = event.target;
      if (t.closest('#scan-btn')) {
        rescan();
        return;
      }
      if (t.closest('#note-card')) {
        selectType('note');
        return;
      }
      const card = t.closest('.cat-card');
      if (card && card.dataset.type !== undefined) {
        selectType(card.dataset.type);
        return;
      }
      const row = t.closest('.file-row');
      if (row && row.dataset.id) {
        const asset = state.currentList.find((item) => item.id === row.dataset.id);
        if (asset) openFile(asset);
        return;
      }
      if (t.closest('#btn-note')) {
        saveNote();
        return;
      }
      if (t.closest('#btn-open')) {
        openCurrentInObsidian();
      }
    });

    root.addEventListener('keydown', (event) => {
      const card = event.target.closest && event.target.closest('#note-card');
      if (!card) return;
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        selectType('note');
      }
    });

    document.addEventListener('iworks:data-refresh', () => {
      syncNow();
    });
  }

  function init() {
    if (!document.getElementById('page-root')) return;
    const root = document.getElementById('page-root');
    if (root) bindEvents(root);
    rerender();
    WayneView.onThemeChange(rerender);
    activate();
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
