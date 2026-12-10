import { createClient } from './client.js';

export function normalizePhone(raw) {
  let digits = String(raw ?? '').replace(/\D/g, '');
  if (digits.length === 13 && digits.startsWith('86')) digits = digits.slice(2);
  if (digits.length !== 11) throw new Error('手机号需为 11 位数字');
  if (!/^1[3-9]/.test(digits)) throw new Error('手机号段不合法，需以 13–19 开头');
  return digits;
}

export function normalizeCode(raw) {
  const digits = String(raw ?? '').replace(/\D/g, '');
  if (!/^\d{4,8}$/.test(digits)) throw new Error('验证码需为 4–8 位数字');
  return digits;
}

export function createAuth({ baseUrl, fetchImpl, timeout = 8000, onEvent } = {}) {
  const client = createClient({ baseUrl, fetchImpl, timeout, retries: 0, onEvent });
  return {
    async sendCode(phone) {
      const body = { phone: normalizePhone(phone), appType: '[appType]', sid: '' };
      const payload = await client.request('/api/v1/auth/sms/send', { method: 'POST', body });
      const data = payload?.data ?? payload ?? {};
      return { sid: data.sid ?? null, expiresIn: Number(data.expiresIn) || 60 };
    },
    async verify({ phone, vcode, sid }) {
      const body = { phone: normalizePhone(phone), vcode: normalizeCode(vcode), sid: sid || '' };
      const payload = await client.request('/api/v1/auth/sms/verify', { method: 'POST', body });
      const data = payload?.data ?? payload ?? {};
      const token = data.token ?? payload?.token;
      if (!token) throw new Error('登录返回里没有令牌字段');
      return { token, expiresAt: data.expiresAt ?? null };
    },
  };
}