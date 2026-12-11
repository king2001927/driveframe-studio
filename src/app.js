import { ACCENTS, ACCENT_NAMES, CARD_CATALOG, SHORTCUT_CATALOG, createDefaultDesign, normalizeDesign, moveItem } from './model.js';
import { createClient, NetError } from './net/client.js';
import { createTokenStore, sanitizeToken, maskToken, validateToken } from './net/token.js';
import { createAuth, normalizePhone, normalizeCode, createDeviceId, MG_BASE, MG_PATHS, MG_DEFAULT_CONFIG } from './net/auth.js';
import { describeCode } from './net/errors.js';
import { createLogger, maskPhone } from './log.js';

const log = createLogger({ storage: localStorage, version: '1.0.0' });

const STORAGE_KEY = 'driveframe.studio.design.v1';
const BASE_KEY = 'driveframe.studio.base.v1';
const tokenStore = createTokenStore(localStorage);
let baseUrl = localStorage.getItem(BASE_KEY) || MG_BASE;
const DEVICE_KEY = 'driveframe.device.v1';
let deviceId = createDeviceId(localStorage.getItem(DEVICE_KEY));
try { localStorage.setItem(DEVICE_KEY, deviceId); } catch {}
let session = { state: 'idle', message: '未验证', vehicle: null, syncedAt: null };
let liveStatus = null;
let authMode = 'token';
let smsPhone = '';
let smsValidation = '';
let smsCountdown = 0;
let smsTimer = null;
let logFilter = null;
let dockView = 'control';
let inlineLogFilter = null;
let ble = { state: 'idle', device: '', signal: -68, passive: true, lockOnLeave: true, threshold: -70, scanned: false };
const CARD_NAMES = Object.fromEntries(CARD_CATALOG.map(item => [item.id, item.name]));
const SHORTCUT_NAMES = Object.fromEntries(SHORTCUT_CATALOG.map(item => [item.id, item.label]));
const $ = selector => document.querySelector(selector);
const editor = $('#editor-content');
const preview = $('#preview');
const stage = $('#canvas-stage');
let design = loadDesign();
let activeTab = 'appearance';
let activeView = 'phone';
let toastTimer;

function loadDesign() {
  try {
    const stored = localStorage.getItem(STORAGE_KEY);
    return stored ? normalizeDesign(JSON.parse(stored)) : createDefaultDesign();
  } catch {
    return createDefaultDesign();
  }
}
function escapeHTML(value) {
  return String(value).replace(/[&<>"']/g, character => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[character]);
}
function liveData() {
  const live = liveStatus;
  const demo = !live;
  // 有真实车况时不再用演示值兜底：拿不到的字段就是 null，界面显示破折号
  return {
    demo,
    fuel: demo ? 63 : (live.fuel ?? null),
    range: demo ? 426 : (live.range ?? null),
    consumption: demo ? 9.6 : (live.consumption ?? null),
    coolant: demo ? 88 : (live.coolant ?? null),
    oil: demo ? 72 : (live.oil ?? null),
    tank: live?.tank ?? 65,
    locked: demo ? !window.demoLocked : (typeof live.locked === 'boolean' ? live.locked : null),
    doors: demo ? true : (typeof live.doors === 'boolean' ? live.doors : null),
    tyres: demo ? [2.3, 2.4, 2.3, 2.4] : (Array.isArray(live.tyres) && live.tyres.length === 4 ? live.tyres : null),
    mileage: demo ? 16318 : (live.mileage ?? null),
    name: live?.vehicle?.name || design.profile.name,
    plate: live?.vehicle?.plate || design.profile.plate,
    synced: live?.syncedAt ? new Date(live.syncedAt) : null,
  };
}

function showValue(value, unit = '') {
  if (value === null || value === undefined || Number.isNaN(value)) return '—';
  return `${value}${unit}`;
}

function syncTimeLabel() {
  const sync = liveData().synced;
  if (!sync || Number.isNaN(sync.getTime())) return '09:38';
  return `${String(sync.getHours()).padStart(2, '0')}:${String(sync.getMinutes()).padStart(2, '0')}`;
}
function persist() {
  try {
    localStorage.setItem(STORAGE_KEY, JSON.stringify(design));
    $('#save-status').textContent = '已自动保存';
  } catch {
    $('#save-status').textContent = '仅本次打开有效';
  }
}
function showToast(message) {
  const toast = $('#toast');
  toast.textContent = message;
  toast.classList.add('is-visible');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => toast.classList.remove('is-visible'), 2300);
}
function syncAppearance() {
  const hex = ACCENTS[design.appearance.accent];
  const rgb = hex.match(/[\da-f]{2}/gi).map(value => parseInt(value, 16)).join(',');
  document.documentElement.style.setProperty('--accent', hex);
  document.documentElement.style.setProperty('--accent-rgb', rgb);
  document.documentElement.style.setProperty('--font-scale', design.appearance.scale);
  document.documentElement.style.setProperty('--space-scale', design.appearance.density);
  document.documentElement.style.setProperty('--radius', `${design.appearance.radius}px`);
  document.body.classList.toggle('is-night', design.appearance.mode === 'dark');
}
function renderEditor() {
  if (activeTab === 'appearance') {
    editor.innerHTML = `
      <div class="control-group">
        <div class="control-title"><span>界面模式</span><small>即时预览</small></div>
        <div class="segmented full" role="group" aria-label="界面模式">
          <button class="segment ${design.appearance.mode === 'dark' ? 'is-active' : ''}" data-mode="dark" type="button" aria-pressed="${design.appearance.mode === 'dark'}">◐ 夜行</button>
          <button class="segment ${design.appearance.mode === 'light' ? 'is-active' : ''}" data-mode="light" type="button" aria-pressed="${design.appearance.mode === 'light'}">☼ 纸感</button>
        </div>
      </div>
      <div class="control-group">
        <div class="control-title"><span>强调色</span><small>${ACCENT_NAMES[design.appearance.accent]}</small></div>
        <div class="swatches" role="group" aria-label="强调色">
          ${Object.keys(ACCENTS).map(id => `<button class="swatch ${design.appearance.accent === id ? 'is-active' : ''}" data-accent="${id}" type="button" title="${ACCENT_NAMES[id]}" aria-label="${ACCENT_NAMES[id]}" aria-pressed="${design.appearance.accent === id}"></button>`).join('')}
        </div>
      </div>
      <div class="control-group">
        <div class="control-title"><span>卡片圆角</span><small>像素</small></div>
        <div class="range-row"><input type="range" min="12" max="32" step="1" value="${design.appearance.radius}" data-setting="radius" aria-label="卡片圆角"><span class="range-value" data-range-value="radius">${design.appearance.radius}px</span></div>
      </div>
      <div class="control-group">
        <div class="control-title"><span>画布密度</span><small>内容间距</small></div>
        <div class="range-row"><input type="range" min="0.8" max="1.2" step="0.05" value="${design.appearance.density}" data-setting="density" aria-label="画布密度"><span class="range-value" data-range-value="density">${Math.round(design.appearance.density * 100)}%</span></div>
      </div>
      <div class="control-group">
        <div class="control-title"><span>文字尺寸</span><small>动态缩放</small></div>
        <div class="range-row"><input type="range" min="0.9" max="1.1" step="0.05" value="${design.appearance.scale}" data-setting="scale" aria-label="文字尺寸"><span class="range-value" data-range-value="scale">${Math.round(design.appearance.scale * 100)}%</span></div>
      </div>`;
  } else if (activeTab === 'cards' || activeTab === 'shortcuts') {
    const isCards = activeTab === 'cards';
    const group = isCards ? 'cards' : 'shortcuts';
    const catalog = isCards ? CARD_CATALOG : SHORTCUT_CATALOG;
    const labelMap = isCards ? CARD_NAMES : SHORTCUT_NAMES;
    const heading = isCards ? '信息卡片' : '快捷操作';
    editor.innerHTML = `
      <div class="control-group"><div class="control-title"><span>${heading}</span><small>显示 · 顺序</small></div>
        <div class="order-list">${design[group].map((item, index) => {
          const detail = catalog.find(entry => entry.id === item.id);
          const glyph = isCards ? detail.icon : detail.glyph;
          return `<div class="order-row"><span class="order-glyph">${glyph}</span><span class="order-name">${labelMap[item.id]}</span><div class="order-actions"><button type="button" data-move="${group}" data-id="${item.id}" data-direction="up" ${index === 0 ? 'disabled' : ''} aria-label="${labelMap[item.id]}上移">↑</button><button type="button" data-move="${group}" data-id="${item.id}" data-direction="down" ${index === design[group].length - 1 ? 'disabled' : ''} aria-label="${labelMap[item.id]}下移">↓</button></div><input type="checkbox" data-visible-group="${group}" data-id="${item.id}" ${item.visible ? 'checked' : ''} aria-label="显示${labelMap[item.id]}"></div>`;
        }).join('')}</div>
      </div>
      <div class="inspector-tip"><span>✦</span><p><strong>排布小技巧</strong><br>使用右侧箭头调整顺序，关闭勾选可隐藏项目。</p></div>`;
  } else {
    editor.innerHTML = `
      <div class="control-group">
        <div class="control-title"><span>车辆信息</span><small>仅用于预览</small></div>
        <div class="field-block"><label class="field-label" for="profile-name">车辆名称</label><input id="profile-name" class="text-field" type="text" maxlength="32" value="${escapeHTML(design.profile.name)}" placeholder="例如：Cobalt E5" data-profile="name"></div>
        <div class="field-block"><label class="field-label" for="profile-subtitle">车型描述</label><input id="profile-subtitle" class="text-field" type="text" maxlength="48" value="${escapeHTML(design.profile.subtitle)}" placeholder="例如：纯电 · 长续航版" data-profile="subtitle"></div>
        <div class="field-block"><label class="field-label" for="profile-plate">展示车牌（选填）</label><input id="profile-plate" class="text-field" type="text" maxlength="16" value="${escapeHTML(design.profile.plate)}" placeholder="仅显示在画布上" data-profile="plate"></div>
      </div>
      <div class="inspector-tip"><span>✦</span><p><strong>本地演示</strong><br>输入内容只会保存到当前设备的浏览器中。</p></div>`;
  }
  document.querySelectorAll('.editor-tab').forEach(button => button.classList.toggle('is-active', button.dataset.tab === activeTab));
}
const TIRE_ORDER = ['左前', '右前', '左后', '右后'];

function tyreMapMarkup(readings) {
  const cells = readings.map((value, index) =>
    `<div class="tire-cell${index % 2 === 1 ? ' is-right' : ''}"><small>${TIRE_ORDER[index]}</small><b>${value.toFixed(1)}</b></div>`
  ).join('');
  return `<div class="tire-map"><div class="tire-reads">${cells}</div>
    <svg class="top-car" viewBox="0 0 82 106" fill="none" aria-hidden="true">
      <path d="M34 9l7-6 7 6" stroke="currentColor" stroke-width="1.4"/>
      <rect x="11" y="25" width="13" height="21" rx="4.5" stroke="currentColor" stroke-width="1.2"/>
      <rect x="58" y="25" width="13" height="21" rx="4.5" stroke="currentColor" stroke-width="1.2"/>
      <rect x="11" y="71" width="13" height="21" rx="4.5" stroke="currentColor" stroke-width="1.2"/>
      <rect x="58" y="71" width="13" height="21" rx="4.5" stroke="currentColor" stroke-width="1.2"/>
      <path d="M22 34c0-12 6-17 19-17s19 5 19 17v52c0 10-7 15-19 15s-19-5-19-15z" stroke="currentColor" stroke-width="1.3" fill="none"/>
      <path d="M27 47l4-9c6-2 12-2 18 0l4 9-5 3H32zm2 33 4-3h12l4 3-2 8H31z" fill="currentColor" opacity=".15"/>
      <path d="M28 53v20m26-20v20" stroke="currentColor" stroke-width="1" stroke-dasharray="2 3"/>
    </svg></div>`;
}

function cardMarkup(item, index) {
  const live = liveData();
  const card = CARD_CATALOG.find(candidate => candidate.id === item.id);
  if (!card || !item.visible) return '';
  const wide = item.id === 'tyres' || item.id === 'status';

  if (item.id === 'tyres') {
    if (!Array.isArray(live.tyres)) {
      return `<article class="preview-card is-wide tyres-card"><div class="card-head"><span class="card-glyph">${card.icon}</span><span>${card.name}</span><b>—</b></div><p class="card-empty">车辆未上报胎压</p></article>`;
    }
    const values = live.tyres.map(value => Number(value) || 0);
    const min = Math.min(...values);
    const max = Math.max(...values);
    return `<article class="preview-card is-wide tyres-card"><div class="card-head"><span class="card-glyph">${card.icon}</span><span>${card.name}</span><b>${min.toFixed(1)}–${max.toFixed(1)} bar</b></div>${tyreMapMarkup(values)}</article>`;
  }
  if (item.id === 'status') {
    const lockText = live.locked === null ? '—' : live.locked ? '已锁定' : '已解锁';
    const doorText = live.doors === null ? '—' : live.doors ? '已关闭' : '未关闭';
    const oilText = live.oil === null ? '—' : `${live.oil}%`;
    const mileText = live.mileage === null ? '—' : live.mileage.toLocaleString('en-US');
    return `<article class="preview-card is-wide status-card"><div class="card-head"><span class="card-glyph">${card.icon}</span><span>${card.name}</span></div><div class="state-grid"><div><small>中控锁</small><b>${lockText}</b></div><div><small>车门</small><b>${doorText}</b></div><div><small>机油寿命</small><b>${oilText}</b></div><div><small>总里程</small><b>${mileText}</b></div></div></article>`;
  }

  const fuelValue = live.fuel === null ? null : live.fuel;
  const meta = {
    fuel: {
      value: showValue(fuelValue, '%'),
      detail: fuelValue === null ? '车辆未上报油量' : `${(fuelValue / 100 * live.tank).toFixed(1)} L / ${live.tank} L`,
      track: fuelValue,
      kind: 'fuel',
    },
    coolant: {
      value: live.coolant === null ? '—' : `${Math.round(live.coolant)}°`,
      detail: live.coolant === null ? '车辆未上报水温' : '正常工作区间',
      track: live.coolant === null ? null : Math.min(100, ((live.coolant - 40) / 80) * 100),
      kind: 'cool',
    },
    trip: {
      value: live.mileage === null ? '—' : `${(live.mileage % 1000).toFixed(1)} km`,
      detail: live.consumption === null ? '平均油耗 —' : `平均油耗 ${live.consumption} L/100km`,
      track: null,
      kind: 'trip',
    },
  }[item.id] ?? { value: card.value, detail: card.detail, track: null, kind: 'plain' };

  const track = meta.track === null ? '' : `<div class="track" data-kind="${meta.kind}"><i style="width:${Math.max(2, Math.min(100, meta.track)).toFixed(1)}%"></i></div>`;
  return `<article class="preview-card${wide ? ' is-wide' : ''}"><div class="card-head"><span class="card-glyph">${card.icon}</span><span>${card.name}</span></div><div class="card-value">${meta.value}</div>${track}<div class="card-detail">${meta.detail}</div></article>`;
}

function shortcutMarkup(item) {
  const shortcut = SHORTCUT_CATALOG.find(candidate => candidate.id === item.id);
  if (!shortcut || !item.visible) return '';
  return `<button class="shortcut" type="button" data-demo-action="${shortcut.id}" aria-label="演示${shortcut.label}"><i>${shortcut.glyph}</i><span>${shortcut.label}</span></button>`;
}

function renderPreview() {
  const live = liveData();
  const visibleCards = design.cards.filter(item => item.visible);
  const visibleShortcuts = design.shortcuts.filter(item => item.visible);
  const fuelLiters = live.fuel === null ? '—' : `${(live.fuel / 100 * live.tank).toFixed(1)} L`;
  preview.innerHTML = `
    <div class="device-frame">
      <div class="device-screen">
        <div class="device-status"><span>9:41</span><span class="status-icons"><i></i><i></i><i></i></span></div>
        <div class="preview-topline"><span class="preview-overline">车境 · FUEL</span><span class="preview-date">今日 ${syncTimeLabel()}</span></div>
        <div class="car-heading"><div><h3>${escapeHTML(live.name || '我的座驾')}</h3><p>${escapeHTML(design.profile.subtitle || '添加车型描述')}</p></div>${live.plate ? `<span class="plate-mini">${escapeHTML(live.plate)}</span>` : ''}</div>
        <section class="hero-card">
          <div class="hero-upper">
            <div><div class="hero-label">剩余续航</div><div class="hero-number">${live.range === null ? '—' : live.range}<small>${live.range === null ? '' : 'km'}</small></div></div>
            <div class="hero-fuel"><span>油量</span><b>${live.fuel === null ? '—' : live.fuel}<small>${live.fuel === null ? '' : '%'}</small></b></div>
          </div>
          <div class="track hero-track" data-kind="fuel"><i style="width:${live.fuel === null ? 0 : Math.max(2, Math.min(100, live.fuel))}%"></i></div>
          <div class="hero-bottom"><span>汽油 95# · <strong>${fuelLiters}</strong></span><span>平均油耗 <strong>${live.consumption === null ? '—' : live.consumption}</strong></span></div>
        </section>
        <div class="cards-grid">${visibleCards.map(cardMarkup).join('') || '<div class="empty-preview">还没有显示的卡片</div>'}</div>
        ${visibleShortcuts.length ? `<div class="shortcut-strip">${visibleShortcuts.map(shortcutMarkup).join('')}</div>` : ''}
        <div class="preview-footer"><span><i class="dot"></i>最近同步 · ${syncTimeLabel()}</span><span>${live.demo ? '离线演示' : 'MG 实时'}</span></div>
      </div>
    </div>
    <div class="widget-frame" aria-label="小组件预览">
      <div class="widget-header"><span class="widget-vehicle">${escapeHTML(live.name || '我的座驾')}</span><span class="widget-chip">${liveStatus ? '● 实时' : '● 演示'}</span></div>
      <div class="widget-main"><div class="widget-ring"><b>${live.fuel === null ? '—' : live.fuel}</b><small>${live.fuel === null ? '' : '%'}</small></div><div class="widget-stats"><div class="widget-stat"><span>剩余续航</span><b>${live.range === null ? '—' : `${live.range} km`}</b></div><div class="widget-stat"><span>平均油耗</span><b>${live.consumption === null ? '—' : `${live.consumption} L/100`}</b></div><div class="widget-stat"><span>车辆状态</span><b>${live.locked === null ? '—' : live.locked ? '已锁定' : '已解锁'}</b></div></div></div>
      <div class="widget-footer"><span>最近同步 ${syncTimeLabel()}</span><span>${liveStatus ? '令牌已连接' : '仅演示预览'}</span></div>
    </div>`;
  syncAppearance();
  updateSummary();
}
function updateSummary() {
  const nameNode = $('#summary-name');
  if (!nameNode) return;
  $('#summary-name').textContent = design.profile.name || '我的座驾';
  $('#summary-mode').textContent = design.appearance.mode === 'dark' ? '深色' : '浅色';
  $('#summary-accent').textContent = ACCENT_NAMES[design.appearance.accent];
  $('#summary-count').textContent = `${design.cards.filter(item => item.visible).length} 个卡片`;
  $('#summary-list').innerHTML = [
    ...design.cards.map(item => ({ label: CARD_NAMES[item.id], visible: item.visible })),
    ...design.shortcuts.map(item => ({ label: SHORTCUT_NAMES[item.id], visible: item.visible })),
  ].map(item => `<div class="summary-list-row ${item.visible ? '' : 'is-off'}"><i></i><span>${item.label}</span></div>`).join('');
}
function renderAll() {
  renderEditor();
  renderPreview();
  persist();
  if (typeof renderMine === 'function' && $('#mine-body')) {
    if (dockView === 'mine') renderMine(); else renderMineLog();
  }
}

function refreshAuthViews() {
  if (dockView === 'mine') renderMine(); else renderEditor();
}
async function verifyToken({ base: baseArg, token: rawToken } = {}) {
  const base = String(baseArg ?? $('#auth-base')?.value ?? baseUrl ?? '').trim().replace(/\/+$/, '');
  let token;
  try {
    token = validateToken(sanitizeToken(rawToken ?? $('#auth-token')?.value ?? tokenStore.read()?.token ?? ''));
  } catch (error) {
    session = { state: 'failed', message: error.message, vehicle: null, syncedAt: null };
    log.warn('auth.token-invalid', { reason: error.message });
    refreshAuthViews();
    showToast(error.message);
    return;
  }
  baseUrl = base;
  if (base) localStorage.setItem(BASE_KEY, base); else localStorage.removeItem(BASE_KEY);
  log.info('auth.verify', { baseUrl: base, tokenLength: token.length });
  session = { state: 'pending', message: '正在校验令牌…', vehicle: null, syncedAt: null };
  refreshAuthViews();
  const button = $('#auth-verify');
  if (button) { button.disabled = true; button.textContent = '校验中…'; }
  try {
    const client = createClient({ baseUrl: base, token, onEvent: logNetEvent });
    const payload = await client.status();
    const data = payload?.data ?? payload ?? {};
    tokenStore.save(token);
    log.info('token.save', { token });
    liveStatus = data;
    const sync = data.syncedAt ? new Date(data.syncedAt).toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit' }) : '未知';
    session = {
      state: 'connected',
      message: `已连接 ${data.vehicle?.name || '车辆'} · 油量 ${data.fuel ?? '—'}% · 续航 ${data.range ?? '—'} km · ${data.locked ? '已锁定' : '已解锁'} · 同步 ${sync}`,
      vehicle: data.vehicle || null,
      syncedAt: data.syncedAt || null,
    };
    log.info('session.connected', { fuel: data.fuel, range: data.range, locked: data.locked });
    let editorOpen = false;
try { editorOpen = localStorage.getItem(EDITOR_OPEN_KEY) === '1'; } catch {}
setEditorOpen(editorOpen);
renderAll();
    showToast('令牌校验通过，画布已切换为实时车况');
  } catch (error) {
    const code = error instanceof NetError ? error.code : 'NETWORK';
    const reason = error instanceof NetError ? error.message : describeCode(code);
    liveStatus = null;
    session = { state: 'failed', message: `[${code}] ${reason}`, vehicle: null, syncedAt: null };
    log.error('session.failed', { code, reason, status: error?.status ?? 0 });
    renderAll();
    showToast('校验未通过，看账号页签里的原因');
  }
}

const NECAPTCHA_SRC = 'https://cstaticdun.126.net/load.min.js';
let necaptchaLoading = null;

function loadNecaptcha() {
  if (typeof window.initNECaptcha === 'function') return Promise.resolve();
  if (necaptchaLoading) return necaptchaLoading;
  necaptchaLoading = new Promise((resolve, reject) => {
    const script = document.createElement('script');
    script.src = NECAPTCHA_SRC;
    script.onload = () => resolve();
    script.onerror = () => reject(new Error('验证组件加载失败，检查网络'));
    document.head.append(script);
  });
  return necaptchaLoading;
}

async function openCaptcha() {
  const host = $('#captcha-host');
  if (host) host.hidden = false;
  try {
    await loadNecaptcha();
  } catch (error) {
    log.error('auth.captcha.load-failed', { reason: error.message });
    showToast(error.message);
    return;
  }
  if (typeof window.initNECaptcha !== 'function') { showToast('验证组件不可用'); return; }
  window.initNECaptcha({
    captchaId: MG_DEFAULT_CONFIG.captchaID,
    element: '#captcha-slot',
    mode: 'float',
    width: '300px',
    onVerify(error, ret) {
      if (!error && ret && ret.validate) {
        smsValidation = ret.validate;
        const field = $('#sms-validation');
        if (field) field.value = ret.validate;
        log.info('auth.captcha.ok', { length: ret.validate.length });
        showToast('人机验证已通过');
      }
    },
  }, () => {}, () => showToast('验证组件初始化失败'));
}


let statusTimer = null;
let statusVin = '';

// MG 车况字段名不统一，这里做一次宽松映射
export function mapVehicleStatus(raw) {
  const src = raw && typeof raw === 'object' ? (raw.data ?? raw) : {};
  const num = (...keys) => {
    for (const key of keys) {
      const value = src[key] ?? src[key.toUpperCase()];
      const parsed = Number(value);
      if (Number.isFinite(parsed)) return parsed;
    }
    return null;
  };
  const pick = (...keys) => {
    for (const key of keys) {
      const value = src[key];
      if (typeof value === 'string' && value) return value;
      if (typeof value === 'boolean') return value;
    }
    return null;
  };
  const mapped = {};
  const fuel = num('fuel', 'fuelPct', 'fuel_percent', 'oil', 'veh_fuel_level');
  const range = num('range', 'rangeKm', 'endurance', 'battery_pack_range', 'fuel_range');
  const mileage = num('mileage', 'odometer', 'totalMileage', 'veh_total_mileage');
  const coolant = num('coolant', 'waterTemp', 'engineTemp', 'veh_coolant_temp');
  const consumption = num('consumption', 'fuelConsumption', 'avgFuel');
  if (fuel !== null) mapped.fuel = Math.max(0, Math.min(100, fuel));
  if (range !== null) mapped.range = Math.round(range);
  if (mileage !== null) mapped.mileage = Math.round(mileage);
  if (coolant !== null) mapped.coolant = Math.round(coolant);
  if (consumption !== null) mapped.consumption = Math.round(consumption * 10) / 10;
  const locked = pick('locked', 'lockStatus', 'doorLock');
  if (typeof locked === 'boolean') mapped.locked = locked;
  else if (locked === '1' || locked === 'LOCKED' || locked === 'locked') mapped.locked = true;
  else if (locked === '0' || locked === 'UNLOCKED' || locked === 'unlocked') mapped.locked = false;
  mapped.syncedAt = new Date().toISOString();
  return mapped;
}

async function refreshStatus({ silent = false } = {}) {
  const record = tokenStore.read();
  if (!record || !baseUrl || !statusVin) {
    if (!silent) showToast(statusVin ? '先登录账号' : '先登录并读到车辆 VIN');
    return;
  }
  try {
    session = { ...session, message: '正在刷新车况…' };
    if (!silent) refreshAuthViews();
    const auth = createAuth({ baseUrl, onEvent: logNetEvent });
    const raw = await auth.vehicleStatus({ token: record.token, vin: statusVin });
    const mapped = mapVehicleStatus(raw);
    const keys = Object.keys(mapped).filter(key => key !== 'syncedAt');
    if (!keys.length) {
      log.warn('status.empty', { vin: statusVin, keys: Object.keys(raw || {}).slice(0, 10).join(',') });
      session = { ...session, message: '车况接口没有返回可识别字段，见日志 keys' };
      refreshAuthViews();
      return;
    }
    liveStatus = { ...(liveStatus || {}), ...mapped };
    log.info('status.ok', { vin: statusVin, fields: keys.join(',') });
    session = { ...session, state: 'connected', message: `车况已更新 · ${keys.length} 项` };
    renderPreview();
    refreshAuthViews();
    if (!silent) showToast('车况已刷新');
  } catch (error) {
    log.error('status.failed', { code: error.code ?? 'STATUS', reason: error.message });
    session = { ...session, message: `[${error.code ?? 'STATUS'}] ${error.message}` };
    refreshAuthViews();
    if (!silent) showToast('刷新失败，看日志');
  }
}

function startStatusPolling(seconds = 60) {
  stopStatusPolling();
  if (!seconds) return;
  statusTimer = setInterval(() => { refreshStatus({ silent: true }); }, seconds * 1000);
}

function stopStatusPolling() {
  if (statusTimer) { clearInterval(statusTimer); statusTimer = null; }
}


const EDITOR_OPEN_KEY = 'driveframe.editor.open.v1';

function setEditorOpen(open) {
  const panel = $('#editor-panel');
  const body = $('#editor-body');
  const toggle = $('#editor-toggle');
  const hint = $('#editor-hint');
  if (!panel || !body) return;
  panel.classList.toggle('is-open', open);
  body.hidden = !open;
  if (toggle) toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
  if (hint) hint.textContent = open ? '收起' : '点击展开';
  try { localStorage.setItem(EDITOR_OPEN_KEY, open ? '1' : '0'); } catch {}
}

function toggleEditor() {
  const panel = $('#editor-panel');
  setEditorOpen(!panel?.classList.contains('is-open'));
}

function clearSession() {
  tokenStore.clear();
  liveStatus = null;
  session = { state: 'idle', message: '未验证', vehicle: null, syncedAt: null };
  renderAll();
  showToast('本地令牌已清除，画布回到演示数据');
}
function renderSendButton() {
  const button = $('#sms-send');
  if (!button) return;
  button.disabled = smsCountdown > 0;
  button.textContent = smsCountdown > 0 ? `${smsCountdown}s` : '发送验证码';
}
function startCountdown(seconds) {
  smsCountdown = Math.max(0, Math.min(60, Number(seconds) || 60));
  clearInterval(smsTimer);
  renderSendButton();
  smsTimer = setInterval(() => {
    smsCountdown -= 1;
    renderSendButton();
    if (smsCountdown <= 0) { clearInterval(smsTimer); smsTimer = null; }
  }, 1000);
}
async function sendSmsCode() {
  const base = ($('#auth-base')?.value || '').trim().replace(/\/+$/, '');
  let phone;
  try { phone = normalizePhone($('#sms-phone')?.value || ''); }
  catch (error) { log.warn('auth.phone-invalid', { reason: error.message }); showToast(error.message); return; }
  smsValidation = ($('#sms-validation')?.value || '').trim();
  if (!smsValidation) { showToast('先点「过人机验证」拿到 token'); openCaptcha(); return; }
  baseUrl = base;
  if (base) localStorage.setItem(BASE_KEY, base); else localStorage.removeItem(BASE_KEY);
  smsPhone = phone;
  log.info('auth.send-code', { baseUrl: base, phone });
  const button = $('#sms-send');
  if (button) { button.disabled = true; button.textContent = '发送中…'; }
  try {
    const result = await createAuth({ baseUrl: base, onEvent: logNetEvent }).sendCode({ phone, validation: smsValidation });
    log.info('auth.send-code.ok', { path: MG_PATHS.sendCode, sid: result.sid, hasErrp: Boolean(result.raw?.err_resp) });
    session = { ...session, message: `验证码已请求发送 · ${phone.replace(/^(\d{3})\d{4}/, '$1****')}${smsValidation ? '' : ' · 未填人机验证 token'}` };
    refreshAuthViews();
    startCountdown(60);
    showToast('验证码已发送');
  } catch (error) {
    smsCountdown = 0;
    log.error('auth.send-code.failed', { code: error.code ?? 'SMS', reason: error.message });
    session = { ...session, state: 'failed', message: `[${error.code ?? 'SMS'}] ${error.message}${error.code === '21102' || error.code === '21101' ? ' · 先过人机验证再发码' : ''}` };
    renderAll();
    showToast('验证码发送失败');
  }
}
async function smsLogin() {
  const base = String($('#auth-base')?.value ?? baseUrl ?? '').trim().replace(/\/+$/, '');
  let phone;
  let code;
  try {
    phone = normalizePhone($('#sms-phone')?.value || '');
    code = normalizeCode($('#sms-code')?.value || '');
  } catch (error) { log.warn('auth.form-invalid', { reason: error.message }); showToast(error.message); return; }
  smsPhone = phone;
  log.info('auth.sms-login', { baseUrl: base, phone, codeLength: code.length });
  session = { state: 'pending', message: '正在登录…', vehicle: null, syncedAt: null };
  refreshAuthViews();
  const button = $('#sms-login');
  if (button) { button.disabled = true; button.textContent = '登录中…'; }
  try {
    const auth = createAuth({ baseUrl: base, onEvent: logNetEvent });
    const result = await auth.verify({ phone, vcode: code, deviceId });
    tokenStore.save(result.token);
    log.info('auth.sms-login.ok', { path: MG_PATHS.login, token: result.token });
    let cars = [];
    try { cars = await auth.vehicles({ token: result.token }); }
    catch (error) { log.warn('auth.vehicles-failed', { code: error.code ?? 'MG', reason: error.message }); }
    session = {
      state: 'connected',
      message: `已登录 · 绑定车辆 ${cars.length} 台${cars[0]?.vin ? ` · ${cars[0].vin}` : ''}${cars.length ? '' : ' · 车况需下一次请求刷新'}`,
      vehicle: cars[0] || null,
      syncedAt: new Date().toISOString(),
    };
    statusVin = cars[0]?.vin || cars[0]?.VIN || cars[0]?.vehicleVin || '';
    renderAll();
    if (statusVin) {
      await refreshStatus({ silent: true });
      startStatusPolling(60);
    }
    showToast(cars.length ? `短信登录成功，读到 ${cars.length} 台车` : '短信登录成功（未读到车辆）');
  } catch (error) {
    log.error('auth.sms-login.failed', { code: error.code ?? 'SMS', reason: error.message, status: error?.status ?? 0 });
    session = { state: 'failed', message: `[${error.code ?? 'SMS'}] ${error.message}`, vehicle: null, syncedAt: null };
    renderAll();
    showToast('登录失败，看账号页签里的原因');
  }
}
function logNetEvent(event) {
  const base = { method: event.method, path: event.path };
  if (event.phase === 'request') {
    log.debug('net.request', { ...base, hasToken: event.hasToken, body: event.form ?? event.body });
    return;
  }
  const detail = { ...base, status: event.status, code: event.appCode, ms: event.ms };
  if (event.message) detail.message = event.message;
  if (event.keys) detail.keys = event.keys;
  if (event.dataKeys) detail.data = event.dataKeys;
  if (event.ok) log.info('net.response', detail);
  else log.error('net.response', detail);
}
function logMeta() {
  return {
    session: session.state,
    baseUrl,
    agent: navigator.userAgent,
    timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    version: '1.0.0',
  };
}
function updateLogBadge() {
  const badge = $('#log-badge');
  if (!badge) return;
  const errors = log.count('error');
  badge.hidden = errors === 0;
  badge.textContent = errors > 99 ? '99+' : String(errors);
}
function renderLog() {
  const entries = log.list(logFilter);
  $('#log-count').textContent = `${entries.length} / ${log.count()} 条`;
  $('#log-meta').textContent = `登录态 ${session.state} · 服务 ${baseUrl || '未填写'} · 上限 300 条 · 本机存储`;
  $('#log-list').innerHTML = entries.length
    ? entries.slice().reverse().map(entry => {
      const data = Object.entries(entry.data)
        .map(([key, value]) => `${key}=${value !== null && typeof value === 'object' ? JSON.stringify(value) : value}`)
        .join(' ');
      return `<li class="log-item" data-level="${entry.level}"><time>${entry.t.slice(11, 19)}</time><b>${entry.level.toUpperCase()}</b><span class="log-event">${escapeHTML(entry.event)}</span><span class="log-data">${escapeHTML(data)}</span></li>`;
    }).join('')
    : '<li class="log-empty">暂无记录</li>';
  document.querySelectorAll('[data-log-filter]').forEach(button => {
    button.classList.toggle('is-active', (button.dataset.logFilter || null) === logFilter);
  });
  updateLogBadge();
}
function openLog() {
  $('#log-sheet').hidden = false;
  log.info('ui.log-open', { entries: log.count() });
  renderLog();
  $('#log-sheet .log-panel')?.focus();
}
function closeLog() {
  $('#log-sheet').hidden = true;
}
async function copyLog() {
  const text = log.exportText(logMeta());
  try {
    await navigator.clipboard.writeText(text);
    showToast('日志已复制到剪贴板');
  } catch {
    const area = document.createElement('textarea');
    area.value = text;
    area.style.position = 'fixed';
    area.style.opacity = '0';
    document.body.append(area);
    area.select();
    const ok = document.execCommand('copy');
    area.remove();
    showToast(ok ? '日志已复制到剪贴板' : '复制被拦截，请用「下载 .log」');
  }
}

async function shareLog() {
  const text = log.exportText(logMeta());
  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  const filename = `driveframe-log-${stamp}.log`;
  const bridge = globalThis.webkit?.messageHandlers?.share;
  if (bridge && typeof bridge.postMessage === 'function') {
    bridge.postMessage({ filename, text });
    showToast('已打开系统分享');
    log.info('ui.log-share', { via: 'native', bytes: text.length });
    return;
  }
  if (navigator.share) {
    try {
      await navigator.share({ title: 'Driveframe Studio 日志', text });
      showToast('已唤起分享');
      return;
    } catch (error) {
      log.warn('ui.log-share-cancelled', { reason: error?.message || 'cancelled' });
    }
  }
  const blob = new Blob([text], { type: 'text/plain;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url; anchor.download = filename;
  document.body.append(anchor); anchor.click(); anchor.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  showToast('已导出文件');
}

function downloadLog() {
  const text = log.exportText(logMeta());
  const blob = new Blob([text], { type: 'text/plain;charset=utf-8' });
  const url = URL.createObjectURL(blob);
  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = `driveframe-log-${stamp}.log`;
  document.body.append(anchor);
  anchor.click();
  anchor.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  showToast('日志文件已生成');
}
function exportDesign() {
  const payload = { app: 'Driveframe Studio', exportedAt: new Date().toISOString(), design };
  const blob = new Blob([`${JSON.stringify(payload, null, 2)}\n`], { type: 'application/json' });
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = `driveframe-${(design.profile.name || 'design').trim().replace(/[^\p{L}\p{N}-]+/gu, '-').replace(/^-|-$/g, '').slice(0, 28) || 'design'}.json`;
  document.body.append(anchor);
  anchor.click();
  anchor.remove();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
  showToast('设计方案已导出为 JSON');
}
async function importDesign(file) {
  if (!file) return;
  if (file.size > 1024 * 1024) throw new Error('方案文件不能超过 1 MB');
  const parsed = JSON.parse(await file.text());
  design = normalizeDesign(parsed);
  renderAll();
  showToast('方案已导入并自动保存');
}

// Editor interactions: text and slider edits update the canvas without rebuilding focused controls.
document.addEventListener('click', event => {
  const tab = event.target.closest('[data-tab]');
  if (tab) { activeTab = tab.dataset.tab; renderEditor(); return; }
  const openTab = event.target.closest('[data-open-tab]');
  if (openTab) { activeTab = openTab.dataset.openTab; renderEditor(); $('.editor-panel').scrollIntoView({ behavior: 'smooth', block: 'start' }); return; }
  const modeButton = event.target.closest('[data-mode]');
  if (modeButton) { design.appearance.mode = modeButton.dataset.mode; renderAll(); return; }
  const accentButton = event.target.closest('[data-accent]');
  if (accentButton) { design.appearance.accent = accentButton.dataset.accent; renderAll(); return; }
  const moveButton = event.target.closest('[data-move]');
  if (moveButton) { const group = moveButton.dataset.move; design[group] = moveItem(design[group], moveButton.dataset.id, moveButton.dataset.direction); renderAll(); return; }
  const viewButton = event.target.closest('[data-view]');
  if (viewButton) {
    activeView = viewButton.dataset.view;
    stage.classList.toggle('is-widget', activeView === 'widget');
    stage.classList.toggle('is-phone', activeView === 'phone');
    document.querySelectorAll('[data-view]').forEach(button => { button.classList.toggle('is-active', button === viewButton); button.setAttribute('aria-pressed', String(button === viewButton)); });
    $('.stage-caption').innerHTML = `<span class="caption-swatch"></span>${activeView === 'phone' ? '手机端画布' : '桌面小组件'} <span>·</span> 预览数据为固定演示样例`;
    return;
  }
  const action = event.target.closest('[data-demo-action]');
  if (action) {
    const id = action.dataset.demoAction;
    if (id === 'lock') { window.demoLocked = !window.demoLocked; renderPreview(); showToast(window.demoLocked ? '演示：车辆已解锁' : '演示：车辆已锁定'); }
    else if (id === 'climate') showToast('演示：已打开空调控制面板');
    else if (id === 'locate') showToast('演示：车辆位置为上海 · 示例道路');
    else if (id === 'trunk') showToast('演示：尾门操作确认');
    return;
  }
  if (event.target.closest('#auth-verify')) { verifyToken(); return; }
  const authModeButton = event.target.closest('[data-auth-mode]');
  if (authModeButton) {
    authMode = authModeButton.dataset.authMode;
    if (dockView === 'mine') renderMine(); else renderEditor();
    return;
  }
  if (event.target.closest('#sms-captcha')) { openCaptcha(); return; }
  if (event.target.closest('[data-captcha-close]')) { const host = $('#captcha-host'); if (host) host.hidden = true; return; }
  if (event.target.closest('#sms-send')) { sendSmsCode(); return; }
  if (event.target.closest('#sms-login')) { smsLogin(); return; }
  if (event.target.closest('#auth-clear')) { clearSession(); return; }
  if (event.target.closest('#log-share')) { shareLog(); return; }
  if (event.target.closest('#log-copy')) { copyLog(); return; }
  if (event.target.closest('#log-download')) { downloadLog(); return; }
  if (event.target.closest('#log-clear')) {
    if (window.confirm('清空本机日志？')) { log.clear(); renderLog(); updateLogBadge(); showToast('日志已清空'); }
    return;
  }
  if (event.target.closest('#import-button')) { $('#import-file').click(); return; }
  if (event.target.closest('#export-button, #export-button-side')) { exportDesign(); return; }
  if (event.target.closest('#reset-button')) {
    if (window.confirm('恢复默认方案？当前本地设计将被替换。')) { design = createDefaultDesign(); activeTab = 'appearance'; renderAll(); showToast('已恢复默认方案'); }
    return;
  }
  if (event.target.closest('#editor-toggle')) { toggleEditor(); return; }
  if (event.target.closest('#refresh-status')) { refreshStatus(); return; }
  if (event.target.closest('#fullscreen-button')) { stage.classList.toggle('is-expanded'); return; }
});

document.addEventListener('input', event => {
  const profileField = event.target.closest('[data-profile]');
  if (profileField) {
    design.profile[profileField.dataset.profile] = profileField.value;
    renderPreview(); persist();
    return;
  }
  const slider = event.target.closest('[data-setting]');
  if (slider) {
    const key = slider.dataset.setting;
    design.appearance[key] = Number(slider.value);
    const output = document.querySelector(`[data-range-value="${key}"]`);
    if (output) output.textContent = key === 'radius' ? `${slider.value}px` : `${Math.round(Number(slider.value) * 100)}%`;
    renderPreview(); persist();
  }
});
document.addEventListener('change', event => {
  const baseField = event.target.closest('#auth-base');
  if (baseField) {
    baseUrl = baseField.value.trim().replace(/\/+$/, '');
    if (baseUrl) localStorage.setItem(BASE_KEY, baseUrl); else localStorage.removeItem(BASE_KEY);
    return;
  }
  const checkbox = event.target.closest('[data-visible-group]');
  if (!checkbox) return;
  const group = checkbox.dataset.visibleGroup;
  const target = design[group].find(item => item.id === checkbox.dataset.id);
  if (target) target.visible = checkbox.checked;
  renderAll();
});
$('#import-file').addEventListener('change', async event => {
  try { await importDesign(event.target.files?.[0]); }
  catch (error) { showToast(`导入失败：${error.message || 'JSON 格式无效'}`); }
  finally { event.target.value = ''; }
});

const storedToken = tokenStore.read();
if (storedToken) {
  session = { state: 'idle', message: `已保存 ${maskToken(storedToken.token)}，点「校验并登录」连接`, vehicle: null, syncedAt: null };
}
if (!baseUrl) baseUrl = MG_BASE;

renderAll();

/* ==================== 底部 Dock：车控 / 蓝牙 / 我的 ==================== */
function dockViewLabel() {
  return { idle: '未连接', scanning: '扫描中', connected: '已连接' }[ble.state] || '未连接';
}

function accountPanelHTML() {
  const record = tokenStore.read();
  const masked = record ? maskToken(record.token) : '';
  const label = { idle: '未验证', pending: '校验中', connected: '已连接', failed: '失败' }[session.state];
  const tone = session.state === 'connected' ? 'ok' : session.state === 'failed' ? 'err' : '';

  const baseBlock = `
    <label class="field-label" for="auth-base">服务地址</label>
    <input id="auth-base" class="text-field" type="url" value="${escapeHTML(baseUrl)}" placeholder="https://mp.ebanma.com" spellcheck="false">`;

  const tokenBlock = `
    <label class="field-label" for="auth-token">访问令牌</label>
    <textarea id="auth-token" class="token-area" spellcheck="false" autocomplete="off" placeholder="粘贴 Bearer 后的令牌，前缀与空白会自动清掉">${escapeHTML(record?.token || '')}</textarea>
    <div class="auth-actions">
      <button class="auth-button" id="auth-verify" type="button">${session.state === 'connected' ? '重新校验' : '校验并登录'}</button>
      <button class="auth-button is-quiet" id="auth-clear" type="button">清除令牌</button>
    </div>`;

  const smsBlock = `
    <label class="field-label" for="sms-phone">手机号</label>
    <input id="sms-phone" class="text-field" type="tel" inputmode="numeric" maxlength="13" value="${escapeHTML(smsPhone)}" placeholder="11 位手机号" autocomplete="tel">
    <div class="sms-gap"></div>
    <label class="field-label" for="sms-validation">人机验证 token（易盾）</label>
    <div class="sms-row">
      <input id="sms-validation" class="text-field" type="text" autocomplete="off" placeholder="NECaptchaValidate" value="${escapeHTML(smsValidation)}">
      <button class="auth-button is-quiet" id="sms-captcha" type="button">过人机验证</button>
    </div>
    <div class="captcha-host" id="captcha-host" hidden>
      <div class="captcha-slot" id="captcha-slot"></div>
      <button class="auth-button is-quiet" data-captcha-close type="button">关闭</button>
    </div>
    <div class="sms-gap"></div>
    <label class="field-label" for="sms-code">验证码</label>
    <div class="sms-row">
      <input id="sms-code" class="text-field" type="text" inputmode="numeric" maxlength="8" placeholder="短信验证码" autocomplete="one-time-code">
      <button class="auth-button is-quiet" id="sms-send" type="button" ${smsCountdown > 0 ? 'disabled' : ''}>${smsCountdown > 0 ? `${smsCountdown}s` : '发送验证码'}</button>
    </div>
    <div class="auth-actions">
      <button class="auth-button" id="sms-login" type="button">登录并连接</button>
      <button class="auth-button is-quiet" id="auth-clear" type="button">清除令牌</button>
    </div>`;

  return `<article class="card mine-card">
    <div class="mine-head">
      <div><p class="eyebrow">ACCOUNT</p><h2>账号登录</h2></div>
      <span class="auth-pill" data-state="${session.state}"><i></i>${label}</span>
    </div>
    <p class="mine-sub">${record ? `<span class="masked-token">${masked}</span>` : '尚未保存令牌'}${liveStatus ? ' · 已拉取车况' : ' · 离线演示数据'}</p>
    <div class="auth-mode-switch">
      <button class="auth-mode ${authMode === 'token' ? 'is-active' : ''}" data-auth-mode="token" type="button"><b>手动令牌</b><small>粘贴已抓取的 token</small></button>
      <button class="auth-mode ${authMode === 'sms' ? 'is-active' : ''}" data-auth-mode="sms" type="button"><b>短信登录</b><small>手机号 + 验证码</small></button>
    </div>
    <div class="auth-form">
      ${baseBlock}
      ${authMode === 'token' ? tokenBlock : smsBlock}
    </div>
    <div class="auth-result ${session.message && session.state !== 'idle' ? 'is-visible' : ''}" data-tone="${tone}">${escapeHTML(session.message || '')}</div>
    <div class="auth-steps">${authMode === 'token'
      ? '<span><b>1</b> 填服务地址 → <b>2</b> 粘贴令牌 → <b>3</b> 校验</span><span>校验请求 <b>/api/v1/vehicle/status</b>，通过后画布换成真实车况。</span>'
      : '<span><b>1</b> 填服务地址 → <b>2</b> 发验证码 → <b>3</b> 登录</span><span>登录成功后自动校验令牌，再拉一次车况填进画布。</span>'}</div>
  </article>`;
}

function logRowsHTML(entries, emptyText = '暂无记录') {
  if (!entries.length) return `<li class="log-empty">${emptyText}</li>`;
  return entries.slice().reverse().map(entry => {
    const data = Object.entries(entry.data)
      .map(([key, value]) => `${key}=${value !== null && typeof value === 'object' ? JSON.stringify(value) : value}`)
      .join(' ');
    return `<li class="log-item" data-level="${entry.level}"><time>${entry.t.slice(11, 19)}</time><b>${entry.level.toUpperCase()}</b><span class="log-event">${escapeHTML(entry.event)}</span><span class="log-data">${escapeHTML(data)}</span></li>`;
  }).join('');
}

function logPanelHTML() {
  return `<article class="card mine-card">
    <div class="mine-head">
      <div><p class="eyebrow">DIAGNOSTICS</p><h2>日志监控</h2></div>
      <span class="log-count" id="mine-log-count"></span>
    </div>
    <div class="log-meta" id="mine-log-meta"></div>
    <div class="segmented" role="group" aria-label="日志筛选">
      <button class="segment" data-log-filter-inline="" type="button">全部</button>
      <button class="segment" data-log-filter-inline="warn" type="button">警告+</button>
      <button class="segment" data-log-filter-inline="error" type="button">仅错误</button>
    </div>
    <ol class="log-list log-list-inline" id="mine-log-list"></ol>
    <div class="log-foot">
      <button class="auth-button" data-log-action="share" type="button">分享</button>
      <button class="auth-button is-quiet" data-log-action="copy" type="button">复制</button>
      <button class="auth-button is-quiet" data-log-action="download" type="button">下载</button>
    </div>
    <div class="log-foot log-foot-secondary">
      <button class="auth-button is-quiet" data-log-action="clear" type="button">清空日志</button>
    </div>
  </article>`;
}

function aboutPanelHTML() {
  return `<article class="card mine-card">
    <div class="mine-head"><div><p class="eyebrow">ABOUT</p><h2>关于</h2></div><span class="file-badge">v0.5</span></div>
    <div class="about-rows">
      <div><span>车型方案</span><b>${escapeHTML(design.profile.name || '—')}</b></div>
      <div><span>动力形式</span><b>燃油 95#</b></div>
      <div><span>数据来源</span><b>${liveStatus ? '令牌接口' : '本地演示'}</b></div>
      <div><span>存储位置</span><b>本机 localStorage</b></div>
    </div>
  </article>`;
}

function renderMineLog() {
  const list = $('#mine-log-list');
  if (!list) return;
  const entries = log.list(inlineLogFilter);
  list.innerHTML = logRowsHTML(entries, '还没有日志，做一次登录就会记录');
  $('#mine-log-count').textContent = `${entries.length} / ${log.count()} 条`;
  $('#mine-log-meta').textContent = `登录态 ${session.state} · 服务 ${baseUrl || '未填写'} · 上限 300 条`;
  document.querySelectorAll('[data-log-filter-inline]').forEach(button => {
    button.classList.toggle('is-active', (button.dataset.logFilterInline || null) === inlineLogFilter);
  });
}

function renderMine() {
  const body = $('#mine-body');
  if (!body) return;
  body.innerHTML = accountPanelHTML() + logPanelHTML() + aboutPanelHTML();
  renderMineLog();
}

function bleDevicesHTML() {
  if (!ble.scanned) return '<p class="empty-note">点「扫描设备」查找附近的数字钥匙。</p>';
  const devices = [
    { id: 'MG7-BLE-0526', name: '暮影 MG7 · 数字钥匙', signal: ble.signal, current: ble.state === 'connected' },
    { id: 'GARAGE-01', name: '车库门控制器', signal: -86, current: false },
  ];
  return devices.map(device => `<button class="ble-device ${device.current ? 'is-current' : ''}" data-ble-connect="${device.id}" type="button">
    <span class="ble-device-icon">⌁</span>
    <span class="ble-device-copy"><b>${device.name}</b><small>${device.id}</small></span>
    <span class="ble-device-signal">${device.signal} dBm</span>
  </button>`).join('');
}

function renderBluetooth() {
  const body = $('#ble-body');
  if (!body) return;
  const stateTone = ble.state === 'connected' ? 'connected' : ble.state === 'scanning' ? 'pending' : 'idle';
  body.innerHTML = `
    <article class="card mine-card">
      <div class="mine-head">
        <div><p class="eyebrow">BLUETOOTH KEY</p><h2>连接状态</h2></div>
        <span class="auth-pill" data-state="${stateTone}"><i></i>${dockViewLabel()}</span>
      </div>
      <div class="ble-hero">
        <div class="ble-dial"><b>${ble.state === 'connected' ? ble.signal : '—'}</b><small>dBm</small></div>
        <div class="ble-meta">
          <div><span>车辆</span><b>${escapeHTML(design.profile.name || '暮影 MG7')}</b></div>
          <div><span>设备</span><b>${ble.device || '未选择'}</b></div>
          <div><span>距车</span><b>${ble.state === 'connected' ? '约 3.2 m' : '—'}</b></div>
        </div>
      </div>
      <div class="auth-actions">
        <button class="auth-button" data-ble="scan" type="button">${ble.scanned ? '重新扫描' : '扫描设备'}</button>
        <button class="auth-button is-quiet" data-ble="${ble.state === 'connected' ? 'disconnect' : 'connect'}" type="button">${ble.state === 'connected' ? '断开连接' : '连接钥匙'}</button>
      </div>
      <div class="auth-hint">演示环境不发起真实蓝牙配对，只模拟状态与信号。</div>
    </article>

    <article class="card mine-card">
      <div class="mine-head"><div><p class="eyebrow">PASSIVE ENTRY</p><h2>无感开关锁</h2></div></div>
      <label class="switch-row"><span>近车自动解锁</span><input type="checkbox" data-ble-toggle="passive" ${ble.passive ? 'checked' : ''}><i></i></label>
      <label class="switch-row"><span>离车自动闭锁</span><input type="checkbox" data-ble-toggle="lockOnLeave" ${ble.lockOnLeave ? 'checked' : ''}><i></i></label>
      <div class="range-wrap">
        <div class="range-label"><span>触发阈值</span><span id="ble-threshold-label">${ble.threshold} dBm</span></div>
        <input type="range" min="-90" max="-50" step="1" value="${ble.threshold}" data-ble-threshold aria-label="触发阈值">
      </div>
      <div class="auth-hint">阈值越高越依赖近距离；信号会被车身与地库环境削弱。</div>
    </article>

    <article class="card mine-card">
      <div class="mine-head"><div><p class="eyebrow">PAIRED</p><h2>可用设备</h2></div><span class="log-count">${ble.scanned ? '2 个' : '—'}</span></div>
      <div class="ble-devices">${bleDevicesHTML()}</div>
    </article>`;
}

function setDockView(next) {
  dockView = next;
  document.querySelectorAll('[data-dock]').forEach(button => {
    const active = button.dataset.dock === next;
    button.classList.toggle('is-active', active);
    button.setAttribute('aria-current', active ? 'page' : 'false');
  });
  document.querySelectorAll('.view').forEach(section => {
    section.hidden = section.id !== `view-${next}`;
  });
  if (next === 'mine') renderMine();
  if (next === 'bluetooth') renderBluetooth();
  log.debug('ui.dock', { view: next });
}

document.addEventListener('click', event => {
  const dockButton = event.target.closest('[data-dock]');
  if (dockButton) { setDockView(dockButton.dataset.dock); return; }

  const bleAction = event.target.closest('[data-ble]');
  if (bleAction) {
    const action = bleAction.dataset.ble;
    if (action === 'scan') {
      ble.state = 'scanning'; ble.scanned = false; renderBluetooth();
      log.info('ble.scan.start', { threshold: ble.threshold });
      setTimeout(() => {
        ble.scanned = true; ble.state = 'idle'; ble.device = '';
        renderBluetooth();
        log.info('ble.scan.done', { found: 2, best: ble.signal });
      }, 700);
    } else if (action === 'connect') {
      ble.state = 'connected'; ble.device = 'MG7-BLE-0526'; ble.scanned = true;
      renderBluetooth(); renderMineLog();
      log.info('ble.connect', { device: ble.device, dbm: ble.signal });
      showToast('已模拟连接数字钥匙');
    } else if (action === 'disconnect') {
      ble.state = 'idle'; ble.device = '';
      renderBluetooth(); renderMineLog();
      log.warn('ble.disconnect', { device: 'MG7-BLE-0526' });
      showToast('已断开蓝牙钥匙');
    }
    return;
  }

  const bleDevice = event.target.closest('[data-ble-connect]');
  if (bleDevice) {
    ble.state = 'connected'; ble.device = bleDevice.dataset.bleConnect; ble.scanned = true;
    renderBluetooth(); renderMineLog();
    log.info('ble.connect', { device: ble.device, dbm: ble.signal });
    showToast('已模拟连接');
    return;
  }

  const inlineFilter = event.target.closest('[data-log-filter-inline]');
  if (inlineFilter) {
    inlineLogFilter = inlineFilter.dataset.logFilterInline || null;
    renderMineLog();
    return;
  }

  const logAction = event.target.closest('[data-log-action]');
  if (logAction) {
    const action = logAction.dataset.logAction;
    if (action === 'share') shareLog();
    else if (action === 'copy') copyLog();
    else if (action === 'download') downloadLog();
    else if (action === 'clear' && window.confirm('清空本机日志？')) {
      log.clear(); renderMineLog(); updateLogBadge(); showToast('日志已清空');
    }
    return;
  }
});

document.addEventListener('change', event => {
  const toggle = event.target.closest('[data-ble-toggle]');
  if (toggle) {
    ble[toggle.dataset.bleToggle] = toggle.checked;
    log.info('ble.toggle', { key: toggle.dataset.bleToggle, on: toggle.checked });
    return;
  }
});

document.addEventListener('input', event => {
  const threshold = event.target.closest('[data-ble-threshold]');
  if (!threshold) return;
  ble.threshold = Number(threshold.value);
  const label = $('#ble-threshold-label');
  if (label) label.textContent = `${ble.threshold} dBm`;
});

setDockView('control');
