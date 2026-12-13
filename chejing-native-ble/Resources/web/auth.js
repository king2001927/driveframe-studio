/* 车境 · MG 主账号短信登录（MGControl 线路） */
(function (root) {
  'use strict';
  const baseKey = 'mg-fusion.auth.base';
  const sessionKey = 'mg-fusion.auth.session';
  const MG_BASE = 'https://mp.ebanma.com';
  const APP_TYPE = 'mgapp';
  const SIGNING_KEY = '7348a8950be64ed280e88ce9';
  const CAPTCHA_ID = 'b4800c43901c4113856a95938560ae0a';
  const PATHS = {
    send: '/app-mp/uais/1.1/graphicVerificationV2',
    login: '/app-mp/uais/1.0/quickLoginByVcodeV2',
    exchange: '/app-mp/user/1.1/getOutSideServiceToken',
    vehicles: '/app-mp/user/1.0/findSimpleBoundVehicleList',
    status: '/app-mp/vp/1.2/getVehicleStatus',
    fuelStatus: '/app-mp/vp/1.1/getVehicleStatus',
    refresh: '/app-mp/vp/1.2/requestVehicleStatus',
    acOn: '/app-mp/vp/1.0/requestTurnOnAcV2',
    acOff: '/app-mp/vp/1.0/requestTurnOffAcV2',
    acCool: '/app-mp/vp/1.0/requestTurnOnAcRefrigerationV2',
    acHeat: '/app-mp/vp/1.0/requestTurnOnAcHeatingV2',
    lock: '/app-mp/vp/1.1/requestLock',
    unlock: '/app-mp/vp/1.0/requestUnlockVehicle',
    windowOpen: '/app-mp/vp/1.1/requestOpenWindow',
    windowClose: '/app-mp/vp/1.1/requestCloseWindow',
    boot: '/app-mp/vp/1.1/requestUnlockBoot',
    horn: '/app-mp/vp/1.1/requestFindVehicle'
  };

  function normalizeBase(value) {
    const raw = String(value || '').trim() || MG_BASE;
    let url;
    try { url = new URL(raw); } catch (_) { throw new Error('请输入有效的服务地址'); }
    if (url.username || url.password) throw new Error('地址里不要带用户名密码');
    url.pathname = url.pathname.replace(/\/+$/, '');
    return url.origin + (url.pathname === '/' ? '' : url.pathname);
  }
  function phone(value) {
    let digits = String(value || '').replace(/\D/g, '');
    if (digits.length === 13 && digits.startsWith('86')) digits = digits.slice(2);
    if (!/^1[3-9]\d{9}$/.test(digits)) throw new Error('请输入 11 位手机号');
    return digits;
  }
  function code(value) {
    const clean = String(value || '').replace(/\D/g, '');
    if (!/^\d{4,8}$/.test(clean)) throw new Error('请输入 4–8 位数字验证码');
    return clean;
  }
  function deviceId() {
    let id = '';
    try { id = localStorage.getItem('mg-fusion.device') || ''; } catch (_) {}
    if (/^[0-9A-F]{16,64}$/.test(id)) return id;
    const bytes = new Uint8Array(16);
    if (globalThis.crypto && crypto.getRandomValues) crypto.getRandomValues(bytes);
    else for (let i = 0; i < 16; i++) bytes[i] = Math.floor(Math.random() * 256);
    id = [...bytes].map(b => b.toString(16).padStart(2, '0')).join('').toUpperCase();
    try { localStorage.setItem('mg-fusion.device', id); } catch (_) {}
    return id;
  }
  function osVersion() {
    const m = String(navigator.userAgent || '').match(/OS (\d+)_(\d+)/);
    return m ? `${m[1]}.${m[2]}` : '16.6';
  }
  function findToken(payload) {
    const skip = { signedPath: 1, appType: 1, signature: 1, captchaId: 1 };
    const walk = (node, depth) => {
      if (!node || typeof node !== 'object' || depth > 5) return null;
      for (const key of Object.keys(node)) {
        if (skip[key]) continue;
        const value = node[key];
        if (typeof value === 'string' && value.length >= 16 && /token|ticket/i.test(key)) return value;
        const nested = walk(value, depth + 1);
        if (nested) return nested;
      }
      return null;
    };
    return walk(payload, 0);
  }
  async function call(base, path, fields, options) {
    const opts = options || {};
    const sign = root.MGFusionSign;
    if (!sign) throw new Error('签名模块未载入');
    const dataJSON = JSON.stringify(fields);
    const headers = Object.assign({
      'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      Accept: 'application/json'
    }, sign.mgHeaders({ signedPath: path, dataJSON, signingKey: SIGNING_KEY, appType: APP_TYPE }));
    if (opts.token) headers.token = opts.token;

    // 车控类接口把签名参数也放进表单，兼容只读表单的那条线路
    const form = Object.assign({}, fields, {
      appType: headers.appType,
      timestamp: headers.timestamp,
      signedPath: headers.signedPath,
      signature: headers.signature
    });
    if (opts.token) form.token = opts.token;

    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), 20_000);
    const apiStart=Date.now(),endpoint=Object.keys(PATHS).find(k=>PATHS[k]===path);let response;
    try {
      response = await fetch(normalizeBase(base) + path, {
        method: 'POST', mode: 'cors', credentials: 'omit', cache: 'no-store',
        signal: controller.signal, headers,
        body: new URLSearchParams(form).toString()
      });
    } catch (error) {
      diag('api.failed',{endpoint,ms:Date.now()-apiStart,reason:error?.name||'network'});if (error && error.name === 'AbortError') throw new Error('请求超时（20 秒）');
      throw new Error('无法连接服务：' + (error && error.message ? error.message : '网络不可达'));
    } finally { clearTimeout(timer); }

    diag('api.response',{endpoint,ms:Date.now()-apiStart,http:response.status});const raw = await response.text();
    if (raw.length > 262_144) throw new Error('响应过大');
    let payload = {};
    try { payload = raw ? JSON.parse(raw) : {}; } catch (_) {}
    if (payload && payload.err_resp) {
      const err = payload.err_resp;
      const msg = err.msg || err.desc || '请求被拒绝';
      throw new Error(`[${err.code || 'ERR'}] ${msg}`);
    }
    if (!response.ok) throw new Error(`请求失败（HTTP ${response.status}）`);
    return payload;
  }

  async function sendCode(base, mobile, validation) {
    const fields = {
      mobilePhone: phone(mobile),
      NECaptchaValidate: String(validation || ''),
      captchaId: CAPTCHA_ID,
      brandCode: '2'
    };
    const payload = await call(base, PATHS.send, fields);
    return { ok: true, raw: payload };
  }

  async function verify(base, mobile, vcode) {
    const digits = phone(mobile);
    const id = deviceId();
    const fields = {
      uuid: id, mobile_type: 'iOS', phone: digits, mobile_brand: 'Apple',
      app_version: '0.91.12', deviceId: id, phoneName: 'iPhone',
      vcode: code(vcode), appType: APP_TYPE, sid: '', platformType: 'iOS',
      brandCode: '2', os_version: osVersion()
    };
    const payload = await call(base, PATHS.login, fields);
    const accountToken = findToken(payload);
    let token = accountToken;
    let vehicleToken = null;
    if (!token) {
      const data = payload && payload.data && typeof payload.data === 'object' ? payload.data : {};
      const swap = { appType: APP_TYPE, platformType: 'iOS' };
      Object.keys(data).forEach(key => {
        const value = data[key];
        if (typeof value === 'string' || typeof value === 'number') swap[key] = value;
      });
      const exchanged = await call(base, PATHS.exchange, swap);
      token = findToken(exchanged);
      const exchangedData = exchanged && exchanged.data;
      if (exchangedData && typeof exchangedData.swapToken === 'string') vehicleToken = exchangedData.swapToken.trim() || null;
    }
    if (!token) throw new Error('登录成功但未返回令牌，请把诊断信息发给开发者');

    let cars = [];
    try {
      const list = await call(base, PATHS.vehicles, { appType: APP_TYPE, platformType: 'iOS' }, { token });
      const data = list && list.data ? list.data : list;
      const rows = Array.isArray(data) ? data : (data.list || data.vehicles || data.rows || []);
      cars = Array.isArray(rows) ? rows : [];
    } catch (_) { /* 车辆列表失败不影响登录 */ }

    return { token, accountToken, vehicleToken, vehicleTokenSource: vehicleToken ? 'swapToken' : null, cars, subject: cars.length ? `${digits.slice(0, 3)}****${digits.slice(-4)} · ${cars.length} 台车` : `${digits.slice(0, 3)}****${digits.slice(-4)}` };
  }

  function canonicalJSON(value) {
    const sort = node => {
      if (Array.isArray(node)) return node.map(sort);
      if (node && typeof node === 'object') {
        const out = {};
        Object.keys(node).sort().forEach(k => { if (!['__proto__','prototype','constructor'].includes(k)) out[k] = sort(node[k]); });
        return out;
      }
      return node;
    };
    return JSON.stringify(sort(value));
  }
  function standardBase64(bytes) {
    const raw=root.MGFusionSign.base64url(bytes).replace(/-/g,'+').replace(/_/g,'/');
    return raw+'='.repeat((4-raw.length%4)%4);
  }
  function readHeaders(path, dataJSON, timestamp, signingKey) {
    const sign = root.MGFusionSign;
    const plain = [path, String(timestamp), dataJSON, APP_TYPE].sort().join('');
    const digest = sign.hmacSha256(sign.utf8Bytes(signingKey), sign.utf8Bytes(plain));
    return {
      'Content-Type':'application/x-www-form-urlencoded; charset=UTF-8',
      'app-type':APP_TYPE,
      timestamp:String(timestamp),
      sign:path===PATHS.refresh ? standardBase64(digest) : sign.base64url(digest),
      'Cache-Control':'no-cache, no-store'
    };
  }
  function diag(event, detail) { if (root.MGFusionDiagnostics) root.MGFusionDiagnostics.add(event, detail); }
  async function readCall(base, path, parameters, options) {
    if (!root.MGFusionSign) throw new Error('签名模块未载入');
    const timestamp = String(Date.now()), dataJSON = canonicalJSON(parameters);
    const headers = readHeaders(path, dataJSON, timestamp, SIGNING_KEY);
    const body = new URLSearchParams({data:dataJSON}).toString();
    const controller = new AbortController(), timer = setTimeout(() => controller.abort(), 20000);
    const started = Date.now();
    const endpoint=Object.keys(PATHS).find(k=>PATHS[k]===path);
    diag('vehicle.request',{endpoint});
    try {
      const response = await fetch(normalizeBase(base) + path, {method:'POST',headers,body,signal:controller.signal,credentials:'omit',cache:'no-store'});
      const raw = await response.text();
      if (raw.length > 262144) throw new Error('车况响应过大');
      let payload;
      try { payload = JSON.parse(raw); } catch (_) { throw new Error(`车况响应格式异常（HTTP ${response.status}）`); }
      const d = root.MGFusionDiagnostics;
      diag('vehicle.response',{endpoint,http:response.status,ms:Date.now()-started,fieldCount:d?d.describe(payload).fieldCount:0});
      if (!response.ok) throw new Error(`车辆读取失败（HTTP ${response.status}）`);
      if (!payload || typeof payload !== 'object' || Array.isArray(payload)) throw new Error('车况返回了非对象响应');
      if (payload.err_resp) {
        const err=payload.err_resp;
        const error=new Error(`[${err.code||'ERR'}] ${err.msg||err.desc||'车辆服务拒绝请求'}`);
        error.serviceCode=String(err.code||'ERR');throw error;
      }
      if (payload.responseCode !== undefined) {
        throw new Error(`车辆服务返回待核实的业务响应（${String(payload.responseCode).slice(0,30)}），请分享诊断`);
      }
      if (!(options&&options.allowAck) && (!Object.prototype.hasOwnProperty.call(payload,'data') || payload.data === null)) throw new Error('车辆服务未返回 data，已记录响应结构');
      return payload;
    } catch(error) {
      const reason=error&&error.name==='AbortError'?'车辆读取超时（20 秒）':error.message||'网络错误';
      diag('vehicle.failed',{endpoint,reason});
      if(error&&error.name==='AbortError')throw new Error(reason);
      throw error;
    } finally {clearTimeout(timer);}
  }
  async function authorizeVehicle(base, session) {
    if (!session || !(session.accountToken || session.token)) throw new Error('请先登录账号');
    if (session.vehicleToken && session.vehicleTokenSource === 'swapToken') return session;
    const payload=await readCall(base,PATHS.exchange,{deviceId:deviceId(),brandCode:'2',types:[1,2],token:session.accountToken||session.token});
    const data=payload.data;
    const vehicleToken=data&&typeof data==='object'&&typeof data.swapToken==='string'?data.swapToken.trim():'';
    if(!vehicleToken)throw new Error('账号已登录，但没有取得车辆授权 swapToken；请在「我的」分享诊断');
    const active=loadSession();
    if(!active || (active.accountToken||active.token)!==(session.accountToken||session.token))throw new Error('账号已切换，已丢弃旧授权结果');
    const next=Object.assign({},active,{accountToken:session.accountToken||session.token,vehicleToken,vehicleTokenSource:'swapToken',transport:'mpDirect'});
    storeSession(next);diag('vehicle.authorized',{transport:'mpDirect',authorized:true});return next;
  }
  async function vehicleParameters(base, token, vin) {
    let session=loadSession();
    if(!session)throw new Error('请先登录账号');
    if(session.token!==token)throw new Error('账号已切换，已取消本次读取');
    session=await authorizeVehicle(base,session);
    const fields={appId:'MG',timestamp:String(Date.now()),token:session.vehicleToken,vin:String(vin),brandCode:'2',nonce:deviceId().toLowerCase()};
    const random=new Uint8Array(16);
    if(root.crypto&&root.crypto.getRandomValues){root.crypto.getRandomValues(random);fields.nonce=[...random].map(n=>n.toString(16).padStart(2,'0')).join('');}
    return fields;
  }
  function usableFuel(data) {
    const v=data&&data.vehicle_value;
    return !!v&&typeof v.fuel_level_prc==='number'&&Number.isFinite(v.fuel_level_prc)&&v.fuel_level_prc>=0&&v.fuel_level_prc<=100&&typeof v.fuel_range==='number'&&Number.isFinite(v.fuel_range)&&v.fuel_range>=0&&v.fuel_range<=5000;
  }
  async function vehicleStatus(base, token, vin) {
    const fields=await vehicleParameters(base,token,vin);
    const payload=await readCall(base,PATHS.status,fields);
    // A documented older getVehicleStatus model exposes MG7 fuel fields.
    // Use it only if the 1.2 response has not returned usable fuel readings.
    if(!usableFuel(payload.data)) {
      const active=loadSession();
      if(!active||active.token!==token)throw new Error('账号已切换，已取消本次读取');
      try {
        const supplement=await readCall(base,PATHS.fuelStatus,await vehicleParameters(base,token,vin));
        payload.__chejingFuel={payload:supplement,endpoint:'vp/1.1/getVehicleStatus'};
        diag('fuel.compatibility',{path:PATHS.fuelStatus,available:usableFuel(supplement.data)});
      } catch(error) {
        diag('fuel.compatibility.failed',{path:PATHS.fuelStatus,reason:error.message||'燃油字段读取失败'});
      }
    }
    return payload;
  }
  async function requestVehicleUpdate(base, token, vin) {
    const fields=await vehicleParameters(base,token,vin);
    const payload=await readCall(base,PATHS.refresh,fields,{allowAck:true});
    diag('status.update.submitted',{path:PATHS.refresh,submitted:true});
    return payload;
  }

  async function acCommand(base, token, vin, action) {
    const path = PATHS[action];
    if (!path) throw new Error('未知的车控指令');
    const payload = await call(base, path, { vin: vin, appType: APP_TYPE, platformType: 'iOS' }, { token: token });
    return payload;
  }

  function storeBase(value) { try { localStorage.setItem(baseKey, normalizeBase(value)); } catch (_) {} }
  function loadBase() { try { return localStorage.getItem(baseKey) || MG_BASE; } catch (_) { return MG_BASE; } }
  function storeSession(value) { try { localStorage.setItem(sessionKey, JSON.stringify(value)); } catch (_) {} root.dispatchEvent(new Event('chejing-session-change')); }
  function loadSession() { try { return JSON.parse(localStorage.getItem(sessionKey) || 'null'); } catch (_) { return null; } }
  function clearSession() { try { localStorage.removeItem(sessionKey); } catch (_) {} root.dispatchEvent(new Event('chejing-session-change')); }

  const api = Object.freeze({ normalizeBase, phone, code, sendCode, verify, vehicleStatus, requestVehicleUpdate, authorizeVehicle, canonicalJSON, readHeaders, acCommand, storeBase, loadBase, storeSession, loadSession, clearSession, MG_BASE, PATHS, CAPTCHA_ID });
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.MGFusionAuth = api;
})(globalThis);
