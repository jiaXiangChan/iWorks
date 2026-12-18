/* 功能：Wayne OS 主题预热（首帧防闪变）
   实现：每页是独立 HTML，style.css 的 :root 默认是纸面工作台令牌；theme.js apply() 把当前
        主题的「已物化快照」（完整变量表 + css 路径 + 排版 id）写入 localStorage("wayne.themeBoot")。
        本脚本在每页 <head> 里 style.css 之后同步执行：首帧绘制前把快照直接写到 documentElement；
        没有有效快照（首次访问 / 换主题后旧快照失效）时回落默认纸面主题并注入 css/paper.css。
        同时给 html 挂 data-view-boot：首帧隐藏壳层与页面，等 theme.js 主题 CSS + 视图脚本就绪并
        重挂载后再移除；1.5s 兜底超时防止脚本异常把页面藏死。
   注意：快照 id 必须与 localStorage 当前主题 id 一致才生效；本脚本只负责首屏，后续以 theme.js apply() 为准。
   修改日期：2026-12-17
   修改内容：默认主题改为纸面工作台（paper），补充无快照 / 存储受限时的首屏兜底。 */
(function () {
  function ensureCss(href) {
    if (!href) return;
    if (document.querySelector('link[href="' + href + '"]')) return;
    var l = document.createElement('link');
    l.rel = 'stylesheet';
    l.href = href;
    document.head.appendChild(l);
  }

  function lockBoot() {
    document.documentElement.setAttribute('data-view-boot', '1');
    setTimeout(function () {
      document.documentElement.removeAttribute('data-view-boot');
    }, 1500);
  }

  function bootDefaultPaper() {
    document.documentElement.dataset.themeId = 'paper';
    document.documentElement.dataset.layoutId = 'paper';
    ensureCss('/css/paper.css');
    lockBoot();
  }

  try {
    var cur = localStorage.getItem('wayne.currentTheme') || '';
    var snap = JSON.parse(localStorage.getItem('wayne.themeBoot') || 'null');
    if (!snap || snap.id !== cur || !snap.vars) {
      bootDefaultPaper();
      return;
    }
    var s = document.documentElement.style;
    for (var k in snap.vars) s.setProperty(k, snap.vars[k]);
    document.documentElement.dataset.themeId = snap.id;
    var layoutId = snap.layoutId || 'default';
    document.documentElement.dataset.layoutId = layoutId;
    if (layoutId !== 'default') lockBoot();
    var seen = {};
    [snap.css, snap.viewCss].forEach(function (href) {
      if (!href || seen[href]) return;
      seen[href] = 1;
      ensureCss(href);
    });
  } catch (e) {
    try { bootDefaultPaper(); } catch (err) { /* 首屏预热失败由 theme.js apply() 纠正 */ }
  }
})();
