// 手工令牌存储。storage 可注入，便于在 Node 里测试。
export const TOKEN_KEY = 'driveframe.session.token.v1';

export function sanitizeToken(raw) {
  return String(raw ?? '')
    .trim()
    .replace(/^bearer\s+/i, '')
    .replace(/\s+/g, '');
}

export function validateToken(token) {
  if (!token) throw new Error('请先粘贴令牌');
  if (token.length < 16) throw new Error('令牌长度不足 16 位，可能粘贴不完整');
  if (token.length > 4096) throw new Error('令牌超过 4096 位，检查是否贴进了整段抓包');
  if (!/^[A-Za-z0-9._~+/=-]+$/.test(token)) throw new Error('令牌含非法字符，只接受字母数字和 . _ ~ + / = -');
  return token;
}

export function maskToken(token) {
  if (!token) return '';
  if (token.length <= 12) return `${token.slice(0, 2)}····`;
  return `${token.slice(0, 6)}····${token.slice(-4)}`;
}

export function createTokenStore(storage, key = TOKEN_KEY) {
  if (!storage) throw new Error('需要提供 storage');
  function read() {
    try {
      const raw = storage.getItem(key);
      return raw ? JSON.parse(raw) : null;
    } catch {
      return null;
    }
  }
  return {
    read,
    save(raw) {
      const token = validateToken(sanitizeToken(raw));
      const record = { token, savedAt: Date.now() };
      storage.setItem(key, JSON.stringify(record));
      return record;
    },
    clear() {
      storage.removeItem(key);
    },
    ageDays() {
      const record = read();
      if (!record?.savedAt) return null;
      return (Date.now() - record.savedAt) / 86400000;
    },
  };
}