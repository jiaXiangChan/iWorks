/* 功能：iWorks 默认主题视图（方案 B：视图层注册表 + 主题覆写）
   职责：注册 WayneView "default" 命名空间：
        - shell：默认壳层（顶栏 + 侧导航）；
        - pages：各业务页面骨架（HTML 字符串纯函数）；
        - components：各页面动态内容模板（分类卡 / 文件行 / 启动器板块 / 日历网格等）。
   约定：视图函数只做「数据 → HTML 字符串」，不 fetch、不存状态、不绑事件；
        业务逻辑在 js/controllers/ 下，事件用 #page-root 级委托绑定，骨架重渲染无需重新绑事件。
        新主题在 views/<id>/view.js 里 WayneView.register("<id>", {...})，只覆写有差异的部分，其余回落本文件。
   修改日期：2026-12-17
   修改内容：从旧 SPA 单一 index.html 迁回原项目 page/views/controllers 分层架构；按 iWorks 品牌口径输出 IWORKS 壳层。 */
(function () {
  'use strict';

  const NAVS = [
    { id: 'briefing', ico: 'home', label: '今日简报', short: '今天', href: '/page/briefing.html' },
    { id: 'launcher', ico: 'zap', label: '启动器', short: '启动器', href: '/page/launcher.html' },
    { id: 'assets', ico: 'layers', label: '数字资产', short: '资产', href: '/page/assets.html' },
    { id: 'content', ico: 'pen', label: '内容中心', short: '内容', href: '/page/content.html' },
    { id: 'photo', ico: 'camera', label: '摄影中心', short: '摄影', href: '/page/photo.html' },
    { id: 'learn', ico: 'book', label: '学习中心', short: '学习', href: '/page/learn.html' },
    { id: 'calendar', ico: 'calendar', label: '日历', short: '日程', href: '/page/calendar.html' },
    { id: 'reminders', ico: 'bell', label: '提醒', short: '提醒', href: '/page/reminders.html' },
  ];

  // 运行时别名：app.js 稍后加载，函数调用时 escapeHtml 已就位
  const esc = (...args) => escapeHtml(...args);

  /* ================= 内联 SVG 图标库（Lucide 风格，随主题 currentColor 变色） ================= */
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
    chevron: '<polyline points="6 9 12 15 18 9"/>',
  };
  function icon(name, size) {
    const s = size || 16;
    return `<svg class="ico" width="${s}" height="${s}" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[name] || ''}</svg>`;
  }

  /* 资产类型 → 图标（去 emoji 展示；未知类型回落文档图标） */
  const TYPE_ICON_NAMES = {
    knowledge: 'book', article: 'pen', script: 'video', chat: 'chat',
    diary: 'file-text', idea: 'lightbulb', photography_note: 'camera',
    raw_material: 'box', other: 'folder',
    note: 'file-text', prompt: 'chat', sop: 'book', material: 'box',
    project: 'folder', content: 'pen', session: 'video',
  };
  function typeIcon(type) {
    return icon(TYPE_ICON_NAMES[type] || 'file-text', 18);
  }

  /* ================= 默认壳层（顶栏 + 侧导航） ================= */
  function shell(activePage) {
    return `
    <header class="topbar">
      <div class="brand">
        <div class="logo-orb"></div>
        <div class="brand-text">
          <div class="brand-name">IWORKS</div>
          <div class="brand-tagline">LOCAL WORKBENCH</div>
        </div>
      </div>
      <div class="topbar-center"></div>
      <div class="topbar-right">
        <button class="icon-btn" id="btn-refresh" title="刷新" type="button">${icon('refresh', 16)}</button>
        <button class="icon-btn" id="btn-theme" title="主题" type="button">${icon('palette', 16)}</button>
      </div>
    </header>
    <nav class="sidebar">
      ${NAVS.map((n) => `
        <a class="nav-item ${n.id === activePage ? 'active' : ''}" href="${n.href}" title="${n.label}">
          ${icon(n.ico, 20)}<span class="lbl">${n.label}</span>
        </a>`).join('')}
    </nav>`;
  }

  /* ================= 未迁移模块：统一产品化空状态 ================= */
  function upcomingPage({ ico, title, desc }) {
    return `
    <div class="upcoming-page">
      <div class="page-head">
        <h1>${icon(ico)} ${esc(title)}</h1>
        <p class="muted-sm">即将上线</p>
      </div>
      <section class="card card-empty">
        <div class="empty-ico">${icon(ico, 34)}</div>
        <h3>${esc(title)}即将上线</h3>
        <p>${esc(desc)}</p>
      </section>
    </div>`;
  }

  const briefing = {
    render() {
      return upcomingPage({
        ico: 'home',
        title: '今日简报',
        desc: '这里将汇总你的今日重点、待办与建议，帮助你快速掌握当天安排。',
      });
    },
  };

  /* ================= 数字资产 ================= */
  const assets = {
    render() {
      return `
    <div class="assets-page">
      <div class="assets-head">
        <div class="assets-intro">
          <p class="assets-kicker">OBSIDIAN VAULT</p>
          <p class="assets-desc">数据来自桌面端「数据源」配置的 Obsidian Vault，仅索引 Markdown 文档，按分类汇总，支持预览与本地备注；不会修改 Vault 内的任何文件。</p>
          <div class="scan-row">
            <span class="scan-dot is-idle" id="scan-dot"></span>
            <span id="scan-state">等待扫描</span>
            <span class="scan-sep">·</span>
            <span>共 <b id="total-count">—</b> 篇文档</span>
            <button class="btn small" id="scan-btn" type="button">重新扫描</button>
          </div>
        </div>
        <div class="stat-block">
          <div class="st-label">全部</div>
          <div class="st-value" id="total-value">—</div>
          <div class="st-muted">已索引文档</div>
        </div>
        <div class="stat-block stat-note" id="note-card" role="button" tabindex="0" title="查看有备注的文档">
          <div class="st-label">备注</div>
          <div class="st-value" id="note-value">—</div>
          <div class="st-muted">有备注的文件</div>
        </div>
      </div>

      <div class="assets-notice" id="assets-notice" hidden>
        <span class="assets-notice-dot"></span>
        <span id="assets-notice-text"></span>
      </div>

      <div class="cat-cards" id="cat-cards" hidden></div>

      <div class="browse" id="browse" hidden>
        <div class="file-list" id="file-list">
          <div class="empty">正在加载…</div>
        </div>
        <div class="preview" id="preview" hidden>
          <div class="preview-head">
            <span id="pv-name" class="pv-title"></span>
            <span id="pv-meta" class="pv-muted"></span>
            <button class="btn small" id="btn-open" type="button">在 Obsidian 打开</button>
          </div>
          <div id="pv-body" class="pv-body markdown-body"></div>
          <div class="note-box">
            <textarea id="note-input" placeholder="写一条只保存在本地的备注…" disabled></textarea>
            <div class="note-foot">
              <button class="btn small primary-btn" id="btn-note" type="button">保存备注</button>
              <span id="note-hint" class="pv-muted"></span>
            </div>
          </div>
        </div>
      </div>
    </div>`;
    },
    c: {
      catCard(type, iconHtml, name, count, total, active, color) {
        const pct = total ? Math.round((count / total) * 100) : 0;
        const colorStyle = color ? ` style="color:${esc(color)}"` : '';
        return `
        <button type="button" class="cat-card${active ? ' active' : ''}" data-type="${esc(type)}">
          <span class="cc-ico"${colorStyle}>${iconHtml}</span>
          <span class="cc-name">${esc(name)}</span>
          <span class="cc-count">${count}</span>
          <span class="cc-bar"><i style="width:${pct}%"></i></span>
        </button>`;
      },
      fileRow(asset, active) {
        return `
        <button type="button" class="file-row${active ? ' active' : ''}" data-id="${esc(asset.id)}">
          <span class="fr-name">${esc(asset.name)}${asset.has_note ? '<span class="badge">备</span>' : ''}</span>
          <span class="fr-meta">${fmtTime(asset.mtime)} · ${fmtSize(asset.size)}</span>
        </button>`;
      },
    },
  };

  /* ================= 启动器 ================= */
  const launcherLayout = {
    head() {
      return `
    <div class="page-head launcher-head">
      <h1>${icon('zap')} 启动器</h1>
      <p class="muted-sm">常用应用、网址、文件和文件夹收在一处，点磁贴即可启动；应用按分类分板块，板块可收起。</p>
    </div>`;
    },
    toolbar() {
      return `
    <div class="launcher-toolbar">
      <button class="btn primary-btn" id="btn-new-app" type="button">＋ 新增应用</button>
      <button class="btn" id="btn-manage-launcher" type="button">管理分类与启动器</button>
      <button class="btn" id="btn-fold-all" type="button">全部收起</button>
      <span class="muted-sm" id="launcher-count"></span>
    </div>`;
    },
    grid() {
      return `<div class="launcher-cards" id="launcher-cards"><div class="launcher-empty"><p>正在加载…</p></div></div>`;
    },
    appModal() {
      const iconOpts = (WayneView.iconNames || [])
        .map((n) => `<option value="${esc(n)}">${esc(n)}</option>`)
        .join('');
      return `
    <div class="theme-mask" id="app-modal" hidden>
      <div class="modal-body" role="dialog" aria-modal="true" aria-labelledby="modal-title">
        <div class="modal-head">
          <h3 id="modal-title">新增应用</h3>
          <button class="modal-x" id="modal-close" type="button" title="关闭">✕</button>
        </div>
        <div class="form-row">
          <label for="na-type">类型</label>
          <select class="input" id="na-type">
            <option value="url">网址</option>
            <option value="app">应用</option>
            <option value="folder">文件夹</option>
            <option value="file">文件</option>
          </select>
        </div>
        <div class="form-row">
          <label for="na-value">链接 / 路径</label>
          <input class="input" id="na-value" type="text" placeholder="https://… 或 /Applications/… 或 /Users/…" autocomplete="off" spellcheck="false">
        </div>
        <div class="form-row">
          <label for="na-label">显示名称</label>
          <input class="input" id="na-label" type="text" placeholder="留空则显示链接或路径" maxlength="60" autocomplete="off">
        </div>
        <div class="form-row">
          <label for="na-cat">所属分类</label>
          <select class="input" id="na-cat">
            <option value="">未分类</option>
          </select>
        </div>
        <div class="form-row">
          <label>图标</label>
          <div class="app-icon-row">
            <button class="app-icon-preview" id="na-icon-preview" type="button" title="点击清除自定义图标，恢复按类型自动">自动</button>
            <div class="app-icon-controls">
              <select class="input" id="na-icon-builtin">
                <option value="">按类型自动</option>
                ${iconOpts}
              </select>
              <div class="app-icon-actions">
                <button class="btn small" id="btn-na-fetch" type="button">抓取站点图标</button>
                <button class="btn small" id="btn-na-upload" type="button">上传图标</button>
                <input type="file" id="na-icon-file" accept="image/png,image/jpeg,image/svg+xml" hidden>
              </div>
            </div>
          </div>
        </div>
        <div class="modal-foot">
          <span class="modal-hint">抓取图标仅支持网址类型；上传支持 SVG / PNG / JPG（≤200KB）</span>
          <button class="btn" id="btn-modal-cancel" type="button">取消</button>
          <button class="btn primary-btn" id="btn-modal-save" type="button">加入应用库</button>
        </div>
      </div>
    </div>`;
    },
    manageModal() {
      return `
    <div class="theme-mask" id="manage-modal" hidden>
      <div class="modal-body modal-wide" role="dialog" aria-modal="true" aria-labelledby="manage-title">
        <div class="modal-head">
          <h3 id="manage-title">管理分类与启动器</h3>
          <button class="modal-x" id="btn-manage-close" type="button" title="关闭">✕</button>
        </div>
        <div class="manage-body">
          <section class="manage-section">
            <div class="manage-section-head">
              <div>
                <h4>分类</h4>
                <p>每个应用只能属于一个分类；分类显示为启动器页的板块，未归类的应用放在「未分类」板块。</p>
              </div>
              <button class="btn small" id="sc-lc-addcat" type="button">＋ 添加分类</button>
            </div>
            <div class="manage-list" id="manage-cats"></div>
          </section>
          <section class="manage-section">
            <div class="manage-section-head">
              <div>
                <h4>启动器组</h4>
                <p>把多个应用组成一个「一键启动」组合，适合固定的工作流（如开始写作）。</p>
              </div>
              <button class="btn small" id="sc-lc-additem" type="button">＋ 添加启动器组</button>
            </div>
            <div class="manage-list" id="manage-items"></div>
          </section>
        </div>
        <div class="modal-foot">
          <span class="modal-hint" id="manage-tip"></span>
          <button class="btn" id="btn-manage-cancel" type="button">取消</button>
          <button class="btn primary-btn" id="btn-manage-save" type="button">保存</button>
        </div>
      </div>
    </div>`;
    },
  };

  const launcher = {
    render(c) {
      const k = (c && c.layout) || launcherLayout;
      return `
    <div class="launcher-page">
      ${k.head()}${k.toolbar()}${k.grid()}
    </div>
    ${k.appModal()}${k.manageModal()}`;
    },
    c: {
      layout: launcherLayout,
      appChecks(apps, selectedIds) {
        if (!apps.length) {
          return '<p class="muted-line">应用库为空，先在启动器页「＋ 新增应用」加入应用。</p>';
        }
        const chosen = new Set(selectedIds || []);
        return `<div class="manage-checks">${apps.map((a) => `
          <label class="manage-check">
            <input type="checkbox" data-ref="${esc(a.id)}" ${chosen.has(a.id) ? 'checked' : ''}>
            <span>${esc(a.label || a.value)}</span>
          </label>`).join('')}</div>`;
      },
      catRow(cat, apps, selectedIds) {
        return `
        <div class="manage-row" data-cat-id="${esc(cat.id)}" data-apps="${esc((selectedIds || []).join(','))}">
          <div class="manage-row-head">
            <input type="text" class="input" data-field="name" value="${esc(cat.name || '')}" placeholder="分类名称，如 AI / 邮箱 / 后台" maxlength="40">
            <button type="button" class="btn small" data-row-del title="删除该分类（应用回落未分类）">删除</button>
          </div>
          <div class="manage-row-sub">包含应用（一个应用只能属于一个分类）</div>
          ${this.appChecks(apps, selectedIds)}
        </div>`;
      },
      itemRow(item, apps, saved) {
        const ids = item.app_ids || [];
        return `
        <div class="manage-row" data-item-id="${esc(item.id)}" data-apps="${esc(ids.join(','))}" data-saved="${saved ? '1' : '0'}">
          <div class="manage-row-head">
            <input type="text" class="input" data-field="name" value="${esc(item.name || '')}" placeholder="启动器组名称，如 开始写作" maxlength="50">
            <button type="button" class="btn small" data-group-launch title="启动该组全部应用" ${saved && ids.length ? '' : 'disabled'}>▶ 启动</button>
            <button type="button" class="btn small" data-row-del title="删除该启动器组（应用保留）">删除</button>
          </div>
          <div class="manage-row-sub">包含应用（一键启动整组）</div>
          ${this.appChecks(apps, ids)}
        </div>`;
      },
      boards(cats, apps) {
        const list = apps || [];
        if (!cats.length && !list.length) {
          return `
          <div class="launcher-empty">
            <div class="launcher-empty-ico">${icon('zap', 34)}</div>
            <p>还没有应用和分类</p>
            <p class="muted-line">先点「＋ 新增应用」把常用应用、网址或文件夹加进来；再到「管理分类与启动器」新建分类板块。</p>
          </div>`;
        }
        const typeIcons = { app: 'monitor', url: 'link', folder: 'folder', file: 'file-text' };
        const tileIcon = (app) => {
          const value = String(app.icon || '');
          if (value.startsWith('data:')) return `<img src="${esc(value)}" alt="">`;
          if (value && ICONS[value]) return icon(value, 26);
          return icon(typeIcons[app.type] || 'file-text', 26);
        };
        const tile = (app) => {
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
        };
        const board = (id, name, items) => `
          <section class="card lc-board" data-cat="${esc(id)}">
            <div class="lc-board-head" title="点击展开 / 收起">
              <h3>${esc(name)}<span class="lc-board-count">${items.length}</span></h3>
              <span class="lc-chevron">${icon('chevron', 14)}</span>
            </div>
            <div class="lc-apps">${items.length
              ? items.map(tile).join('')
              : '<span class="lc-empty-tip">该分类暂无应用，新增应用时选择此分类即可归入</span>'}</div>
          </section>`;
        const known = new Set((cats || []).map((c) => c.id));
        let html = (cats || []).map((c) => board(c.id, c.name, list.filter((a) => (a.cat || '') === c.id))).join('');
        const loose = list.filter((a) => !a.cat || !known.has(a.cat));
        if (loose.length) html += board('__none', '未分类', loose);
        return html;
      },
    },
  };

  /* ================= 内容中心 / 摄影中心 / 学习中心 / 提醒 ================= */
  const content = {
    render() {
      return upcomingPage({
        ico: 'pen',
        title: '内容中心',
        desc: '这里将提供内容编辑与排版工具。',
      });
    },
  };
  const photo = {
    render() {
      return upcomingPage({
        ico: 'camera',
        title: '摄影中心',
        desc: '这里将帮助你管理从拍摄到发布的作品流程。',
      });
    },
  };
  const learn = {
    render() {
      return upcomingPage({
        ico: 'book',
        title: '学习中心',
        desc: '这里将汇集你的学习计划与练习内容。',
      });
    },
  };
  const reminders = {
    render() {
      return upcomingPage({
        ico: 'bell',
        title: '提醒',
        desc: '这里将帮助你查看和管理待办提醒。',
      });
    },
  };

  /* ================= 日历 ================= */
  const calendarLayout = {
    head() {
      return `
    <div class="assets-head cal-head">
      <div class="assets-intro">
        <p class="assets-kicker">CALENDAR</p>
        <p class="assets-desc">月视图浏览已同步的系统日程，点选日期查看当天安排；同步与新建事件由桌面端软件写入系统日历，浏览器只做展示。</p>
        <div class="scan-row">
          <span class="scan-dot is-idle" id="cal-dot"></span>
          <span id="cal-status">正在读取日程…</span>
        </div>
        <div class="cal-calendars" id="cal-calendars" hidden></div>
      </div>
      <div class="stat-block">
        <div class="st-label">日程</div>
        <div class="st-value" id="cal-total">—</div>
        <div class="st-muted">已缓存日程</div>
      </div>
      <div class="stat-block">
        <div class="st-label">今日</div>
        <div class="st-value" id="cal-today-count">—</div>
        <div class="st-muted">今天日程</div>
      </div>
    </div>`;
    },
    toolbar() {
      return `
    <div class="cal-toolbar">
      <div class="cal-nav">
        <button class="btn small" id="cal-prev" type="button" title="上个月">‹</button>
        <button class="btn small" id="cal-today" type="button">今天</button>
        <button class="btn small" id="cal-next" type="button" title="下个月">›</button>
      </div>
      <h2 class="cal-title" id="cal-title">—</h2>
      <div class="cal-spacer"></div>
      <button class="btn small" id="cal-new-event" type="button">＋ 新建事件</button>
      <button class="btn small primary-btn" id="cal-sync" type="button">${icon('refresh', 12)} 同步日程</button>
    </div>`;
    },
    grid() {
      return `<div class="calendar-grid" id="calendar-grid"></div>`;
    },
    detail() {
      return `
    <section class="card calendar-detail">
      <div class="cal-detail-head">
        <h3 id="detail-title">—</h3>
        <span class="cal-detail-count" id="detail-count"></span>
      </div>
      <div class="cal-events" id="cal-events"></div>
    </section>`;
    },
    eventModal() {
      return `
    <div class="theme-mask" id="cal-event-mask" hidden>
      <div class="modal-body" role="dialog" aria-modal="true" aria-labelledby="cev-heading">
        <div class="modal-head">
          <h3 id="cev-heading">新建事件</h3>
          <button class="modal-x" id="btn-cal-ev-close" type="button" title="关闭">✕</button>
        </div>
        <div class="form-row">
          <label for="cev-title">标题</label>
          <input class="input" id="cev-title" type="text" placeholder="事件标题" maxlength="200" autocomplete="off">
        </div>
        <div class="form-row form-row-2">
          <div>
            <label for="cev-start">开始时间</label>
            <input class="input" id="cev-start" type="datetime-local">
          </div>
          <div>
            <label for="cev-end">结束时间</label>
            <input class="input" id="cev-end" type="datetime-local">
          </div>
        </div>
        <div class="form-row">
          <label for="cev-calendar">写入日历</label>
          <input class="input" id="cev-calendar" type="text" placeholder="留空使用默认写入日历" maxlength="80" autocomplete="off">
        </div>
        <div class="form-row">
          <label for="cev-notes">备注</label>
          <textarea class="input" id="cev-notes" rows="3" placeholder="可选，最多 2000 字" maxlength="2000"></textarea>
        </div>
        <div class="form-row form-row-check">
          <label class="check-line">
            <input type="checkbox" id="cev-allday">
            <span>全天事件</span>
          </label>
        </div>
        <div class="modal-foot">
          <span class="modal-hint">事件直接写入系统日历，桌面端软件需在运行中</span>
          <button class="btn" id="btn-cev-cancel" type="button">取消</button>
          <button class="btn primary-btn" id="btn-cev-save" type="button">创建</button>
        </div>
      </div>
    </div>`;
    },
  };

  const calendar = {
    render(c) {
      const k = (c && c.layout) || calendarLayout;
      return `
    <div class="calendar-page">
      ${k.head()}${k.toolbar()}${k.grid()}${k.detail()}
    </div>
    ${k.eventModal ? k.eventModal() : ''}`;
    },
    c: {
      layout: calendarLayout,
      _dateKey(d) { return `${d.getFullYear()}-${d.getMonth()}-${d.getDate()}`; },
      _onDate(ev, d) {
        if (!ev.start) return false;
        const start = new Date(String(ev.start).replace(' ', 'T'));
        if (Number.isNaN(start.getTime())) return false;
        return this._dateKey(start) === this._dateKey(d);
      },
      title(cur) { return `${cur.getFullYear()} 年 ${cur.getMonth() + 1} 月`; },
      grid(cur, selected, events) {
        const key = (d) => this._dateKey(d);
        const on = (ev, d) => this._onDate(ev, d);
        let html = ['一', '二', '三', '四', '五', '六', '日']
          .map((w) => `<div class="cal-weekday">${w}</div>`).join('');
        const y = cur.getFullYear();
        const m = cur.getMonth();
        const lead = (new Date(y, m, 1).getDay() + 6) % 7;
        const daysInMonth = new Date(y, m + 1, 0).getDate();
        const today = new Date();
        const cell = (d, out) => {
          const dayEvents = events.filter((ev) => on(ev, d));
          const cls = ['cal-day'];
          if (out) cls.push('out');
          if (key(d) === key(today)) cls.push('today');
          if (selected && key(d) === key(selected)) cls.push('selected');
          const dots = dayEvents.length
            ? `<div class="cal-dots">${dayEvents.slice(0, 4).map(() => '<span class="cal-dot"></span>').join('')}${dayEvents.length > 4 ? '<span class="cal-more">…</span>' : ''}</div>`
            : '';
          const firstTitle = dayEvents.length
            ? `<div class="cal-day-title">${esc(dayEvents[0].title)}</div>`
            : '';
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
        let nd = 1;
        for (let i = lead + daysInMonth; i < totalCells; i += 1) html += cell(new Date(y, m + 1, nd++), true);
        return html;
      },
      detail(selected, events) {
        const fmtHM = (value) => {
          const d = value ? new Date(String(value).replace(' ', 'T')) : null;
          const ok = d && !Number.isNaN(d.getTime());
          return ok ? `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}` : '--';
        };
        const key = (d) => this._dateKey(d);
        if (!selected) {
          return { title: '请选择日期', count: '', html: '<div class="cal-empty">点击上方任意日期，查看该日日程</div>' };
        }
        const ymd = `${selected.getFullYear()} 年 ${selected.getMonth() + 1} 月 ${selected.getDate()} 日`;
        const dayEvents = events.filter((ev) => this._onDate(ev, selected));
        if (!dayEvents.length) {
          return { title: ymd, count: '共 0 条日程', html: '<div class="cal-empty">当天暂无日程</div>' };
        }
        const html = dayEvents.map((ev) => {
          let time;
          if (ev.all_day) {
            time = '全天';
          } else {
            const s = ev.start ? new Date(String(ev.start).replace(' ', 'T')) : null;
            const e = ev.end ? new Date(String(ev.end).replace(' ', 'T')) : null;
            if (!s || Number.isNaN(s.getTime())) time = '--';
            else if (e && !Number.isNaN(e.getTime()) && key(e) !== key(s)) time = fmtHM(ev.start);
            else time = e && !Number.isNaN(e.getTime()) ? `${fmtHM(ev.start)}–${fmtHM(ev.end)}` : fmtHM(ev.start);
          }
          const loc = ev.location ? `<div class="ev-sub">${icon('pin', 11)} ${esc(ev.location)}</div>` : '';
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
      },
    },
  };

  /* ================= 日志查看 ================= */
  const logs = {
    render() {
      return `
    <div class="logs-page">
      <div class="page-head">
        <h1>${icon('file-text')} 日志</h1>
        <p class="muted-sm">查看本地服务运行日志；页面每 5 秒自动刷新，可手动刷新或切换日志文件。</p>
      </div>
      <section class="card logs-card">
        <div class="logs-toolbar">
          <select id="log-file" class="log-select" aria-label="日志文件"></select>
          <span class="muted-sm" id="log-meta">等待读取…</span>
          <span class="logs-spacer"></span>
          <button class="btn small" id="log-refresh" type="button">${icon('refresh', 13)} 刷新</button>
        </div>
        <pre class="log-view" id="log-view">正在读取日志…</pre>
        <p class="muted-sm logs-note">仅显示最近日志；只读查看，不会修改日志文件。</p>
      </section>
    </div>`;
    },
  };

  /* ================= 404 ================= */
  const notfound = {
    render() {
      return `
    <div class="notfound">
      <div class="nf-orb"></div>
      <div class="nf-code">404</div>
      <h2>页面不存在</h2>
      <p class="muted-sm">你访问的页面不存在或尚未开发</p>
      <a class="btn primary-btn" href="/page/briefing.html">返回首页</a>
    </div>`;
    },
  };

  /* 供控制器 / theme.js 复用图标 */
  WayneView.icon = icon;
  WayneView.iconNames = Object.keys(ICONS);
  WayneView.typeIcon = typeIcon;

  WayneView.register('default', {
    shell,
    pages: { briefing, assets, launcher, content, photo, learn, calendar, reminders, logs, notfound },
    components: {
      assets: assets.c,
      launcher: launcher.c,
      calendar: calendar.c,
    },
  });
})();
