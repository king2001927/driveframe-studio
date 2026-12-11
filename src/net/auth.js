import { createClient } from './client.js';
import { mgHeaders, MG_APP_TYPE } from './mgsign.js';

export const MG_BASE = 'https://mp.ebanma.com';
export const MG_APP_VERSION = '0.91.12';

// 公开安装包内随包的登录参数（MGControl-Login-Configuration.json）
export const MG_DEFAULT_CONFIG = {
  appType: MG_APP_TYPE,
  accountSigningKey: '7348a8950be64ed280e88ce9',
  vehicleSigningKey: '7348a8950be64ed280e88ce9',
  captchaID: 'b4800c43901c4113856a95938560ae0a',
};

export const MG_PATHS = {
  sendCode: '/app-mp/uais/1.1/graphicVerificationV2',
  login: '/app-mp/uais/1.0/quickLoginByVcodeV2',
  registerDevice: '/app-mp/user/1.0/registDeviceIdV2',
  vehicles: '/app-mp/user/1.0/findSimpleBoundVehicleList',
  exchange: '/app-mp/user/1.1/getOutSideServiceToken',
  status: '/app-mp/vp/1.2/getVehicleStatus',
};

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

export function createDeviceId(existing) {
  if (existing && /^[A-Za-z0-9._-]{8,64}$/.test(existing)) return existing;
  const bytes = new Uint8Array(16);
  const cryptoObj = globalThis.crypto;
  if (cryptoObj?.getRandomValues) cryptoObj.getRandomValues(bytes);
  else for (let i = 0; i < 16; i += 1) bytes[i] = Math.floor(Math.random() * 256);
  return [...bytes].map(byte => byte.toString(16).padStart(2, '0')).join('').toUpperCase();
}

// MGControl 的 13 个登录字段。顺序即序列化顺序，签名时原样参与。
export function deviceOSVersion() {
  const ua = String(globalThis.navigator?.userAgent || '');
  const match = ua.match(/OS (\d+)_(\d+)/);
  return match ? `${match[1]}.${match[2]}` : '16.6';
}

export function loginFields({ phone, vcode, sid = '', deviceId, phoneName = 'iPhone', appVersion = MG_APP_VERSION, appType = MG_APP_TYPE, osVersion = deviceOSVersion() }) {
  return {
    uuid: deviceId,
    mobile_type: 'iOS',
    phone,
    mobile_brand: 'Apple',
    app_version: appVersion,
    deviceId,
    phoneName,
    vcode,
    appType,
    sid,
    platformType: 'iOS',
    brandCode: '2',
    os_version: osVersion,
  };
}

export function sendCodeFields({ phone, validation = '', captchaID }) {
  return {
    mobilePhone: phone,
    NECaptchaValidate: validation,
    captchaId: captchaID,
    brandCode: '2',
  };
}


// 服务端把令牌放在哪一层并不固定，这里做一次有界的深度查找
export function findToken(payload) {
  const skip = new Set(['signedPath', 'appType', 'signature', 'captchaId']);
  const walk = (node, depth) => {
    if (!node || typeof node !== 'object' || depth > 5) return null;
    for (const [key, value] of Object.entries(node)) {
      if (skip.has(key)) continue;
      if (typeof value === 'string' && value.length >= 16 && /token|ticket/i.test(key)) return value;
      const nested = walk(value, depth + 1);
      if (nested) return nested;
    }
    return null;
  };
  return walk(payload, 0);
}

function shapeOf(payload) {
  if (!payload || typeof payload !== 'object') return String(payload).slice(0, 40);
  return Object.keys(payload).slice(0, 10).join(',');
}

export function createAuth({ baseUrl = MG_BASE, fetchImpl, timeout = 12000, onEvent, config = MG_DEFAULT_CONFIG } = {}) {
  const client = createClient({ baseUrl, fetchImpl, timeout, retries: 0, onEvent });

  function signedCall(path, fields, { token, signingKey = config.accountSigningKey } = {}) {
    const dataJSON = JSON.stringify(fields);
    const headers = mgHeaders({ signedPath: path, dataJSON, signingKey, appType: config.appType });
    if (token) headers.token = token;
    return client.request(path, { method: 'POST', form: fields, headers });
  }

  // 登录响应不含令牌时，按 MG 的流程再换一次
  function exchangeFields(loginData) {
    const fields = { appType: config.appType, platformType: 'iOS' };
    Object.entries(loginData || {}).forEach(([key, value]) => {
      if (typeof value === 'string' || typeof value === 'number') fields[key] = value;
    });
    return fields;
  }

  return {
    config,
    paths: MG_PATHS,
    async sendCode({ phone, validation = '' }) {
      const payload = await signedCall(MG_PATHS.sendCode, sendCodeFields({ phone: normalizePhone(phone), validation, captchaID: config.captchaID }));
      const data = payload?.data ?? payload ?? {};
      return { ok: payload?.code === 0 || payload?.code === '0', raw: payload, sid: data.sid ?? null };
    },
    async verify({ phone, vcode, sid = '', deviceId }) {
      const fields = loginFields({ phone: normalizePhone(phone), vcode: normalizeCode(vcode), sid, deviceId });
      const payload = await signedCall(MG_PATHS.login, fields);
      const data = payload?.data ?? payload ?? {};
      let token = findToken(payload);
      let exchanged = null;
      if (!token && data && typeof data === 'object') {
        const fieldsForExchange = exchangeFields(data);
        exchanged = await signedCall(MG_PATHS.exchange, fieldsForExchange, { signingKey: config.vehicleSigningKey || config.accountSigningKey });
        token = findToken(exchanged);
      }
      if (!token) {
        const inner = data && typeof data === 'object' ? Object.keys(data).slice(0, 12).join(',') : '';
        throw new Error(`登录返回里没有令牌字段（顶层：${shapeOf(payload)}${inner ? `；data：${inner}` : ''}）`);
      }
      return { token, raw: payload, exchanged, fields };
    },
    async registerDevice({ token, deviceId, phoneName = 'iPhone' }) {
      const payload = await signedCall(MG_PATHS.registerDevice, {
        deviceId,
        mobile_type: 'iOS',
        phoneName,
        appType: config.appType,
        platformType: 'iOS',
      }, { token });
      return payload;
    },
    async vehicleStatus({ token, vin }) {
      const payload = await signedCall(MG_PATHS.status, { vin, appType: config.appType, platformType: 'iOS' }, { token });
      return payload?.data ?? payload ?? {};
    },
    async vehicles({ token }) {
      const payload = await signedCall(MG_PATHS.vehicles, { appType: config.appType, platformType: 'iOS' }, { token });
      const data = payload?.data ?? payload ?? {};
      const list = data.list ?? data.vehicles ?? data.rows ?? [];
      return Array.isArray(list) ? list : [];
    },
  };
}