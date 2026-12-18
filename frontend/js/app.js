/* 功能：Wayne OS 工作台全局公共工具与壳层事件（所有页面共用）
   边界：浏览器只承载业务工作台；运行状态、配置、启停服务在桌面端软件中呈现。
   约定：壳层与页面骨架由 views/<theme>/view.js 输出，本文件只保留共享工具与
        document 级事件委托（壳层重渲染后依然有效）。
   修改日期：2026-12-17
   修改内容：拆分页面后重写壳层事件委托与离线引导（全局固定横幅，不依赖具体壳层）。 */

/* ============== 公共工具 ============== */
function escapeHtml(s) {
  return String(s ?? '').replace(/[&<>"']/g, (c) => ({
    '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
  }[c]));
}

/* HTML 消毒统一入口（assets 预览 / 后续文档渲染等 innerHTML 场景） */
function sanitizedHtml(html) {
  if (window.DOMPurify) return DOMPurify.sanitize(html);
  console.warn('[iworks] DOMPurify 未加载，跳过 HTML 消毒');
  return html;
}

function fmtTime(ms) {
  if (!ms) return '—';
  const d = new Date(ms);
  if (Number.isNaN(d.getTime())) return '—';
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
}

function fmtSize(b) {
  if (b == null) return '—';
  const n = Number(b) || 0;
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(n < 10240 ? 1 : 0)} KB`;
  return `${(n / 1024 / 1024).toFixed(1)} MB`;
}

let _toastTimer = null;
function toast(msg) {
  const el = document.getElementById('toast');
  if (!el) return;
  const text = String(msg ?? '').trim();
  if (!text) return;
  el.textContent = text;
  el.hidden = false;
  clearTimeout(_toastTimer);
  _toastTimer = setTimeout(() => { el.hidden = true; }, 2600);
}

async function openInObsidian(assetId) {
  if (!assetId) return;
  const r = await WayneAPI.open(assetId);
  toast(r.ok ? '已请求打开 Obsidian' : (r.error || '打开失败'));
}

/* ============== 全局刷新（壳层按钮） ==============
   只负责数据动作；各页控制器监听 iworks:data-refresh 自行刷新。 */
async function globalRefresh() {
  const r = await WayneAPI.scan();
  toast(r.ok ? `已刷新：共 ${r.total ?? 0} 篇文档` : (r.error || '刷新失败'));
  document.dispatchEvent(new CustomEvent('iworks:data-refresh'));
}

/* ============== 服务不可用引导（WEB-005/006） ==============
   只在 /api/health 不可达 / 非 2xx 时显示：指引打开桌面端软件，不在页面展示运行状态。 */
let _offlineEl = null;
let _offlineState = { shown: false, title: '', detail: '' };

function ensureOfflineBanner() {
  if (_offlineEl) return _offlineEl;
  const el = document.createElement('div');
  el.id = 'offline';
  el.className = 'offline';
  el.hidden = true;
  el.innerHTML = `
    <div class="offline-body">
      <strong id="offline-title"></strong>
      <span id="offline-detail"></span>
      <ol class="offline-steps">
        <li>点击菜单栏的 <b>Wayne OS</b> 图标</li>
        <li>选择「打开主窗口」，在 <b>iWorks 监控</b> 中查看状态或启动服务</li>
        <li>服务就绪后点击右侧「重新检测」回到工作台</li>
      </ol>
    </div>
    <button class="btn small primary-btn" id="retry-btn" type="button">重新检测</button>`;
  document.body.appendChild(el);
  el.querySelector('#retry-btn').addEventListener('click', () => checkService());
  _offlineEl = el;
  return el;
}

function setOffline(title, detail) {
  _offlineState = { shown: true, title, detail };
  const el = ensureOfflineBanner();
  el.querySelector('#offline-title').textContent = title;
  el.querySelector('#offline-detail').textContent = detail;
  el.hidden = false;
}

function setOnline() {
  _offlineState = { shown: false, title: '', detail: '' };
  if (_offlineEl) _offlineEl.hidden = true;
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

/* ============== 页面标识与挂载 ==============
   页面在 <body data-page="..."> 声明视图页签 id；壳层与页面骨架统一在此挂载，
   主题切换后由 views 视图重新挂载，各页控制器只负责重渲染动态内容。 */
function currentPageId() {
  const attr = document.body && document.body.dataset ? document.body.dataset.page : '';
  if (attr) return attr;
  const name = (location.pathname.split('/').pop() || '').replace(/\.html?$/i, '');
  if (!name || name === 'index') return 'briefing';
  return name === '404' ? 'notfound' : name;
}

/* ============== 初始化 ============== */
document.addEventListener('DOMContentLoaded', () => {
  const pageId = currentPageId();
  if (window.WayneView) {
    WayneView.mount(pageId);
    WayneView.onThemeChange(() => WayneView.mount(pageId));
  }
  if (typeof WayneTheme !== 'undefined') WayneTheme.init();

  // 壳层按钮：document 级委托，主题切换重渲染壳层后依然有效
  document.addEventListener('click', (ev) => {
    const t = ev.target;
    if (t.closest('#btn-refresh')) { globalRefresh(); return; }
    if (t.closest('#btn-theme')) {
      if (typeof WayneTheme !== 'undefined') WayneTheme.openPanel();
    }
  });

  checkService();
  window.addEventListener('online', () => checkService());
  setInterval(checkService, 20000);
});
