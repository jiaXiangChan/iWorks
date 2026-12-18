/* 功能：墨面顶栏视图模块（无侧栏、仅一条悬浮顶栏的排版）
   职责：注册 WayneView "topbar" 命名空间，只覆写 shell（页面 / 组件全部回落 default）：
        - 无侧栏，只有一条不贴边的奶油圆角浮条（观感见 css/topbar.css，tb- 命名空间）；
        - 左：「菜单」胶囊——悬停 / 键盘 focus 时横向展开为全部导航项；
        - 中：产品图形标记（点击回到首页；浏览器不承载系统设置）；
        - 右：刷新 / 主题两枚图标钮 + CTA「我们开始工作吧」（→ 启动器）。
        - app.js 依赖的 #btn-refresh / #btn-theme 钩子原样保留。
   注意：本文件只做「数据 → HTML 字符串」，不写样式。
   修改日期：2026-12-17
   修改内容：按 iWorks 规范移除个人首字母与系统设置入口，导航 id 与默认视图对齐。 */
(function () {
  'use strict';

  const NAVS = [
    { id: 'briefing', label: '今天', href: '/page/briefing.html' },
    { id: 'launcher', label: '启动器', href: '/page/launcher.html' },
    { id: 'assets', label: '资产', href: '/page/assets.html' },
    { id: 'content', label: '内容', href: '/page/content.html' },
    { id: 'photo', label: '摄影', href: '/page/photo.html' },
    { id: 'learn', label: '学习', href: '/page/learn.html' },
    { id: 'calendar', label: '日程', href: '/page/calendar.html' },
    { id: 'reminders', label: '提醒', href: '/page/reminders.html' },
  ];

  function shell(activePage) {
    const ic = WayneView.icon;
    return `
    <header class="tb-bar">
      <nav class="tb-menu" aria-label="主导航">
        <span class="tb-menu-label">菜单</span>
        <span class="tb-menu-nav">
          ${NAVS.map((n) => `<a class="${n.id === activePage ? 'active' : ''}" href="${n.href}" title="${n.label}">${n.label}</a>`).join('')}
        </span>
      </nav>
      <a class="tb-mark" href="/page/briefing.html" title="IWORKS">${ic('layers', 18)}</a>
      <div class="tb-right">
        <button class="tb-icon-btn" id="btn-refresh" title="刷新" type="button">${ic('refresh', 15)}</button>
        <button class="tb-icon-btn" id="btn-theme" title="主题" type="button">${ic('palette', 15)}</button>
        <a class="tb-cta" href="/page/launcher.html" title="一键进入工作状态">我们开始工作吧</a>
      </div>
    </header>`;
  }

  WayneView.register('topbar', { shell });
})();
