import test from 'node:test';
import assert from 'node:assert/strict';
import { normalizePhone, normalizeCode, createAuth } from '../src/net/auth.js';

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
  assert.equal(normalizeCode('1234'), '1234');
  assert.throws(() => normalizeCode('123'), /4–8 位/);
  assert.throws(() => normalizeCode('123456789'), /4–8 位/);
  assert.throws(() => normalizeCode('abcdef'), /4–8 位/);
});

test('sendCode posts phone and returns sid', async () => {
  let captured;
  const auth = createAuth({
    baseUrl: 'http://x',
    fetchImpl: async (url, options) => {
      captured = { url, body: JSON.parse(options.body) };
      return { ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { sid: 'sid-1', expiresIn: 60 } }) };
    },
  });
  const result = await auth.sendCode('138-0013-8000');
  assert.equal(captured.url, 'http://x/api/v1/auth/sms/send');
  assert.equal(captured.body.phone, '13800138000');
  assert.equal(result.sid, 'sid-1');
  assert.equal(result.expiresIn, 60);
});

test('verify returns token and surfaces business error', async () => {
  const ok = createAuth({
    baseUrl: 'http://x',
    fetchImpl: async () => ({ ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { token: 'demo-token-valid-0001' } }) }),
  });
  const result = await ok.verify({ phone: '13800138000', vcode: '123456' });
  assert.equal(result.token, 'demo-token-valid-0001');

  const bad = createAuth({
    baseUrl: 'http://x',
    fetchImpl: async () => ({ ok: false, status: 401, text: async () => JSON.stringify({ code: 10500, message: '验证码错误' }) }),
  });
  await assert.rejects(bad.verify({ phone: '13800138000', vcode: '000000' }), error => {
    assert.equal(error.code, 10500);
    assert.match(error.message, /验证码/);
    return true;
  });
});

test('verify rejects payload without a token field', async () => {
  const auth = createAuth({
    baseUrl: 'http://x',
    fetchImpl: async () => ({ ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { sid: 'x' } }) }),
  });
  await assert.rejects(auth.verify({ phone: '13800138000', vcode: '123456' }), /没有令牌/);
});