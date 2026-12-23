/* 功能：iWorks 工作台 API 客户端（所有页面共用）
   约定（沿用原项目 api() 返回形态，适配 iWorks 后端错误信封）：
   - 页面不持有访问令牌，鉴权走同源会话 Cookie（credentials: same-origin）；
   - 成功返回 { ok: true, ...payload }；失败返回 { ok: false, error: 中文说明, status, code }；
   - 调用方只处理业务分支，不直接处理 fetch 异常。
   修改日期：2026-12-17
   修改内容：从旧前端 Promise/throw 封装切换为原项目的 { ok } 返回约定，并补齐资产 / 启动器 / 日历接口表。 */

async function api(path, opts = {}) {
  const options = Object.assign({ credentials: 'same-origin', cache: 'no-store' }, opts);
  const headers = Object.assign({}, options.headers || {});
  if (options.body !== undefined && headers['Content-Type'] === undefined) {
    headers['Content-Type'] = 'application/json';
  }
  options.headers = headers;

  let res;
  try {
    res = await fetch(path, options);
  } catch (e) {
    return { ok: false, error: '无法连接本地服务', code: 'network_error' };
  }

  let payload = null;
  try {
    payload = await res.json();
  } catch (e) {
    payload = null;
  }

  if (!res.ok) {
    const envelope = payload && payload.error ? payload.error : {};
    return {
      ok: false,
      error: envelope.message || `请求失败（HTTP ${res.status}）`,
      status: res.status,
      code: envelope.code || '',
      details: envelope.details,
    };
  }
  if (payload && typeof payload === 'object' && !Array.isArray(payload)) {
    return Object.assign({ ok: true }, payload);
  }
  return { ok: true, data: payload };
}

const WayneAPI = {
  health: () => api('/api/health'),

  /* 数字资产（资产中心） */
  stats: () => api('/api/assets/stats'),
  meta: () => api('/api/assets/meta'),
  notesList: () => api('/api/assets/notes'),
  list: (type = '', page = 1, pageSize = 200) =>
    api(`/api/assets?type=${encodeURIComponent(type)}&page=${page}&pageSize=${pageSize}`),
  content: (id) => api(`/api/assets/${encodeURIComponent(id)}/content`),
  noteGet: (id) => api(`/api/assets/${encodeURIComponent(id)}/note`),
  notePut: (id, content) =>
    api(`/api/assets/${encodeURIComponent(id)}/note`, {
      method: 'PUT',
      body: JSON.stringify({ content }),
    }),
  open: (id) => api(`/api/assets/${encodeURIComponent(id)}/open`, { method: 'POST' }),
  scan: () => api('/api/assets/scan', { method: 'POST' }),

  /* 系统日历（浏览器只读缓存，同步 / 新建由桌面端代理执行） */
  calendarEvents: () => api('/api/calendar/events'),
  calendarSync: () =>
    api('/api/calendar/sync', { method: 'POST', body: JSON.stringify({}) }),
  calendarCreateEvent: (body) =>
    api('/api/calendar/events', { method: 'POST', body: JSON.stringify(body) }),

  /* 日志查看（/log 页面） */
  logFiles: () => api('/api/logs/files'),
  logContent: (name = 'backend.log', lines = 400) =>
    api(`/api/logs?name=${encodeURIComponent(name)}&lines=${lines}`),
};

const LauncherAPI = {
  list: () => api('/api/launchers'),
  create: (data) => api('/api/launchers', { method: 'POST', body: JSON.stringify(data) }),
  update: (id, data) =>
    api(`/api/launchers/${encodeURIComponent(id)}`, { method: 'PUT', body: JSON.stringify(data) }),
  remove: (id) => api(`/api/launchers/${encodeURIComponent(id)}`, { method: 'DELETE' }),
  /* 分类标签 + 启动器组整表保存 */
  bulkSave: (data) => api('/api/launchers', { method: 'PUT', body: JSON.stringify(data) }),
  launch: (id) =>
    api(`/api/launchers/${encodeURIComponent(id)}/launch`, { method: 'POST', body: '{}' }),
  launchItem: (id, index) =>
    api(`/api/launchers/${encodeURIComponent(id)}/items/${index}/launch`, {
      method: 'POST',
      body: '{}',
    }),
  /* 应用池（分类板块与启动器组只存应用 id 引用） */
  createApp: (data) =>
    api('/api/launcher-apps', { method: 'POST', body: JSON.stringify(data) }),
  updateApp: (id, data) =>
    api(`/api/launcher-apps/${encodeURIComponent(id)}`, {
      method: 'PUT',
      body: JSON.stringify(data),
    }),
  removeApp: (id) =>
    api(`/api/launcher-apps/${encodeURIComponent(id)}`, { method: 'DELETE' }),
  launchApp: (id) =>
    api(`/api/launcher-apps/${encodeURIComponent(id)}/launch`, { method: 'POST', body: '{}' }),
  fetchIcon: (url) =>
    api('/api/launcher-apps/fetch-icon', { method: 'POST', body: JSON.stringify({ url }) }),
};
