// 令牌与登录态相关的错误码解释。只负责把服务端码翻译成人话，不做任何网络请求。
export const AUTH_CODES = {
  14101: '令牌已失效，需要重新登录',
  14102: '令牌无效，或该账号没有这台车的权限',
  14103: '账号未开通数字钥匙权限',
  14108: '会话过期，请重新登录',
  14110: '请求签名不匹配',
  401: '未授权：缺少或格式错误的 Authorization 头',
  403: '已登录但无权访问该资源',
  404: '接口路径不存在，检查服务地址',
  429: '请求过于频繁，稍后再试',
};

export function describeCode(code) {
  if (code === undefined || code === null || code === '') return '未知错误';
  return AUTH_CODES[code] ?? AUTH_CODES[String(code)] ?? `服务端返回 ${code}`;
}

export function hasCode(code) {
  return Object.prototype.hasOwnProperty.call(AUTH_CODES, String(code));
}

export function isAuthFailure(code) {
  const n = Number(code);
  return n === 14101 || n === 14102 || n === 14108 || n === 401 || n === 403;
}

export function isRetryableStatus(status) {
  return status === 408 || status === 429 || status >= 500;
}