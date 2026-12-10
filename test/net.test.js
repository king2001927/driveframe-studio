import test from 'node:test';
import assert from 'node:assert/strict';
import { sanitizeToken, validateToken, maskToken, createTokenStore } from '../src/net/token.js';
import { describeCode, isAuthFailure } from '../src/net/errors.js';
import { createClient, NetError } from '../src/net/client.js';

function memoryStorage() {
  const map = new Map();
  return {
    getItem: key => (map.has(key) ? map.get(key) : null),
    setItem: (key, value) => map.set(key, String(value)),
    removeItem: key => map.delete(key),
    _map: map,
  };
}

test('sanitizeToken strips Bearer prefix and whitespace', () => {
  assert.equal(sanitizeToken('  Bearer abc.def-123  '), 'abc.def-123');
  assert.equal(sanitizeToken('bearer\tabc'), 'abc');
  assert.equal(sanitizeToken(null), '');
});

test('validateToken enforces length and charset', () => {
  assert.throws(() => validateToken(''), /请先粘贴令牌/);
  assert.throws(() => validateToken('short'), /长度不足/);
  assert.throws(() => validateToken('x'.repeat(5000)), /超过 4096/);
  assert.throws(() => validateToken('abc def ghi jkl mno'), /非法字符/);
  assert.equal(validateToken('demo-token-valid-0001'), 'demo-token-valid-0001');
});

test('maskToken keeps head and tail only', () => {
  assert.equal(maskToken('demo-token-valid-0001'), 'demo-t····0001');
  assert.equal(maskToken('abcdefgh'), 'ab····');
  assert.equal(maskToken(''), '');
});

test('token store saves, reads and clears', () => {
  const storage = memoryStorage();
  const store = createTokenStore(storage);
  assert.equal(store.read(), null);
  const record = store.save('Bearer demo-token-valid-0001');
  assert.equal(record.token, 'demo-token-valid-0001');
  assert.equal(store.read().token, 'demo-token-valid-0001');
  assert.match(store.ageDays().toFixed(4), /^0\.0000$/);
  store.clear();
  assert.equal(store.read(), null);
});

test('token store rejects invalid input without writing', () => {
  const storage = memoryStorage();
  const store = createTokenStore(storage);
  assert.throws(() => store.save('short'), /长度不足/);
  assert.equal(storage._map.size, 0);
});

test('error codes map to readable messages', () => {
  assert.match(describeCode(14101), /失效/);
  assert.match(describeCode(14102), /无效|权限/);
  assert.match(describeCode(14108), /过期/);
  assert.match(describeCode(99999), /99999/);
  assert.equal(describeCode(undefined), '未知错误');
  assert.equal(isAuthFailure(14101), true);
  assert.equal(isAuthFailure(500), false);
});

test('client returns parsed payload on success', async () => {
  const calls = [];
  const client = createClient({
    baseUrl: 'http://x/',
    token: 'demo-token-valid-0001',
    fetchImpl: async (url, options) => {
      calls.push({ url, auth: options.headers.Authorization });
      return { ok: true, status: 200, text: async () => JSON.stringify({ code: 0, data: { soc: 64 } }) };
    },
  });
  const payload = await client.status();
  assert.equal(payload.data.soc, 64);
  assert.equal(calls[0].url, 'http://x/api/v1/vehicle/status');
  assert.equal(calls[0].auth, 'Bearer demo-token-valid-0001');
});

test('client maps 401 + 14101 to a non-retryable NetError', async () => {
  let attempts = 0;
  const client = createClient({
    baseUrl: 'http://x',
    token: 'demo-token-expired',
    retries: 1,
    fetchImpl: async () => {
      attempts += 1;
      return { ok: false, status: 401, text: async () => JSON.stringify({ code: 14101, message: 'token 已失效' }) };
    },
  });
  await assert.rejects(client.status(), error => {
    assert.ok(error instanceof NetError);
    assert.equal(error.code, 14101);
    assert.equal(error.status, 401);
    assert.equal(error.retryable, false);
    return true;
  });
  assert.equal(attempts, 1);
});

test('client retries once on 500 then succeeds', async () => {
  let attempts = 0;
  const client = createClient({
    baseUrl: 'http://x',
    token: 't'.repeat(20),
    retries: 1,
    fetchImpl: async () => {
      attempts += 1;
      if (attempts === 1) return { ok: false, status: 500, text: async () => '{"code":"BOOM"}' };
      return { ok: true, status: 200, text: async () => '{"code":0,"data":{"soc":80}}' };
    },
  });
  const payload = await client.status();
  assert.equal(payload.data.soc, 80);
  assert.equal(attempts, 2);
});

test('client rejects missing base url before any fetch', async () => {
  let called = false;
  const client = createClient({ baseUrl: '', token: 't'.repeat(20), fetchImpl: async () => { called = true; } });
  await assert.rejects(client.status(), error => error.code === 'NO_BASE');
  assert.equal(called, false);
});