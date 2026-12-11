import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizePhone, normalizeCode, createDeviceId, loginFields, sendCodeFields, createAuth, MG_PATHS } from '../src/net/auth.js';

test('normalizePhone accepts 11-digit mobiles and strips separators', () => {
  assert.equal(normalizePhone('13800138000'), '13800138000');
  assert.equal(normalizePhone('138 0013 8000'), '13800138000');
  assert.equal(normalizePhone('+86 138-0013-8000'), '13800138000');
});

test('normalizePhone rejects wrong length and bad prefix', () => {
  assert.throws(() => normalizePhone('1380013800'), /11 位/);
  assert.throws(() => normalizePhone('12800138000'), /号段/);
  assert.throws(() => normalizePhone(''), /11 位/);
});

test('normalizeCode accepts 4-8 digits only', () => {
  assert.equal(normalizeCode('123456'), '123456');
  assert.throws(() => normalizeCode('123'), /4–8 位/);
  assert.throws(() => normalizeCode('123456789'), /4–8 位/);
  assert.throws(() => normalizeCode('abcdef'), /4–8 位/);
});

test('createDeviceId keeps a valid id and mints 32 hex chars otherwise', () => {
  assert.equal(createDeviceId('ABC123def456'), 'ABC123def456');
  const made = createDeviceId('');
  assert.match(made, /^[0-9A-F]{32}$/);
});

test('loginFields carries the 13 MGControl keys', () => {
  const fields = loginFields({ phone: '13800138000', vcode: '123456', deviceId: 'ABC123def456' });
  assert.deepEqual(Object.keys(fields).sort(), [
    'appType', 'app_version', 'brandCode', 'deviceId', 'mobile_brand', 'mobile_type',
    'os_version', 'phone', 'phoneName', 'platformType', 'sid', 'uuid', 'vcode',
  ]);
  assert.equal(fields.appType, 'mgapp');
  assert.equal(fields.mobile_type, 'iOS');
  assert.equal(fields.brandCode, '2');
});

test('sendCodeFields maps captcha validation', () => {
  const fields = sendCodeFields({ phone: '13800138000', validation: 'v-token', captchaID: 'abc' });
  assert.equal(fields.mobilePhone, '13800138000');
  assert.equal(fields.NECaptchaValidate, 'v-token');
  assert.equal(fields.captchaId, 'abc');
  assert.equal(fields.brandCode, '2');
});

test('sendCode posts signed form data to the MG path', async () => {
  let captured;
  const auth = createAuth({
    baseUrl: 'https://mp.example.com',
    fetchImpl: async (url, options) => {
      captured = { url, headers: options.headers, body: options.body };
      return { ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { sid: 'sid-1' } }) };
    },
  });
  const result = await auth.sendCode({ phone: '13800138000', validation: 'v1' });
  assert.equal(captured.url, `https://mp.example.com${MG_PATHS.sendCode}`);
  assert.match(captured.headers['Content-Type'], /x-www-form-urlencoded/);
  assert.match(captured.body, /mobilePhone=13800138000/);
  assert.equal(captured.headers.appType, 'mgapp');
  assert.match(captured.headers.signature, /^[A-Za-z0-9_-]+$/);
  assert.ok(captured.headers.timestamp.length === 13);
  assert.equal(result.ok, true);
  assert.equal(result.sid, 'sid-1');
});

test('verify returns token and sends token header on device registration', async () => {
  const calls = [];
  const auth = createAuth({
    baseUrl: 'https://mp.example.com',
    fetchImpl: async (url, options) => {
      calls.push({ url, headers: options.headers });
      return { ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { token: 'mg-token-1234567890', list: [{ vin: 'LSJ1' }] } }) };
    },
  });
  const result = await auth.verify({ phone: '13800138000', vcode: '123456', deviceId: 'ABC123def456' });
  assert.equal(result.token, 'mg-token-1234567890');
  assert.equal(calls[0].url, `https://mp.example.com${MG_PATHS.login}`);
  await auth.registerDevice({ token: result.token, deviceId: 'ABC123def456' });
  assert.equal(calls[1].headers.token, 'mg-token-1234567890');
  const list = await auth.vehicles({ token: result.token });
  assert.equal(list.length, 1);
});

test('verify rejects payload without a token field', async () => {
  const auth = createAuth({
    baseUrl: 'https://mp.example.com',
    fetchImpl: async () => ({ ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { sid: 'x' } }) }),
  });
  await assert.rejects(auth.verify({ phone: '13800138000', vcode: '123456', deviceId: 'ABC123def456' }), /没有令牌/);
});
