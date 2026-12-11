import { describeCode, hasCode, isRetryableStatus } from './errors.js';

export class NetError extends Error {
  constructor(message, { code = 'NETWORK', status = 0, retryable = false, payload = null } = {}) {
    super(message);
    this.name = 'NetError';
    this.code = code;
    this.status = status;
    this.retryable = retryable;
    this.payload = payload;
  }
}

export function hasNativeBridge() {
  return Boolean(globalThis.webkit?.messageHandlers?.net?.postMessage);
}

// file:// 页面直接 fetch 会带 Origin: null，真实接口通常会拒；交给原生 URLSession 发。
export function nativeFetch(url, options = {}) {
  if (!hasNativeBridge()) throw new Error('原生桥不可用');
  return new Promise((resolve, reject) => {
    const id = `n${Date.now().toString(36)}${Math.random().toString(36).slice(2, 8)}`;
    const pending = (globalThis.__driveframeNativePending = globalThis.__driveframeNativePending || {});
    const timer = setTimeout(() => {
      delete pending[id];
      reject(new Error('原生请求超时（20 秒）'));
    }, 20000);
    pending[id] = (status, text, error) => {
      clearTimeout(timer);
      if (!status && error) { reject(new Error(error)); return; }
      resolve({ ok: status >= 200 && status < 300, status, text: async () => text });
    };
    globalThis.webkit.messageHandlers.net.postMessage({
      id,
      url,
      method: options.method || 'GET',
      headers: options.headers || {},
      body: options.body ?? null,
    });
  });
}

function pickCode(data, status) {
  const raw = data?.err_resp?.code ?? data?.code ?? data?.errCode ?? data?.errorCode;
  return raw === undefined || raw === null ? `HTTP_${status}` : raw;
}
function pickMessage(data, status) {
  const err = data?.err_resp;
  return err?.msg ?? err?.desc ?? data?.message ?? data?.msg ?? data?.error ?? `HTTP ${status}`;
}

export function createClient({ baseUrl, token, fetchImpl, timeout = 8000, retries = 1, onEvent } = {}) {
  const root = String(baseUrl || '').trim().replace(/\/+$/, '');
  const doFetch = fetchImpl ?? (hasNativeBridge() ? nativeFetch : (...args) => fetch(...args));
  const emit = typeof onEvent === 'function' ? onEvent : () => {};

  async function once(path, { method = 'GET', body, form, headers: extraHeaders, signal } = {}) {
    if (!root) throw new NetError('未填写服务地址', { code: 'NO_BASE' });
    const started = Date.now();
    const base = { method, path, hasToken: Boolean(token) };
    emit({ phase: 'request', ...base, body, form });
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), timeout);
    const relay = () => controller.abort();
    if (signal) signal.addEventListener('abort', relay, { once: true });
    try {
      const headers = { Accept: 'application/json' };
      let payload;
      if (form !== undefined) {
        payload = new URLSearchParams();
        Object.entries(form).forEach(([key, value]) => {
          if (value !== undefined && value !== null) payload.append(key, String(value));
        });
        payload = payload.toString();
        headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=UTF-8';
      } else if (body !== undefined) {
        payload = JSON.stringify(body);
        headers['Content-Type'] = 'application/json';
      }
      if (token) headers.Authorization = `Bearer ${token}`;
      if (extraHeaders) Object.assign(headers, extraHeaders);
      const response = await doFetch(`${root}${path}`, {
        method,
        headers,
        body: payload,
        signal: controller.signal,
      });
      const text = await response.text();
      let data = null;
      if (text) {
        try { data = JSON.parse(text); } catch { data = { raw: text }; }
      }
      // MG 线路失败时仍返回 HTTP 200，错误放在 err_resp 里
      if (data && typeof data === 'object' && data.err_resp) {
        const code = data.err_resp.code ?? 'ERR_RESP';
        const reason = data.err_resp.msg || data.err_resp.desc || '请求被拒绝';
        emit({ phase: 'response', ...base, status: response.status, appCode: code, ms: Date.now() - started, ok: false, message: reason });
        throw new NetError(reason, { code, status: response.status, retryable: false, payload: data });
      }
      if (!response.ok) {
        const code = pickCode(data, response.status);
        const reason = hasCode(code) ? describeCode(code) : (pickMessage(data, response.status) || describeCode(code));
        emit({ phase: 'response', ...base, status: response.status, appCode: code, ms: Date.now() - started, ok: false });
        throw new NetError(reason, {
          code,
          status: response.status,
          retryable: isRetryableStatus(response.status),
          payload: data,
        });
      }
      emit({
        phase: 'response',
        ...base,
        status: response.status,
        appCode: data?.code ?? 0,
        ms: Date.now() - started,
        ok: true,
        keys: data && typeof data === 'object' ? Object.keys(data).slice(0, 10).join(',') : typeof data,
        dataKeys: data?.data && typeof data.data === 'object' ? Object.keys(data.data).slice(0, 12).join(',') : undefined,
      });
      return data;
    } catch (error) {
      if (error instanceof NetError) {
        if (!error.status) emit({ phase: 'response', ...base, status: 0, appCode: error.code, ms: Date.now() - started, ok: false });
        throw error;
      }
      if (error?.name === 'AbortError') {
        emit({ phase: 'response', ...base, status: 0, appCode: 'TIMEOUT', ms: Date.now() - started, ok: false });
        throw new NetError('请求超时（8 秒）', { code: 'TIMEOUT', retryable: true });
      }
      emit({ phase: 'response', ...base, status: 0, appCode: 'NETWORK', ms: Date.now() - started, ok: false });
      throw new NetError(`无法连接：${error?.message || '网络不可达'}`, { code: 'NETWORK', retryable: true });
    } finally {
      clearTimeout(timer);
      if (signal) signal.removeEventListener('abort', relay);
    }
  }

  async function request(path, options = {}) {
    let last;
    for (let attempt = 0; attempt <= retries; attempt++) {
      try { return await once(path, options); }
      catch (error) {
        last = error;
        if (!error.retryable || attempt === retries) throw error;
      }
    }
    throw last;
  }

  return {
    request,
    status() { return request('/api/v1/vehicle/status'); },
  };
}