/* 功能：纸面工作台视图模块（默认排版）
   职责：注册 WayneView "paper" 命名空间，只覆写壳层：
        - shell：88px Space Rail（图标 + 竖排短标签）+ 细顶栏（品牌左 / 操作右）；
        - 顶栏保留 app.js 依赖的 #btn-refresh / #btn-theme 钩子；
        - 页面骨架与组件模板全部回落 views/default/view.js，纸面任务可由后续主题单独覆写。
   注意：本文件只做「数据 → HTML 字符串」，不写样式；视觉规则由 css/paper.css 按
        html[data-layout-id="paper"] 隔离提供。品牌位按 iWorks 规范输出 IWORKS，不含个人署名。
   修改日期：2026-12-17
   修改内容：沿用原项目 Space Rail 壳层结构，按 iWorks 规范调整品牌位与导航短标签。 */
(function () {
  'use strict';

  const NAVS = [
    { id: 'briefing', ico: 'home', label: '今天', href: '/page/briefing.html' },
    { id: 'launcher', ico: 'zap', label: '启动器', href: '/page/launcher.html' },
    { id: 'assets', ico: 'layers', label: '资产', href: '/page/assets.html' },
    { id: 'content', ico: 'pen', label: '内容', href: '/page/content.html' },
    { id: 'photo', ico: 'camera', label: '摄影', href: '/page/photo.html' },
    { id: 'learn', ico: 'book', label: '学习', href: '/page/learn.html' },
    { id: 'calendar', ico: 'calendar', label: '日程', href: '/page/calendar.html' },
    { id: 'reminders', ico: 'bell', label: '提醒', href: '/page/reminders.html' },
  ];

  function shell(activePage) {
    const ic = WayneView.icon;
    return `
    <aside class="rail">
      <nav class="rail-nav" aria-label="主导航">
        ${NAVS.map((n) => `
        <a class="rail-item ${n.id === activePage ? 'active' : ''}" href="${n.href}" title="${n.label}">
          ${ic(n.ico, 20)}<span>${n.label}</span>
        </a>`).join('')}
      </nav>
      <div class="rail-foot" title="IWORKS">
        <div class="name">IWORKS</div>
        <div class="motto">WORKBENCH</div>
      </div>
    </aside>
    <header class="ptopbar">
      <div class="pbrand">
        <div class="pbrand-logo">${ic('layers', 18)}</div>
        <div class="pbrand-text">
          <div class="pbrand-name">IWORKS</div>
          <div class="pbrand-tagline">LOCAL WORKBENCH</div>
        </div>
      </div>
      <div class="ptopbar-actions">
        <button class="icon-btn" id="btn-refresh" title="刷新" type="button">${ic('refresh', 16)}</button>
        <button class="icon-btn" id="btn-theme" title="主题" type="button">${ic('palette', 16)}</button>
      </div>
    </header>`;
  }

  WayneView.register('paper', { shell });
})();
