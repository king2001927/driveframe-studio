// MGControl 线路签名：HMAC-SHA256 后转 base64url（去填充）。
// 纯 JS 实现，脱离 Web Crypto 也能跑，file:// 与 Node 都能用。

const K = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

const rotr = (x, n) => (x >>> n) | (x << (32 - n));

function utf8Bytes(text) {
  const encoded = unescape(encodeURIComponent(String(text)));
  const out = new Uint8Array(encoded.length);
  for (let i = 0; i < encoded.length; i += 1) out[i] = encoded.charCodeAt(i);
  return out;
}

function bytesToUtf8(bytes) {
  let text = '';
  for (const byte of bytes) text += String.fromCharCode(byte);
  return decodeURIComponent(escape(text));
}

function sha256(bytes) {
  const input = bytes instanceof Uint8Array ? bytes : utf8Bytes(bytes);
  const length = input.length;
  const blocks = ((length + 9) >>> 6) + 1;
  const total = blocks * 64;
  const buffer = new Uint8Array(total);
  buffer.set(input);
  buffer[length] = 0x80;
  const bitLength = length * 8;
  const view = new DataView(buffer.buffer);
  view.setUint32(total - 8, Math.floor(bitLength / 0x100000000));
  view.setUint32(total - 4, bitLength >>> 0);

  const H = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
  const w = new Uint32Array(64);

  for (let block = 0; block < blocks; block += 1) {
    for (let i = 0; i < 16; i += 1) w[i] = view.getUint32(block * 64 + i * 4);
    for (let i = 16; i < 64; i += 1) {
      const s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      const s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) >>> 0;
    }
    let [a, b, c, d, e, f, g, h] = H;
    for (let i = 0; i < 64; i += 1) {
      const S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      const ch = (e & f) ^ (~e & g);
      const t1 = (h + S1 + ch + K[i] + w[i]) >>> 0;
      const S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      const maj = (a & b) ^ (a & c) ^ (b & c);
      const t2 = (S0 + maj) >>> 0;
      h = g; g = f; f = e; e = (d + t1) >>> 0;
      d = c; c = b; b = a; a = (t1 + t2) >>> 0;
    }
    H[0] = (H[0] + a) >>> 0; H[1] = (H[1] + b) >>> 0; H[2] = (H[2] + c) >>> 0; H[3] = (H[3] + d) >>> 0;
    H[4] = (H[4] + e) >>> 0; H[5] = (H[5] + f) >>> 0; H[6] = (H[6] + g) >>> 0; H[7] = (H[7] + h) >>> 0;
  }

  const out = new Uint8Array(32);
  const outView = new DataView(out.buffer);
  H.forEach((value, index) => outView.setUint32(index * 4, value));
  return out;
}

function hmacSha256(keyBytes, messageBytes) {
  const key = keyBytes.length > 64 ? sha256(keyBytes) : keyBytes;
  const block = new Uint8Array(64);
  block.set(key);
  const inner = new Uint8Array(64 + messageBytes.length);
  const outer = new Uint8Array(96);
  for (let i = 0; i < 64; i += 1) {
    inner[i] = block[i] ^ 0x36;
    outer[i] = block[i] ^ 0x5c;
  }
  inner.set(messageBytes, 64);
  outer.set(sha256(inner), 64);
  return sha256(outer);
}

const B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

function base64url(bytes) {
  let out = '';
  for (let i = 0; i < bytes.length; i += 3) {
    const a = bytes[i];
    const b = bytes[i + 1];
    const c = bytes[i + 2];
    out += B64[a >>> 2];
    out += B64[((a & 3) << 4) | ((b ?? 0) >>> 4)];
    if (b !== undefined) out += B64[((b & 15) << 2) | ((c ?? 0) >>> 6)];
    if (c !== undefined) out += B64[c & 63];
  }
  return out;
}

function hex(bytes) {
  return [...bytes].map(byte => byte.toString(16).padStart(2, '0')).join('');
}

const MG_APP_TYPE = 'mgapp';

// 待签字符串 = 五个元素按字典序排序后直接拼接，无分隔符。
function signingPayload({ appType = MG_APP_TYPE, timestamp, signedPath, dataJSON, signingKey }) {
  return [appType, String(timestamp), signedPath, dataJSON, signingKey]
    .slice()
    .sort()
    .join('');
}

function signMg(params) {
  const payload = signingPayload(params);
  const digest = hmacSha256(utf8Bytes(params.signingKey), utf8Bytes(payload));
  return base64url(digest);
}

function mgHeaders({ signedPath, dataJSON, signingKey, appType = MG_APP_TYPE, now = Date.now() }) {
  const timestamp = String(now);
  return {
    appType,
    timestamp,
    signedPath,
    signature: signMg({ appType, timestamp, signedPath, dataJSON, signingKey }),
  };
}

globalThis.MGFusionSign = { signMg, mgHeaders, signingPayload, MG_APP_TYPE, utf8Bytes, sha256, hmacSha256, base64url, hex };
