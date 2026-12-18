/* 功能：Wayne OS 主题管理器（主题注册 / 应用 / 持久化 / 面板 / 首帧快照全部在此模块）
   实现：沿用原项目「主题身份（data-theme-id）与排版身份（data-layout-id）分离」：
        - PRESETS 每个预设 = { id, name, type, accent, swatch2?, vars, view, css? }；
        - vars 包含与 css/style.css :root 一一镜像的完整键表；
        - view 指向 views/<view>/view.js 视图模块（壳层 + 页面骨架 + 组件模板）；
        - apply 时按 view 注入视图脚本与载体 CSS，等待就绪后切换视图并通知控制器重渲染；
        - 主题快照写 localStorage("wayne.themeBoot")，由 js/theme-boot.js 首帧同步预热；
        - 面板由壳层 #btn-theme 打开（app.js document 级事件委托）。
        预设规范：纸面工作台（默认）；墨面顶栏；颜色/圆角/间距全部走语义变量。
   修改日期：2026-12-17
   修改内容：按 iWorks 设计与主题规范收敛为纸面 / 墨面顶栏两套预设，默认纸面；移除原项目个人品牌与系统设置耦合。 */
const WayneTheme = (() => {
  'use strict';

  const STORE_KEY = 'wayne.currentTheme';

  /* 预设主题注册表：vars 必须包含完整键表（与 style.css :root 一一对应） */
  const PRESETS = [
    {
      id: 'paper',
      name: '纸面工作台',
      type: 'preset',
      accent: '#26215C',
      swatch2: '#3C3489',
      view: 'paper',
      css: '/css/paper.css',
      vars: {
        '--bg': '#F7F5F0',
        '--bg-deep': '#F1EEE7',
        '--card': '#FFFFFF',
        '--card-strong': '#FFFFFF',
        '--card-hover': '#F1EEE7',
        '--border': '#E4DFD2',
        '--border-strong': '#D5D0C3',
        '--primary': '#26215C',
        '--primary-2': '#3C3489',
        '--primary-deep': '#211C50',
        '--primary-rgb': '38, 33, 92',
        '--primary-glow': 'rgba(60, 52, 137, 0.18)',
        '--gold': '#EF9F27',
        '--gold-rgb': '239, 159, 39',
        '--cta': '#26215C',
        '--cta-2': '#312B72',
        '--cta-text': '#FFFFFF',
        '--cta-rgb': '38, 33, 92',
        '--shell': 'rgba(247, 245, 240, 0.92)',
        '--shell-2': 'rgba(241, 238, 231, 0.88)',
        '--shell-fab': 'rgba(255, 255, 255, 0.96)',
        '--overlay': 'rgba(38, 33, 92, 0.04)',
        '--overlay-strong': 'rgba(38, 33, 92, 0.08)',
        '--text': '#1C1B2A',
        '--text-2': '#5F5C6E',
        '--muted': '#908DA3',
        '--green': '#3C8C68',
        '--green-bg': 'rgba(60, 140, 104, 0.12)',
        '--red': '#C95B55',
        '--red-bg': 'rgba(201, 91, 85, 0.12)',
        '--disabled': '#B4B2A9',
      },
    },
    {
      /* 墨面顶栏：无侧栏、仅一条奶油悬浮顶栏（悬停展开菜单胶囊 + 中央标记 + 右侧 CTA） */
      id: 'topbar',
      name: '墨面顶栏',
      type: 'preset',
      accent: '#EFECE3',
      swatch2: '#E0492E',
      view: 'topbar',
      css: '/css/topbar.css',
      vars: {
        '--bg': '#161512',
        '--bg-deep': '#0F0E0C',
        '--card': '#201E1A',
        '--card-strong': 'rgba(12, 11, 9, 0.94)',
        '--card-hover': '#2A2722',
        '--border': 'rgba(239, 236, 227, 0.14)',
        '--border-strong': 'rgba(239, 236, 227, 0.32)',
        '--primary': '#EFECE3',
        '--primary-2': '#DFD9CA',
        '--primary-deep': '#A9A294',
        '--primary-rgb': '239, 236, 227',
        '--primary-glow': 'rgba(239, 236, 227, 0.22)',
        '--gold': '#EF9F27',
        '--gold-rgb': '239, 159, 39',
        '--cta': '#EFECE3',
        '--cta-2': '#DFD9CA',
        '--cta-text': '#191713',
        '--cta-rgb': '239, 236, 227',
        '--shell': 'rgba(15, 14, 12, 0.80)',
        '--shell-2': 'rgba(15, 14, 12, 0.55)',
        '--shell-fab': 'rgba(22, 21, 18, 0.92)',
        '--overlay': 'rgba(255, 255, 255, 0.05)',
        '--overlay-strong': 'rgba(255, 255, 255, 0.09)',
        '--text': '#F2EFE6',
        '--text-2': '#C9C4B6',
        '--muted': '#8F8A7D',
        '--green': '#8FB496',
        '--green-bg': 'rgba(143, 180, 150, 0.16)',
        '--red': '#E06A50',
        '--red-bg': 'rgba(224, 106, 80, 0.14)',
        '--disabled': '#6E6A60',
      },
    },
  ];

  let currentId = PRESETS[0].id;
  try {
    currentId = localStorage.getItem(STORE_KEY) || PRESETS[0].id;
  } catch (e) { /* 存储不可用时用默认主题 */ }

  let lastViewId = 'default';
  let applySeq = 0;

  /* ================= 主题应用 ================= */
  function ensureCss(href) {
    if (!href) return null;
    let link = document.querySelector(`link[href="${href}"]`);
    if (!link) {
      link = document.createElement('link');
      link.rel = 'stylesheet';
      link.href = href;
      document.head.appendChild(link);
    }
    return link;
  }

  function waitCssReady(link) {
    return new Promise((resolve) => {
      if (!link || link.sheet) { resolve(); return; }
      let done = false;
      const ok = () => {
        if (done) return;
        done = true;
        link.removeEventListener('load', ok);
        link.removeEventListener('error', ok);
        resolve();
      };
      link.addEventListener('load', ok);
      link.addEventListener('error', ok);
      setTimeout(ok, 1500);
    });
  }

  function ensureScript(src) {
    return new Promise((resolve) => {
      if (!src || document.querySelector(`script[src="${src}"]`)) { resolve(); return; }
      const s = document.createElement('script');
      s.src = src;
      s.onload = resolve;
      s.onerror = resolve; // 加载失败也继续，视图兜底到 default
      document.head.appendChild(s);
    });
  }

  async function apply(id) {
    const seq = ++applySeq;
    const t = PRESETS.find((x) => x.id === id) || PRESETS[0];
    currentId = t.id;
    try { localStorage.setItem(STORE_KEY, t.id); } catch (e) { /* 存储不可用时跳过持久化 */ }

    const root = document.documentElement;
    const style = root.style;
    const fullVars = Object.assign({}, t.vars, {
      '--bg-image': 'none',
      '--photo-veil': 'transparent',
    });
    for (const k in PRESETS[0].vars) style.setProperty(k, fullVars[k] || PRESETS[0].vars[k]);
    style.setProperty('--bg-image', fullVars['--bg-image']);
    style.setProperty('--photo-veil', fullVars['--photo-veil']);
    document.body.dataset.theme = 'preset';
    root.dataset.themeId = t.id;

    const ownCssLink = ensureCss(t.css);
    const viewId = t.view || 'default';
    let viewCss = '';
    let viewCssLink = null;
    if (viewId !== 'default') {
      const host = PRESETS.find((p) => p.view === viewId && p.css);
      if (host) { viewCss = host.css; viewCssLink = ensureCss(viewCss); }
    }
    const viewUrl = viewId !== 'default' ? `/views/${viewId}/view.js` : '';
    root.dataset.layoutId = viewId;

    try {
      localStorage.setItem('wayne.themeBoot', JSON.stringify({
        id: t.id, vars: fullVars, css: t.css || '', viewCss, layoutId: viewId,
      }));
    } catch (e) { /* 存储不可用时仅影响首屏预热 */ }

    await Promise.all([
      viewUrl ? ensureScript(viewUrl) : Promise.resolve(),
      waitCssReady(ownCssLink),
      viewCssLink ? waitCssReady(viewCssLink) : Promise.resolve(),
    ]);
    if (seq !== applySeq) return; // 快速连切主题时只让最后一次生效

    const changed = lastViewId !== viewId;
    if (window.WayneView) WayneView.setTheme(viewId);
    lastViewId = viewId;
    root.removeAttribute('data-view-boot');
    if (changed && window.WayneView) WayneView.emitThemeChange();
  }

  /* ================= 面板 UI ================= */
  let panelEl = null;

  function openPanel() {
    if (panelEl) { panelEl.style.display = 'flex'; return; }
    panelEl = document.createElement('div');
    panelEl.className = 'theme-mask';
    panelEl.innerHTML = `
      <div class="theme-panel" role="dialog" aria-modal="true" aria-label="主题">
        <div class="theme-head">
          <h3>${window.WayneView && WayneView.icon ? WayneView.icon('palette', 15) : ''} 主题</h3>
          <button class="theme-close" id="theme-close" type="button" title="关闭">✕</button>
        </div>
        <div class="theme-grid" id="theme-grid"></div>
      </div>`;
    document.body.appendChild(panelEl);
    panelEl.addEventListener('click', (e) => { if (e.target === panelEl) closePanel(); });
    panelEl.querySelector('#theme-close').onclick = closePanel;
    renderPanel();
  }

  function closePanel() {
    if (panelEl) { panelEl.remove(); panelEl = null; }
  }

  function renderPanel() {
    if (!panelEl) return;
    const grid = panelEl.querySelector('#theme-grid');
    grid.innerHTML = '';
    const safeAccent = (v) => (/^#[0-9a-fA-F]{3,8}$/.test(String(v)) ? v : '#3C3489');
    for (const t of PRESETS) {
      const card = document.createElement('div');
      card.className = 'theme-card' + (t.id === currentId ? ' active' : '');
      const bg = `linear-gradient(135deg, ${safeAccent(t.accent)}, ${safeAccent(t.swatch2 || '#3C3489')})`;
      card.innerHTML = `
        <div class="tc-bg" style="background:${bg}"></div>
        <span class="tc-name">${escapeHtml(t.name)}${t.id === currentId ? ' ✓' : ''}</span>`;
      card.onclick = () => { apply(t.id).then(renderPanel); };
      grid.appendChild(card);
    }
  }

  document.addEventListener('keydown', (ev) => {
    if (ev.key === 'Escape' && panelEl) closePanel();
  });

  /* ================= 初始化 ================= */
  function init() {
    apply(currentId);
  }

  return { init, openPanel };
})();
