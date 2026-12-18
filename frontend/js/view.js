/* Wayne OS - 视图层基础设施（方案 B：视图模块化 + 主题覆写）
 *
 * 职责：
 * - 主题视图注册表：每个主题可注册 { shell, pages, components } 命名空间
 * - 默认兜底：解析视图时「当前主题覆写 → default 主题兜底」逐级回落，
 *   新增组件只需在 default 实现一次，其他主题自动有兜底
 * - 挂载：把 shell 渲染进 #app-shell、页面骨架渲染进 #page-root
 * - 主题变更订阅：theme.js 切换到「不同视图模块」的主题时通知控制器重渲染
 *
 * 约定：视图函数只做「数据 → HTML 字符串」，不 fetch、不存状态；
 *       业务逻辑在 www/js/controllers/ 下，事件用 #page-root 级事件委托绑定，
 *       因此骨架/列表重渲染不需要重新绑事件。
 * 修改 2026-09-06 00:04:00：骨架签名升级为 skeleton(c)——mount 把合并后的组件集
 *       传给骨架，主题视图可用 c.cards.xxx() 重排/复用 default 卡片；
 *       merged 对「两侧均为普通对象」的键多合并一层（cards 卡片集按卡覆写）。
 */
(function () {
  "use strict";

  const registry = {};          // themeId -> { shell, pages, components }
  let activeThemeId = "default";
  let currentPageId = "";
  const changeListeners = [];

  function register(themeId, namespace) {
    registry[themeId] = namespace || {};
  }

  function setTheme(themeId) {
    activeThemeId = registry[themeId] ? themeId : "default";
  }

  /* 命名空间合并：active 覆写 default（pages/components 各自按页合并；
   * 值若两侧都是普通对象（如 components.briefing.cards 卡片集）再展开合并一层，
   * 让主题能只覆写其中一张卡，其余卡片自动回落 default） */
  function merged(kind, key) {
    const def = (registry.default && registry.default[kind]) || {};
    const act = (registry[activeThemeId] && registry[activeThemeId][kind]) || {};
    const merge1 = (a, b) => {
      const out = { ...a };
      for (const k in b) {
        const dv = a[k], av = b[k];
        out[k] = (dv && av && typeof dv === "object" && typeof av === "object" && !Array.isArray(av))
          ? { ...dv, ...av }
          : av;
      }
      return out;
    };
    if (key) return merge1(def[key] || {}, act[key] || {});
    return merge1(def, act);
  }

  /* 解析某页面的视图：{ skeleton, c } —— c 为该页组件集（默认兜底）；
   * mount 会把 c 传给 skeleton(c)，主题骨架即可用 c.cards.xxx() 重组卡片 */
  function use(pageId) {
    return {
      skeleton: merged("pages", pageId).render || (() => ""),
      c: merged("components", pageId),
    };
  }

  function shellHtml(activePage) {
    const def = (registry.default && registry.default.shell) || (() => "");
    const act = registry[activeThemeId] && registry[activeThemeId].shell;
    return (act || def)(activePage);
  }

  /* 挂载：shell → #app-shell，页面骨架 → #page-root（均同步渲染） */
  function mount(pageId) {
    currentPageId = pageId || currentPageId || "";
    const shell = document.getElementById("app-shell");
    const root = document.getElementById("page-root");
    if (shell) shell.innerHTML = shellHtml(currentPageId);
    if (root) {
      const v = use(currentPageId);
      root.innerHTML = v.skeleton(v.c);
    }
  }

  function onThemeChange(fn) {
    if (typeof fn === "function") changeListeners.push(fn);
  }

  function emitThemeChange() {
    for (const fn of changeListeners) {
      try { fn(); } catch (e) { console.error("[view] 主题变更回调失败", e); }
    }
  }

  // 导出收敛：shellHtml/pageId/themeId 仅模块内部使用（2026-09-12 体检移除孤儿导出）
  window.WayneView = {
    register, setTheme, use, mount, onThemeChange, emitThemeChange,
  };
})();
