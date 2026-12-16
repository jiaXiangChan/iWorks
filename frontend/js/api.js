/* Wayne OS —— 浏览器工作台 API 封装
   约定：
   - 页面不持有访问令牌，鉴权走同源会话 Cookie（credentials: same-origin）；
   - 后端成功响应是裸 JSON 对象；失败时返回 {error:{code,message,details}} 信封；
   - 失败统一抛出 Error（message 取后端中文说明，附带 status / code），调用方只处理成功路径。 */

(function () {
  'use strict';

  async function request(path, options) {
    const opts = Object.assign({ credentials: 'same-origin', cache: 'no-store' }, options || {});
    const headers = Object.assign({}, opts.headers || {});
    if (opts.body !== undefined && headers['Content-Type'] === undefined) {
      headers['Content-Type'] = 'application/json';
    }
    opts.headers = headers;

    let response;
    try {
      response = await fetch(path, opts);
    } catch (networkError) {
      const error = new Error('无法连接本地服务');
      error.code = 'network_error';
      error.cause = networkError;
      throw error;
    }

    let payload = null;
    try {
      payload = await response.json();
    } catch (parseError) {
      payload = null;
    }

    if (!response.ok) {
      const envelope = payload && payload.error ? payload.error : {};
      const error = new Error(envelope.message || `请求失败（HTTP ${response.status}）`);
      error.status = response.status;
      error.code = envelope.code || '';
      error.details = envelope.details;
      throw error;
    }
    return payload;
  }

  function escapeHtml(value) {
    return String(value === null || value === undefined ? '' : value).replace(/[&<>"']/g, (ch) => ({
      '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;',
    }[ch]));
  }

  /* 轻提示：底部居中胶囊，2.6 秒自动消失；同一时刻只显示一条 */
  let toastTimer = null;
  function toast(message) {
    const text = String(message === null || message === undefined ? '' : message).trim();
    if (!text) return;
    let el = document.getElementById('toast');
    if (!el) {
      el = document.createElement('div');
      el.id = 'toast';
      el.className = 'toast';
      el.setAttribute('role', 'status');
      el.setAttribute('aria-live', 'polite');
      document.body.appendChild(el);
    }
    el.textContent = text;
    el.classList.add('is-visible');
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(() => el.classList.remove('is-visible'), 2600);
  }

  window.iworks = {
    api: request,
    toast: toast,
    escapeHtml: escapeHtml,
  };
})();
