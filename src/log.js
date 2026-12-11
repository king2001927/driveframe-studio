// 纯逻辑日志模块：脱敏、环形缓冲、文本导出。不依赖 DOM，便于单测。
export const LEVELS = ['debug', 'info', 'warn', 'error'];
const SENSITIVE_KEY = /^(authorization|token|accessToken|refreshToken|vcode|smsCode|password|secret|cookie|setCookie|sign|apiKey|NECaptchaValidate|validate)$/i;
const LOOSE_SENSITIVE = /token|secret|password|cookie|authorization|sign/i;

export function maskSecret(value) {
  const text = String(value ?? '');
  if (!text) return '';
  if (text.length <= 12) return `${text.slice(0, 2)}****`;
  return `${text.slice(0, 6)}…${text.slice(-4)}`;
}

export function maskPhone(value) {
  const digits = String(value ?? '').replace(/\D/g, '');
  if (digits.length < 7) return '***';
  return `${digits.slice(0, 3)}****${digits.slice(-4)}`;
}

export function scrubText(text) {
  return String(text ?? '')
    .replace(/(bearer)\s+[A-Za-z0-9._~+/=-]{8,}/gi, '$1 ****')
    .replace(/((?:token|secret|password|sign)=)[^&\s]{6,}/gi, '$1****')
    .replace(/\b1[3-9]\d{9}\b/g, matched => maskPhone(matched));
}

export function redact(input, depth = 0) {
  if (depth > 4) return '[too-deep]';
  if (typeof input === 'string') return scrubText(input);
  if (typeof input === 'number' || typeof input === 'boolean' || input === null) return input;
  if (Array.isArray(input)) return input.map(item => redact(item, depth + 1));
  if (input && typeof input === 'object') {
    const output = {};
    for (const [key, value] of Object.entries(input)) {
      if (SENSITIVE_KEY.test(key) || (LOOSE_SENSITIVE.test(key) && /token|secret|password/i.test(key))) {
        output[key] = typeof value === 'string' ? maskSecret(value) : '[redacted]';
      } else if (/^(phone|mobile|mobilePhone|mobileNo|tel|telephone)$/i.test(key)) {
        output[key] = maskPhone(value);
      } else {
        output[key] = redact(value, depth + 1);
      }
    }
    return output;
  }
  return String(input);
}

function formatValue(value) {
  if (value === undefined || value === null || value === '') return '—';
  if (typeof value === 'object') return JSON.stringify(value);
  return String(value);
}

function formatLine(entry) {
  const time = entry.t.replace('T', ' ').replace('Z', '');
  const data = entry.data && Object.keys(entry.data).length
    ? ' ' + Object.entries(entry.data).map(([k, v]) => `${k}=${formatValue(v)}`).join(' ')
    : '';
  return `${time} [${entry.level.toUpperCase().padEnd(5)}] ${entry.event}${data}`;
}

export function createLogger({ storage = null, limit = 300, now = () => Date.now(), key = 'driveframe.log.v1', version = '0.9.0' } = {}) {
  let entries = [];
  const listeners = new Set();
  let sequence = 0;

  function load() {
    try {
      const raw = storage?.getItem(key);
      const parsed = raw ? JSON.parse(raw) : null;
      entries = Array.isArray(parsed) ? parsed.slice(-limit) : [];
    } catch {
      entries = [];
    }
  }
  function persist() {
    try {
      storage?.setItem(key, JSON.stringify(entries.slice(-limit)));
    } catch (error) {
      // 配额满时保留内存副本，避免日志本身把操作打断
    }
  }
  load();

  function add(level, event, data) {
    const entry = {
      id: ++sequence,
      t: new Date(now()).toISOString(),
      level: LEVELS.includes(level) ? level : 'info',
      event: String(event || 'event'),
      data: redact(data ?? {}),
    };
    entries.push(entry);
    if (entries.length > limit) entries = entries.slice(-limit);
    persist();
    listeners.forEach(fn => {
      try { fn(entries.slice()); } catch { /* 订阅方异常不影响日志 */ }
    });
    return entry;
  }

  return {
    add,
    debug: (event, data) => add('debug', event, data),
    info: (event, data) => add('info', event, data),
    warn: (event, data) => add('warn', event, data),
    error: (event, data) => add('error', event, data),
    list(filterLevel = null) {
      const snapshot = entries.slice();
      if (!filterLevel) return snapshot;
      const threshold = LEVELS.indexOf(filterLevel);
      return snapshot.filter(entry => LEVELS.indexOf(entry.level) >= threshold);
    },
    count(level = null) {
      return level ? entries.filter(entry => entry.level === level).length : entries.length;
    },
    clear() {
      entries = [];
      persist();
      listeners.forEach(fn => fn([]));
    },
    subscribe(fn) {
      listeners.add(fn);
      return () => listeners.delete(fn);
    },
    exportText(meta = {}) {
      const header = [
        '# Driveframe Studio 运行日志',
        `# 生成时间: ${new Date(now()).toISOString()}`,
        `# 版本: ${meta.version || version}`,
        `# 登录态: ${meta.session || '未验证'}`,
        `# 服务地址: ${meta.baseUrl || '未填写'}`,
        `# 环境: ${meta.agent || 'unknown'}`,
        `# 时区: ${meta.timezone || 'unknown'}`,
        `# 条目数: ${entries.length}`,
        '# 令牌、手机号、验证码已脱敏；可直接发送本文件。',
        '# ------------------------------------------------------------------',
      ];
      return [...header, ...entries.map(formatLine), ''].join('\n');
    },
  };
}