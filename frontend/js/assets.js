/* Wayne OS —— 数字资产（资产中心）页面控制器
   逻辑移植自原项目 www/js/controllers/assets.js，接口改为 iWorks 的 /api/assets/*：
   分类统计与分类卡片、文件列表、Markdown 预览、本地备注、在 Obsidian 打开、重新扫描与定时刷新。

   页面只在切换到「数字资产」时激活：首次进入拉取数据，之后每 15s 轻量轮询统计
   （首轮扫描未完成时 1.5s），发现索引修订号变化才重拉当前列表，避免无意义重绘。 */

(function () {
  'use strict';

  const MAX_CAT_CARDS = 7;
  const POLL_IDLE_MS = 15000;
  const POLL_SCANNING_MS = 1500;
  const POLL_ERROR_MS = 5000;

  const state = {
    active: false,
    listReady: false,
    statsSig: '',
    lastStats: null,
    labels: {},
    currentType: '',
    currentList: [],
    currentAsset: null,
    listSeq: 0,
    openSeq: 0,
    pollTimer: null,
  };

  function $(selector) {
    return document.querySelector(selector);
  }

  function api(path, options) {
    return window.iworks.api(path, options);
  }

  function el(tag, className, text) {
    const node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = text;
    return node;
  }

  /* ---------------------------------------------------------------- 格式化 */

  function pad2(value) {
    return String(value).padStart(2, '0');
  }

  function fmtTime(ms) {
    if (!ms) return '—';
    const date = new Date(ms);
    if (Number.isNaN(date.getTime())) return '—';
    const now = new Date();
    const year = date.getFullYear() === now.getFullYear() ? '' : `${date.getFullYear()}-`;
    return `${year}${pad2(date.getMonth() + 1)}-${pad2(date.getDate())} ${pad2(date.getHours())}:${pad2(date.getMinutes())}`;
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

  function fmtSize(bytes) {
    const size = Number(bytes) || 0;
    if (size < 1024) return `${size} B`;
    if (size < 1024 * 1024) return `${(size / 1024).toFixed(size < 10240 ? 1 : 0)} KB`;
    return `${(size / 1024 / 1024).toFixed(1)} MB`;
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
    if (stateNode) {
      if (!stats) stateNode.textContent = '等待扫描';
      else if (!stats.vault_configured) stateNode.textContent = '未配置 Vault';
      else if (!stats.vault_ready) stateNode.textContent = 'Vault 不可读';
      else if (!stats.scanned_at) stateNode.textContent = '正在扫描…';
      else stateNode.textContent = `扫描于 ${fmtClock(stats.scanned_at)}`;
    }
    if (dot) {
      dot.classList.toggle('is-idle', !(stats && stats.vault_ready && stats.scanned_at));
      dot.classList.toggle('is-busy', !!(stats && stats.vault_ready && !stats.scanned_at));
    }
  }

  function renderCatCards() {
    const stats = state.lastStats;
    const box = $('#cat-cards');
    if (!box) return;
    const visible = Object.entries(state.labels)
      .filter(([, label]) => label && !label.hidden)
      .sort((a, b) => (Number(a[1].seq) || 0) - (Number(b[1].seq) || 0))
      .slice(0, MAX_CAT_CARDS);

    const showCards = vaultReady() && visible.length > 0;
    box.hidden = !showCards;
    if (!showCards) {
      box.replaceChildren();
      const noteCard = $('#note-card');
      if (noteCard) noteCard.classList.remove('active');
      return;
    }

    const total = stats.total || 0;
    const fragment = document.createDocumentFragment();
    visible.forEach(([type, label]) => {
      const count = (stats.by_type && stats.by_type[type]) || 0;
      const pct = total ? Math.round((count / total) * 100) : 0;
      const card = el('button', `cat-card${state.currentType === type ? ' active' : ''}`);
      card.type = 'button';
      card.dataset.type = type;
      card.append(
        el('span', 'cc-ico', label.icon || '📁'),
        el('span', 'cc-name', label.name || type),
        el('span', 'cc-count', String(count)),
      );
      const bar = el('span', 'cc-bar');
      const fill = el('i');
      fill.style.width = `${pct}%`;
      bar.appendChild(fill);
      card.appendChild(bar);
      fragment.appendChild(card);
    });
    box.replaceChildren(fragment);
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
    if (browse) browse.hidden = !!message;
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
      box.replaceChildren(el('div', 'empty', emptyText));
      return;
    }

    const fragment = document.createDocumentFragment();
    state.currentList.forEach((asset) => {
      const row = el('button', `file-row${state.currentAsset && state.currentAsset.id === asset.id ? ' active' : ''}`);
      row.type = 'button';
      row.dataset.id = asset.id;
      const name = el('span', 'fr-name', asset.name);
      if (asset.has_note) name.appendChild(el('span', 'badge', '备'));
      const meta = el('span', 'fr-meta', `${fmtTime(asset.mtime)} · ${fmtSize(asset.size)}`);
      row.append(name, meta);
      fragment.appendChild(row);
    });
    box.replaceChildren(fragment);
  }

  async function loadList(type) {
    const seq = ++state.listSeq;
    let data;
    if (type === 'note') {
      data = await api('/api/assets/notes');
    } else {
      data = await api(`/api/assets?type=${encodeURIComponent(type)}&page=1&pageSize=200`);
    }
    if (seq !== state.listSeq) return;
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
      if (box) box.replaceChildren(el('div', 'empty', `无法加载列表：${error.message || '请稍后重试'}`));
    }
  }

  async function refreshStats() {
    const results = await Promise.all([api('/api/assets/stats'), api('/api/assets/meta')]);
    const stats = results[0] || {};
    const meta = results[1] || {};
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

  function collapsePreview() {
    state.currentAsset = null;
    state.openSeq += 1;
    const preview = $('#preview');
    if (preview) preview.hidden = true;
    const body = $('#pv-body');
    if (body) body.replaceChildren();
    const hint = $('#note-hint');
    if (hint) hint.textContent = '';
    renderFileList();
  }

  function showPreviewNotice(message) {
    const body = $('#pv-body');
    if (!body) return;
    body.replaceChildren(el('p', 'pv-placeholder', message));
  }

  async function openFile(asset) {
    const seq = ++state.openSeq;
    state.currentAsset = asset;
    renderFileList();

    const preview = $('#preview');
    if (preview) preview.hidden = false;
    const nameNode = $('#pv-name');
    if (nameNode) nameNode.textContent = asset.name;
    const folder = asset.path.split('/').slice(0, -1).join('/');
    const metaNode = $('#pv-meta');
    if (metaNode) metaNode.textContent = `${folder || 'Vault 根目录'} · ${fmtTime(asset.mtime)}`;
    const hint = $('#note-hint');
    if (hint) hint.textContent = '';
    const noteInput = $('#note-input');
    if (noteInput) {
      noteInput.value = '';
      noteInput.disabled = true;
    }
    showPreviewNotice('加载中…');

    try {
      const content = await api(`/api/assets/${encodeURIComponent(asset.id)}/content`);
      if (seq !== state.openSeq) return;
      const raw = content && typeof content.content === 'string' ? content.content : '';
      const markdown = raw.replace(/^---\s*\n[\s\S]*?\n---\s*\n?/, '');
      const body = $('#pv-body');
      if (!body) return;
      if (markdown) {
        if (window.marked && window.DOMPurify) {
          body.innerHTML = window.DOMPurify.sanitize(window.marked.parse(markdown, { breaks: true, gfm: true }));
        } else {
          body.replaceChildren(el('pre', 'pv-plain', markdown));
        }
      } else if (raw) {
        showPreviewNotice('（无正文，仅 frontmatter）');
      } else {
        showPreviewNotice((content && content.note) || '（空白文档）');
      }

      const note = await api(`/api/assets/${encodeURIComponent(asset.id)}/note`);
      if (seq !== state.openSeq) return;
      if (noteInput) {
        noteInput.value = (note && note.content) || '';
        noteInput.disabled = false;
      }
    } catch (error) {
      if (seq !== state.openSeq) return;
      showPreviewNotice(error.message || '无法预览该文档');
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
    if (button) button.disabled = true;
    if (hint) hint.textContent = '保存中…';
    try {
      const result = await api(`/api/assets/${encodeURIComponent(asset.id)}/note`, {
        method: 'PUT',
        body: JSON.stringify({ content: input.value }),
      });
      if (hint) hint.textContent = result && result.deleted ? '已清空备注' : '已保存';
      await refreshStats();
      await loadList(state.currentType, { silent: true });
    } catch (error) {
      if (hint) hint.textContent = error.message || '保存失败';
    } finally {
      if (button) button.disabled = false;
    }
  }

  async function openInObsidian() {
    const asset = state.currentAsset;
    if (!asset) return;
    const button = $('#btn-open');
    const hint = $('#note-hint');
    if (button) button.disabled = true;
    if (hint) hint.textContent = '正在唤起 Obsidian…';
    try {
      await api(`/api/assets/${encodeURIComponent(asset.id)}/open`, { method: 'POST' });
      if (hint) hint.textContent = '已在 Obsidian 中打开';
    } catch (error) {
      if (hint) hint.textContent = error.message || '打开失败';
    } finally {
      if (button) button.disabled = false;
    }
  }

  async function rescan() {
    const button = $('#scan-btn');
    const stateNode = $('#scan-state');
    if (button) button.disabled = true;
    if (stateNode) stateNode.textContent = '正在重新扫描…';
    try {
      await api('/api/assets/scan', { method: 'POST' });
      await refreshStats();
      if (vaultReady()) await loadList(state.currentType);
      renderStats();
    } catch (error) {
      if (stateNode) stateNode.textContent = `扫描失败：${error.message || '请稍后重试'}`;
    } finally {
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
      await loadList(state.currentType, { silent: state.listReady });
    } catch (error) {
      if (!state.listReady) {
        const box = $('#file-list');
        if (box) box.replaceChildren(el('div', 'empty', `暂时无法加载数字资产：${error.message || '请稍后重试'}`));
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

  function deactivate() {
    state.active = false;
    clearTimeout(state.pollTimer);
  }

  /* ---------------------------------------------------------------- 事件绑定 */

  function bindEvents() {
    const cards = $('#cat-cards');
    if (cards) {
      cards.addEventListener('click', (event) => {
        const card = event.target.closest('.cat-card');
        if (card && card.dataset.type !== undefined) selectType(card.dataset.type);
      });
    }

    const noteCard = $('#note-card');
    if (noteCard) {
      noteCard.addEventListener('click', () => selectType('note'));
      noteCard.addEventListener('keydown', (event) => {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          selectType('note');
        }
      });
    }

    const list = $('#file-list');
    if (list) {
      list.addEventListener('click', (event) => {
        const row = event.target.closest('.file-row');
        if (!row || !row.dataset.id) return;
        const asset = state.currentList.find((item) => item.id === row.dataset.id);
        if (asset) openFile(asset);
      });
    }

    const saveButton = $('#btn-note');
    if (saveButton) saveButton.addEventListener('click', saveNote);
    const openButton = $('#btn-open');
    if (openButton) openButton.addEventListener('click', openInObsidian);
    const scanButton = $('#scan-btn');
    if (scanButton) scanButton.addEventListener('click', rescan);

    document.addEventListener('viewchange', (event) => {
      const view = event && event.detail ? event.detail.view : '';
      if (view === 'assets') activate();
      else deactivate();
    });
  }

  function init() {
    if (!$('#cat-cards')) return; // 当前页面不含数字资产模块
    bindEvents();
    // 若进入页面时已经停在数字资产（hash 直达），由 app.js 的 viewchange 事件负责激活
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', init);
  } else {
    init();
  }
})();
