/* Narrow native transport; existing auth fields/signing are unchanged. */
(() => {
 'use strict';
 const native = window.ChejingNative;
 if (!native || typeof native.request !== 'function') return;
 const webFetch = window.fetch.bind(window);
 let serial = 0;
 function aborted() { return new DOMException('操作已取消', 'AbortError'); }
 window.fetch = function(input, options) {
  const opts = options || {};
  const value = typeof input === 'string' ? input : input && input.url;
  let url;
  try { url = new URL(value, location.href); } catch (_) { return webFetch(input, options); }
  const loopback = ['127.0.0.1','localhost','[::1]'].includes(url.hostname);
  if (!(url.protocol === 'https:' && url.hostname === 'mp.ebanma.com') && !(url.protocol === 'http:' && loopback)) return webFetch(input, options);
  if (opts.signal && opts.signal.aborted) return Promise.reject(aborted());
  const requestID = 'fetch-' + Date.now() + '-' + (++serial);
  const headers = {};
  new Headers(opts.headers || (input && input.headers) || {}).forEach((v,k) => { headers[k]=v; });
  const method = String(opts.method || (input && input.method) || 'GET').toUpperCase();
  if (!['GET','POST'].includes(method)) return Promise.reject(new Error('请求方式不支持'));
  if (opts.body !== undefined && opts.body !== null && typeof opts.body !== 'string' && !(opts.body instanceof URLSearchParams)) return Promise.reject(new Error('原生桥仅接收表单文本'));
  let listener;
  return new Promise((resolve,reject) => {
   let settled = false;
   const finish = (error,result) => {
    if (settled) return;
    settled = true;
    if (listener && opts.signal) opts.signal.removeEventListener('abort',listener);
    if (error) reject(error); else resolve(result);
   };
   if (opts.signal) {
    listener = () => { native.request('network',{action:'cancel',requestID}).catch(()=>{}); finish(aborted()); };
    opts.signal.addEventListener('abort',listener,{once:true});
   }
   native.request('network',{requestID,url:url.href,method,headers,body:opts.body == null ? null : String(opts.body)}).then(result => {
    const status = Number(result.status);
    if (!Number.isFinite(status) || status < 100 || status > 599) { finish(new Error('服务器未返回有效 HTTP 状态')); return; }
    const text = String(result.text || '');
    finish(null,{status,ok:status>=200&&status<300,url:url.href,headers:new Headers(),text:async()=>text,json:async()=>JSON.parse(text)});
   },error=>finish(error));
  });
 };
 window.ChejingShareDiagnostics = (text, filename) => native.request('share',{text,filename});
})();
