(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const api = window.MGFusion;
  const power = { bev: '纯电动', phev: '插电混动', ice: '燃油' };
  const tireLabels = ['左前', '右前', '左后', '右后'];
  const metrics = [
    ['kWhPer100Km', '平均电耗', 'kWh/100 km'],
    ['litersPer100Km', '平均油耗', 'L/100 km'],
    ['fuelEquivalentPer100Km', '等效油耗', 'L/100 km']
  ];
  const types = [
    ['battery', '动力电量', 'batteryPct'],
    ['fuel', '剩余油量', 'fuelPct']
  ];
  const decimal = new Intl.NumberFormat('zh-CN', { maximumFractionDigits: 1 });
  const fixed = new Intl.NumberFormat('zh-CN', { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  const finite = Number.isFinite;
  const percentage = value => finite(value) && value >= 0 && value <= 100;
  const format = (value, formatter = decimal) => finite(value) ? formatter.format(value) : '—';
  const unit = (value, suffix) => finite(value) ? `${format(value)}${suffix}` : '—';
  const text = (id, value) => { $(id).textContent = value; };
  function el(tag, cls, value) {
    const node = document.createElement(tag);
    if (cls) node.className = cls;
    if (value != null) node.textContent = value;
    return node;
  }
  function icon(name) {
    const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const use = document.createElementNS(svg.namespaceURI, 'use');
    svg.setAttribute('class', 'icon');
    svg.setAttribute('aria-hidden', 'true');
    use.setAttribute('href', `#i-${name}`);
    svg.appendChild(use);
    return svg;
  }
  function gauge(value, label) {
    const meter = el('progress', 'track');
    meter.max = 100;
    meter.value = value;
    meter.setAttribute('aria-label', label);
    return meter;
  }
  function empty(reason) { return el('p', 'empty', reason); }
  function clear(id) {
    const node = $(id);
    node.textContent = '';
    return node;
  }
  function status(id, value, yes, no) {
    text(id, value === true ? yes : value === false ? no : '—');
    $(id).dataset.tone = value === false ? 'attention' : 'neutral';
  }
  function showLevels(vehicle) {
    const node = clear('levels');
    const heading = el('div', 'tile-heading');
    heading.append(icon('fuel'),el('span', '', '剩余油量'));
    const read = el('div', 'tile-number');
    read.append(el('strong', '', format(vehicle.fuelPct)), el('small', '', '%'));
    node.append(heading,read);
    const meter=clear('fuel-meter');
    if(percentage(vehicle.fuelPct))meter.append(gauge(vehicle.fuelPct,'剩余油量'));
    else {meter.append(el('div','unknown-meter'));}
    const fuel=energyNote(vehicle,'fuel'), range=energyNote(vehicle,'range');
    text('range-note',fuel===range?fuel:`油量 · ${fuel}\n续航 · ${range}`);
  }
  function showTires(readings) {
    const node = clear('tires');
    tireLabels.forEach((label, index) => {
      const cell = el('div', 'tire');
      cell.append(el('small', '', label), el('b', '', format(readings && readings[index], fixed)));
      node.appendChild(cell);
    });
  }
  function showMetrics(id, result, keys) {
    const node = clear(id);
    metrics.forEach(([key, label, measure]) => {
      if (!result || !finite(result[key]) || (keys && !keys.includes(key))) return;
      const item = el('div', 'metric');
      const readout = el('div');
      readout.append(el('strong', '', fixed.format(result[key])), document.createTextNode(' '), el('small', '', measure));
      item.append(el('p', '', label), readout);
      node.appendChild(item);
    });
    if (!node.children.length) node.appendChild(empty('此样本没有可估算的区间能耗。'));
  }
  function showSnapshots(before, after) {
    const node = clear('snapshots');
    const pairs = [['前次', before || {}], ['本次', after || {}]];
    const rows = [['odometer', '里程表', 'odometerKm', ' km'], ...types.map(([kind, label, key]) => [kind, label, key, '%'])];
    rows.forEach(([kind, label, key, suffix]) => {
      const valid = kind === 'odometer' ? finite : percentage;
      if (!pairs.some(([, snap]) => valid(snap[key]))) return;
      const row = el('div', 'snap-row');
      row.dataset.kind = kind;
      row.appendChild(el('h4', '', label));
      pairs.forEach(([when, snap]) => {
        const value = snap[key];
        const point = el('div', 'snap-point');
        point.append(el('span', '', when), el('b', '', valid(value) ? unit(value, suffix) : '—'));
        if (kind !== 'odometer' && valid(value)) point.appendChild(gauge(value, `${when}${label}`));
        row.appendChild(point);
      });
      node.appendChild(row);
    });
    if (!node.children.length) node.appendChild(empty('没有可对比的快照读数。'));
  }
  const tabs = [$('tab-dash'), $('tab-keys'), $('tab-location'), $('tab-mine')];
  const panels = [$('dashboard'), $('keys'), $('location'), $('mine')];
  let activeTab = 0;
  function activate(index, focus) {
    activeTab = index;
    tabs.forEach((tab, i) => {
      tab.setAttribute('aria-selected', String(index === i));
      tab.tabIndex = index === i ? 0 : -1;
      panels[i].hidden = index !== i;
    });
    if (focus) tabs[index].focus();
  }
  function render(vehicle, index) {
    const { previousSnapshot, snapshot, tankLiters, batteryKWh, powertrain } = vehicle;
    const vehicleName = '我的 MG7';
    const detail = [vehicle.brand, vehicle.model].filter(Boolean).join(' / ');
    $('hero').dataset.powertrain = powertrain;
    text('vehicle-index', `GARAGE / ${String(index + 1).padStart(2, '0')}`);
    text('vehicle-name', vehicleName);
    text('vehicle-model', 'MG7 · 燃油');
    text('range', format(vehicle.rangeKm));

    text('powertrain', power[powertrain] || '动力类型未知');
    text('updated', vehicle.updatedLabel || '尚未同步 · 点击右上角刷新');
    status('windows', vehicle.windowsClosed, '已关闭', '未关闭');
    text('cabin', unit(vehicle.cabin, '°C'));
    text('mileage', unit(vehicle.snapshot && vehicle.snapshot.odometerKm, ' km'));
    status('ac-readout', vehicle.acOn, '已开启', '已关闭');
    const health = $('vehicle-health');
    const hasReadings = vehicle.live && vehicle.recognized && vehicle.recognized.length;
    const completeFuel = finite(vehicle.fuelPct) && finite(vehicle.rangeKm);
    const energyTime = vehicle.energyReportedAt;
    const recent = completeFuel && finite(energyTime) && energyTime<=Date.now()+60000 && Date.now()-energyTime<5*60000;
    health.textContent = !hasReadings ? '未同步' : !completeFuel ? '燃油待上报' : !finite(energyTime) ? '上报时间未知' : recent ? '最近上报' : '历史车况';
    health.className = recent ? 'tag tag-green' : hasReadings ? 'tag tag-amber' : 'tag tag-neutral';
    status('lock', vehicle.locked, '已锁止', '未锁止');
    status('doors', vehicle.doorsClosed, '全部关闭', '有车门未关');
    showLevels(vehicle);
    showTires(vehicle.tirePressureBar);
    window.ChejingStatus.render(vehicle);
    let result = null;
    if (snapshot && previousSnapshot) {
      try { result = api.calculateEnergy(previousSnapshot, snapshot, { tankLiters, batteryKWh }, powertrain); } catch (_) { /* Keep vehicle status usable without the calculation. */ }
    }
    text('energy-car', `${vehicleName} · ${power[powertrain] || '演示车型'}`);
    text('distance', result && finite(result.distanceKm) ? `区间里程 ${unit(result.distanceKm, ' km')}` : '未获得有效区间里程');
    showMetrics('metrics', result);
    const primary = metrics.slice(0, 2).map(([key]) => key);
    showMetrics('peek-metrics', result, result && primary.some(key => finite(result[key])) ? primary : null);
    showSnapshots(previousSnapshot, snapshot);
    activate(activeTab, false);
  }
  const vehicles = api && Array.isArray(api.demoVehicles) ? api.demoVehicles : [];
  if (!vehicles.length || typeof api.vehicleById !== 'function') {
    text('notice', '演示数据未能载入，请确认本地逻辑文件已与页面一起打包。');
    $('notice').hidden = false;
    tabs.forEach(tab => { tab.disabled = true; });
    return;
  }
  let currentIndex = 0;
  function selectVehicle() {
    const entry = vehicles[currentIndex];
    if (liveVehicle) { render(liveVehicle, currentIndex); return; }
    render({name:'我的 MG7', model:'MG7', brand:'名爵', powertrain:'ice', rangeKm:null, fuelPct:null, locked:null, doorsClosed:null, tirePressureBar:[], snapshot:null, previousSnapshot:null, tankLiters:null, batteryKWh:null}, currentIndex);
  }
  tabs.forEach((tab, index) => {
    tab.addEventListener('click', () => activate(index, false));
    tab.addEventListener('keydown', event => {
      const next = event.key === 'Home' ? 0 : event.key === 'End' ? tabs.length - 1 :
        event.key === 'ArrowLeft' ? (index + tabs.length - 1) % tabs.length :
        event.key === 'ArrowRight' ? (index + 1) % tabs.length : undefined;
      if (next === undefined) return;
      event.preventDefault();
      activate(next, true);
    });
  });
  $('jump').addEventListener('click', () => { activate(tabs.indexOf($('tab-mine')), true); $('energy').open = true; $('energy').scrollIntoView({behavior:'smooth'}); });

  const auth = window.MGFusionAuth;
  const authForm = $('auth-form'), authBase = $('auth-base'), authPhone = $('auth-phone');
  const authCode = $('auth-code'), authSend = $('auth-send'), authVerify = $('auth-verify');
  const authSession = $('auth-session'), authSubject = $('auth-subject'), authMessage = $('auth-message');
  const authCaptcha = $('auth-captcha'), captchaOpen = $('auth-captcha-open'), captchaHost = $('captcha-host');
  let authChallenge = null, authBusy = false, resendTimer = null, captchaLoading = null;
  let liveVehicle = null, liveVin = '', liveTimer = null;

  function mapStatus(raw) {
    const vehicle = window.MGFusionTelemetry.mapVehicle(raw);
    const time = vehicle.reportedAt ? new Date(vehicle.reportedAt) : null;
    const date = d => d.toLocaleString('zh-CN', {month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:false});
    vehicle.updatedLabel = time ? `车辆上报 ${date(time)} · 本次读取 ${new Date(vehicle.readAt).toLocaleTimeString('zh-CN',{hour12:false})}` : '已读到车况 · 车辆上报时间缺失';
    return vehicle;
  }
  let refreshPending = null;
  let positionInfo = { state:'unread', point:null };
  function diagnostic(event,detail) { if(window.MGFusionDiagnostics)window.MGFusionDiagnostics.add(event,detail); }
  async function refreshLive(quiet, options) {
    options=options||{};
    if (manualPending && !options.duringManual) return false;
    if (refreshPending) return refreshPending;
    if (!auth || !liveVin) { if (!quiet) { activate(tabs.indexOf($('tab-mine')),true);say('请先登录并获取车辆','error'); } return false; }
    const before=auth.loadSession();
    if (!before || !before.token || before.expiresAt <= Date.now()) { if(!quiet)say('账号会话已过期，请重新登录','error');return false; }
    const expectedVin=liveVin, expectedAccount=before.accountToken||before.token, expectedEpoch=refreshEpoch;
    refreshPending=(async()=>{
      if(!manualPending)$('demo-chip').classList.add('is-refreshing');
      diagnostic('status.start',{mode:'read-only',requested:true});
      try {
        const raw=await auth.vehicleStatus(auth.loadBase(),before.token,expectedVin);
        const after=auth.loadSession();
        if (!after || (after.accountToken||after.token)!==expectedAccount || liveVin!==expectedVin || refreshEpoch!==expectedEpoch) {
          diagnostic('status.discarded',{reason:'account-scope-changed'});return false;
        }
        const incoming=mapStatus(raw);
        const nextPosition=window.MGFusionTelemetry.parsePosition(raw);
        const previously=liveVehicle;
        positionInfo=nextPosition;
        if (incoming.recognized.length) liveVehicle=incoming;
        // Position-only responses must not be rejected by the dashboard field gate.
        renderLocation(); renderQuick(); renderAc();
        if(incoming.recognized.length) {
          render(incoming,currentIndex);
          const oldTime=previously&&previously.reportedAt;
          const fresh=!!incoming.reportedAt&&(!oldTime||incoming.reportedAt>oldTime);
          diagnostic('status.parsed',{fields:incoming.recognized,changed:fresh});
          if(!quiet)say('已读取服务器保存的车况。上报时间见卡片；请求车辆更新请点右上角刷新。','success');
          return options.sample ? incoming : true;
        }
        diagnostic('status.empty',{schema:window.MGFusionDiagnostics&&window.MGFusionDiagnostics.describe(raw),positionState:nextPosition.state});
        $('vehicle-health').textContent = liveVehicle ? '保留上次车况' : '尚无车况';
        $('vehicle-health').className='tag tag-amber';
        if(!quiet)say(nextPosition.state==='ready'?'已读取车辆位置，车况尚未返回可用字段。':'车辆服务暂未返回可用车况，请在「我的 → 日志中心」导出诊断。','error');
        return nextPosition.state==='ready';
      } catch(error) {
        diagnostic('status.failed',{reason:error.message||'读取失败'});
        $('vehicle-health').textContent=liveVehicle?'上次车况':'读取失败';
        $('vehicle-health').className='tag tag-amber';
        const reason=error.message||'读取失败';
        if(panels[activeTab]===$('location')&&!positionInfo.point){$('loc-state').textContent='读取失败';$('loc-address').textContent=reason;}
        if(!quiet)say('车况读取失败：'+reason,'error');
        if(options.sample)throw error;
        return false;
      } finally {
        if(!manualPending)$('demo-chip').classList.remove('is-refreshing');
      }
    })();
    try{return await refreshPending;}finally{refreshPending=null;}
  }
  function startLivePolling(seconds) {
    clearInterval(liveTimer);
    liveTimer=setInterval(()=>{if(!document.hidden)refreshLive(true);},seconds*1000);
  }


  let manualPending = null, lastManualAt = 0, refreshEpoch = 0;
  function refreshScope() {
    const session=auth && auth.loadSession();
    if(!session || !session.token || !liveVin || session.expiresAt<=Date.now())return null;
    return {account:session.accountToken||session.token,vin:liveVin,token:session.token,epoch:refreshEpoch};
  }
  function scopeMatches(scope) {
    const current=refreshScope();
    return !!current&&current.account===scope.account&&current.vin===scope.vin&&current.epoch===scope.epoch;
  }
  function setRefreshProgress(label) {
    const node=$('refresh-progress');if(node){node.textContent=label;node.hidden=!label;}
  }
  async function manualRefresh() {
    if(manualPending)return manualPending;
    const scope=refreshScope();
    if(!scope){activate(tabs.indexOf($('tab-mine')),true);say('请先登录并获取车辆','error');return false;}
    if(lastManualAt && Date.now()-lastManualAt<60000){
      say('车辆更新请求间隔为 60 秒；现在读取最近上报的数据。');
      return refreshLive(false,{duringManual:true});
    }
    manualPending=(async()=>{
      const refreshButton=$('demo-chip');refreshButton.classList.add('is-refreshing');refreshButton.disabled=true;
      try {
        if(refreshPending)await refreshPending;
        if(!scopeMatches(scope)||document.hidden)return false;
        if(!liveVehicle)await refreshLive(true,{duringManual:true});
        if(!scopeMatches(scope)||document.hidden)return false;
        const baseline=liveVehicle;
        const result=await window.MGFusionRefresh.run({
          baseline,current:()=>scopeMatches(scope)&&!document.hidden,
          submit:async()=>{lastManualAt=Date.now();await auth.requestVehicleUpdate(auth.loadBase(),scope.token,scope.vin);},
          read:async()=>{
            const sample=await refreshLive(true,{duringManual:true,sample:true});
            return sample && typeof sample==='object' ? sample : null;
          },
          stage:event=>{
            if(!scopeMatches(scope))return;
            diagnostic('refresh.'+event.state,{attempt:event.attempt,reportTime:event.reportedAt,advanced:event.advanced});
            if(event.state==='requesting')setRefreshProgress('正在请求车辆更新…');
            else if(event.state==='waiting')setRefreshProgress(`等待车辆上报 ${event.attempt||0}/${event.limit||15}`);
          }
        });
        if(!scopeMatches(scope)) {
          const current=refreshScope();
          if(current&&current.account===scope.account&&current.vin===scope.vin)setRefreshProgress('更新等待已停止，回到前台可读取最近上报');
          return false;
        }
        if(result.state==='fresh'){
          setRefreshProgress('已收到本次请求后的车辆上报');say('已收到车辆的新上报，请以卡片上的上报时间为准。','success');return true;
        }
        if(result.state==='cancelled'){
          setRefreshProgress('更新等待已停止，回到前台可读取最近上报');return false;
        }
        setRefreshProgress('车辆尚未更新，保留最近上报数据');
        say('更新请求已提交，但车辆尚未返回本次请求后的新上报。已保留旧读数和上报时间。','error');return false;
      }catch(error){
        if(scopeMatches(scope)){
          diagnostic('refresh.failed',{reason:error.message||'更新失败'});
          setRefreshProgress('车辆更新未完成，已保留最近上报数据');say('车辆更新失败：'+(error.message||'网络错误'),'error');
        }
        return false;
      }finally{
        refreshButton.classList.remove('is-refreshing');refreshButton.disabled=false;
      }
    })();
    try{return await manualPending;}finally{manualPending=null;}
  }
  function energyNote(vehicle, field) {
    const value=field==='fuel'?vehicle.fuelPct:vehicle.rangeKm;
    if(!Number.isFinite(value))return vehicle.live?'暂无上报':'尚未读取车辆';
    const time=field==='fuel'?vehicle.fuelReportedAt:vehicle.rangeReportedAt;
    if(!Number.isFinite(time))return '已读取 · 上报时间未知';
    const label=new Date(time).toLocaleString('zh-CN',{month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:false});
    return `${Date.now()-time>5*60000?'旧上报':'车辆上报'} ${label}`;
  }

  function loadNecaptcha() {
    if (typeof window.initNECaptcha === 'function') return Promise.resolve();
    if (captchaLoading) return captchaLoading;
    captchaLoading = new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = 'https://cstaticdun.126.net/load.min.js';
      script.onload = () => resolve();
      script.onerror = () => reject(new Error('验证组件加载失败，检查网络'));
      document.head.append(script);
    });
    return captchaLoading;
  }

  function say(message, tone) {
    const node = $('auth-message');
    if (!node) return;
    node.textContent = message;
    if (tone !== undefined) node.dataset.tone = tone;
  }

  function setAuthMessage(message, tone) {
    say(message, tone === undefined ? '' : tone);
  }

  function setAuthBusy(value) {
    authBusy = value;
    authBase.disabled = value;
    authPhone.disabled = value;
    authSend.disabled = value;
    authCode.disabled = value || !authChallenge;
    authVerify.disabled = value || !authChallenge;
  }

  function maskedPhone(value) {
    const p = String(value || '');
    return p.length > 7 ? `${p.slice(0, 3)}****${p.slice(-4)}` : `***${p.slice(-2)}`;
  }

  let captchaWaiter = null, captchaValidatedAt = 0;

  function finishCaptcha(error, validate) {
    if (captchaHost) captchaHost.hidden = true;
    const waiter = captchaWaiter;
    captchaWaiter = null;
    if (!waiter) return;
    if (error) waiter.reject(new Error(error));
    else waiter.resolve(validate);
  }

  function openCaptcha() {
    if (captchaWaiter) return captchaWaiter.promise;
    let resolveFn, rejectFn;
    const promise = new Promise((res, rej) => { resolveFn = res; rejectFn = rej; });
    captchaWaiter = { resolve: resolveFn, reject: rejectFn, promise: promise };
    if (captchaHost) captchaHost.hidden = false;
    say('请完成人机验证…');
    loadNecaptcha().then(() => {
      if (typeof window.initNECaptcha !== 'function') { finishCaptcha('验证组件不可用'); return; }
      window.initNECaptcha({
        captchaId: auth.CAPTCHA_ID,
        element: '#captcha-slot',
        mode: 'float',
        width: `${Math.min(300, $('captcha-slot').clientWidth || 280)}px`,
        onVerify(error, ret) {
          if (!error && ret && ret.validate) {
            authCaptcha.value = ret.validate;
            captchaValidatedAt = Date.now();
            finishCaptcha(null, ret.validate);
          }
        }
      }, () => {}, () => finishCaptcha('验证组件初始化失败'));
    }).catch(error => finishCaptcha(error.message || '验证组件加载失败'));
    return promise;
  }

  if (captchaOpen) captchaOpen.addEventListener('click', () => { openCaptcha().catch(() => {}); });
  if ($('captcha-close')) $('captcha-close').addEventListener('click', () => finishCaptcha('已取消人机验证'));

  function showAuthSession(session) {
    const active = Boolean(session && session.subject && session.expiresAt > Date.now());
    authForm.hidden = active; authSession.hidden = !active;
    authSubject.textContent = active ? String(session.subject) : '';
    if (!active) auth.clearSession();
  }
  function countdown(seconds) {
    clearInterval(resendTimer);
    let remaining = Math.max(1, Number(seconds) || 60);
    authSend.disabled = true;
    authSend.textContent = `${remaining}s 后可重发`;
    resendTimer = setInterval(() => {
      remaining--;
      if (remaining > 0) authSend.textContent = `${remaining}s 后可重发`;
      else { clearInterval(resendTimer); authSend.textContent = '发送验证码'; authSend.disabled = authBusy; }
    }, 1000);
  }
  if (auth) {
    authBase.value = auth.loadBase();
    showAuthSession(auth.loadSession());
    authSend.addEventListener('click', async () => {
      setAuthMessage(''); setAuthBusy(true);
      try {
        const base = auth.normalizeBase(authBase.value), mobile = auth.phone(authPhone.value);
        diagnostic('auth.sms',{});let validation = String(authCaptcha.value || '').trim();
        const stale = !captchaValidatedAt || Date.now() - captchaValidatedAt > 150000;
        if (!validation || stale) {diagnostic('auth.captcha',{});validation = await openCaptcha();diagnostic('auth.verified',{});}
        await auth.sendCode(base, mobile, validation);diagnostic('auth.sent',{});
        auth.storeBase(base); authChallenge = 'mg'; authCode.value = '';
        setAuthMessage('验证码已请求发送，请查收短信。', 'success');
        countdown(60);
      } catch (error) { diagnostic('auth.sms.failed',{reason:error.message});setAuthMessage(error.message || '发送失败', 'error'); }
      finally { setAuthBusy(false); if (authChallenge) { authCode.disabled = false; authVerify.disabled = false; } }
    });
    authForm.addEventListener('submit', async event => {
      event.preventDefault(); refreshEpoch++;lastManualAt=0;setRefreshProgress(''); setAuthMessage(''); setAuthBusy(true);
      try {
        const base = auth.normalizeBase(authBase.value), mobile = auth.phone(authPhone.value);
        diagnostic('auth.start',{});const result = await auth.verify(base, mobile, authCode.value);
        const session = {
          subject: String(result.subject || maskedPhone(mobile)).slice(0, 100),
          token: result.token,
          accountToken: result.accountToken || result.token,
          vehicleToken: result.vehicleToken || null,
          vehicleTokenSource: result.vehicleTokenSource || null,
          transport: 'mpDirect',
          cars: result.cars ? result.cars.length : 0,
          vin: result.cars && result.cars[0] ? (result.cars[0].vin || result.cars[0].VIN || result.cars[0].vehicleVin || '') : '',
          expiresAt: Date.now() + 86400 * 1000
        };
        auth.storeBase(base); auth.storeSession(session); authChallenge = null; showAuthSession(session);
        diagnostic('auth.ok',{});const first = result.cars && result.cars[0] ? result.cars[0] : null;
        liveVin = first ? (first.vin || first.VIN || first.vehicleVin || '') : '';
        setAuthMessage(result.cars && result.cars.length ? `登录成功，读到 ${result.cars.length} 台车。` : '登录成功。', 'success');
        if (liveVin) { await refreshLive(true); startLivePolling(60); }
        if (typeof renderAc === 'function') { renderAc(); renderQuick(); }
        if (!liveVin) diagnostic('auth.missing',{});if (!liveVin) setAuthMessage('账号已登录，但未获取车辆 VIN，请导出日志中心。', 'error');
      } catch (error) { diagnostic('auth.failed',{reason:error.message});setAuthMessage(error.message || '验证失败', 'error'); }
      finally { setAuthBusy(false); }
    });
    $('auth-signout').addEventListener('click', () => {
      refreshEpoch++;lastManualAt=0;setRefreshProgress('');clearInterval(liveTimer); positionInfo = {state:'unread',point:null}; liveVin = ''; liveVehicle = null; selectVehicle(); renderQuick(); renderAc(); renderLocation();
      diagnostic('auth.signout',{});window.dispatchEvent(new Event('chejing-signout')); auth.clearSession(); authChallenge = null; authCode.value = ''; clearInterval(resendTimer);
      authSend.textContent = '发送验证码'; showAuthSession(null); setAuthMessage('已退出登录。'); setAuthBusy(false);
    });
  } else {
    authSend.disabled = authVerify.disabled = true;
    setAuthMessage('认证适配器未能载入。', 'error');
  }
  // ---------- 车控：空调 ----------
  const acPower = $('ac-power'), acCool = $('ac-cool'), acHeat = $('ac-heat');
  const acTemp = $('ac-temp'), acMinus = $('ac-minus'), acPlus = $('ac-plus');
  const acState = $('ac-state'), acNote = $('ac-note'), opLog = $('op-log');
  const AC_TEMP_KEY = 'mg-fusion.ac.temp';
  let acTempValue = 22, acBusy = false;

  try {
    const savedTemp = Number(localStorage.getItem(AC_TEMP_KEY));
    if (Number.isFinite(savedTemp) && savedTemp >= 16 && savedTemp <= 30) acTempValue = savedTemp;
  } catch (_) {}

  function pushOp(label, ok) {
    if (!opLog) return;
    const time = new Date().toTimeString().slice(0, 5);
    const row = el('div', 'row');
    row.append(el('span', '', `${ok ? '✓' : '✕'} ${label}`), el('span', '', time));
    if (opLog.querySelector('.empty')) opLog.textContent = '';
    opLog.prepend(row);
    while (opLog.children.length > 6) opLog.lastElementChild.remove();
  }

  function renderAc() {
    if (acTemp) acTemp.textContent = `${acTempValue}°`;
    const ready = Boolean(liveVin) && Boolean(auth && auth.loadSession() && auth.loadSession().token);
    [acPower, acCool, acHeat, acMinus, acPlus].forEach(node => { if (node) node.disabled = !ready || acBusy; });
    if (acNote) acNote.textContent = ready ? '指令经 MG 接口下发，以车辆回执为准。' : '登录并读到车辆 VIN 后可下发空调指令。';
    const reported = liveVehicle && typeof liveVehicle.acOn === 'boolean' ? liveVehicle.acOn : null;
    if (!acBusy && acPower) { acPower.checked = reported === true; acPower.indeterminate = reported === null; }
    if (acState) acState.textContent = !ready ? '未连接车辆' : reported === null ? '等待车辆上报空调状态' : (reported ? '已开启' : '已关闭');
  }

  async function sendAc(action, label, nextChecked) {
    if (!liveVin) { showAuthSession(null); activate(tabs.indexOf($('tab-mine')), true); setAuthMessage('先在「我的」里登录并读到车辆。', 'error'); return; }
    const session = auth && auth.loadSession();
    if (!session || !session.token) { activate(tabs.indexOf($('tab-mine')), true); setAuthMessage('登录状态已失效，请重新登录。', 'error'); return; }
    acBusy = true; renderAc();
    try {
      diagnostic('control.request',{action});await auth.acCommand(auth.loadBase(), session.token, liveVin, action);diagnostic('control.submitted',{action});
      pushOp(label, true);
      setAuthMessage(`${label}已下发。`, 'success');
      if (acState) acState.textContent = '指令已提交 · 等待车辆同步';
      setTimeout(() => refreshLive(true), 1500);
    } catch (error) {
      diagnostic('control.failed',{action,reason:error.message});pushOp(`${label}失败`, false);
      setAuthMessage(`${label}失败：${error.message || '未知错误'}`, 'error');
    } finally { acBusy = false; renderAc(); }
  }

  if (authBase) authBase.addEventListener('change', () => { try { auth.storeBase(authBase.value); } catch (_) {} });

  if (acPower) acPower.addEventListener('change', () => {
    const on = acPower.checked;
    sendAc(on ? 'acOn' : 'acOff', on ? '打开空调' : '关闭空调', on);
  });
  if (acCool) acCool.addEventListener('change', () => { if (acCool.checked) sendAc('acCool', '切换制冷', true); });
  if (acHeat) acHeat.addEventListener('change', () => { if (acHeat.checked) sendAc('acHeat', '切换制热', true); });
  function stepTemp(delta) {
    acTempValue = Math.min(30, Math.max(16, acTempValue + delta));
    try { localStorage.setItem(AC_TEMP_KEY, String(acTempValue)); } catch (_) {}
    renderAc(); pushOp(`温度设为 ${acTempValue}°`, true);
    setAuthMessage(`本机预设 ${acTempValue}°；当前接口尚未确认温度设置支持。`);
  }
  if (acMinus) acMinus.addEventListener('click', () => stepTemp(-1));
  if (acPlus) acPlus.addEventListener('click', () => stepTemp(1));

  // Native Bluetooth owns device state; passive entry stays disabled until authorized.
  renderAc();

  // ---------- 快捷车控 ----------
  const quickState = $('quick-state');
  const quickBtns = [
    ['q-lock', 'lock', '锁车'],
    ['q-unlock', 'unlock', '解锁'],
    ['q-window-open', 'windowOpen', '打开车窗'],
    ['q-window-close', 'windowClose', '关闭车窗'],
    ['q-boot', 'boot', '打开后备箱'],
    ['q-horn', 'horn', '鸣笛寻车']
  ].map(([id, action, label]) => ({ node: $(id), action: action, label: label })).filter(item => item.node);

  const notifyResult = $('notify-result'), notifyAlert = $('notify-alert');
  const noticeList = $('notice-list');
  const NOTIFY_KEY = 'mg-fusion.notify.v1';

  try {
    const saved = JSON.parse(localStorage.getItem(NOTIFY_KEY) || '{}');
    if (notifyResult && saved.result === false) notifyResult.checked = false;
    if (notifyAlert && saved.alert === false) notifyAlert.checked = false;
  } catch (_) {}

  function saveNotify() {
    try {
      localStorage.setItem(NOTIFY_KEY, JSON.stringify({
        result: notifyResult ? notifyResult.checked : true,
        alert: notifyAlert ? notifyAlert.checked : true
      }));
    } catch (_) {}
  }
  [notifyResult, notifyAlert].forEach(node => {
    if (node) node.addEventListener('change', () => { saveNotify(); pushOp('通知设置已保存', true); });
  });

  function notify(kind, text, ok) {
    if (kind === 'alert' && notifyAlert && !notifyAlert.checked) return;
    if (kind === 'result' && notifyResult && !notifyResult.checked) return;
    if (!noticeList) return;
    const row = el('div', 'row');
    row.append(el('span', '', `${ok ? '●' : '▲'} ${text}`), el('span', '', new Date().toTimeString().slice(0, 5)));
    if (noticeList.querySelector('.empty')) noticeList.textContent = '';
    noticeList.prepend(row);
    while (noticeList.children.length > 5) noticeList.lastElementChild.remove();
  }

  function renderQuick() {
    const ready = Boolean(liveVin) && Boolean(auth && auth.loadSession() && auth.loadSession().token);
    quickBtns.forEach(item => { item.node.disabled = !ready; });
    if (quickState) quickState.textContent = ready ? '可下发指令' : '登录后可下发';
  }

  async function runCommand(action, label) {
    const session = auth && auth.loadSession();
    if (!liveVin || !session || !session.token) {
      activate(tabs.indexOf($('tab-mine')), true);
      setAuthMessage('先在「我的」里登录并读到车辆。', 'error');
      return;
    }
    if (['unlock', 'windowOpen', 'boot'].includes(action) && !window.confirm(`确认${label}？`)) return;
    const btn = quickBtns.find(item => item.action === action);
    if (btn && btn.node.classList.contains('is-busy')) return;
    if (btn) btn.node.classList.add('is-busy');
    try {
      diagnostic('control.request',{action});await auth.acCommand(auth.loadBase(), session.token, liveVin, action);diagnostic('control.submitted',{action});
      pushOp(label, true);
      notify('result', `${label}已下发`, true);
      setAuthMessage(`${label}已下发，等待车辆回执。`, 'success');
      setTimeout(() => refreshLive(true), 1500);
    } catch (error) {
      diagnostic('control.failed',{action,reason:error.message});pushOp(`${label}失败`, false);
      notify('alert', `${label}失败：${error.message || '未知错误'}`, false);
      setAuthMessage(`${label}失败：${error.message || '未知错误'}`, 'error');
    } finally {
      if (btn) btn.node.classList.remove('is-busy');
    }
  }
  quickBtns.forEach(item => {
    item.node.addEventListener('click', () => runCommand(item.action, item.label));
  });

  // ---------- 车辆位置 ----------
  const locState = $('loc-state'), locAddress = $('loc-address'), locCoord = $('loc-coord'), locRefresh = $('loc-refresh');

  function renderLocation() {
    const info = positionInfo || {state:'unread',point:null};
    const labels={unread:'尚未读取',unauthorized:'服务端未返回有效定位授权',missingPosition:'车辆尚未上报位置',invalidCoordinates:'车辆坐标格式异常',invalidTimestamp:'位置上报时间异常',ready:'已读取车辆上报位置'};
    const point=info.point;
    if (locAddress) locAddress.textContent = point ? '已获取位置，可在地图中查看' : (labels[info.state] || '位置暂不可用');
    if (locCoord) {
      locCoord.textContent = point ? `${point.longitude.toFixed(5)}, ${point.latitude.toFixed(5)}` : '—';
      if(point){
        const map=window.MGFusionTelemetry.gcjToWgs(point.latitude,point.longitude);
        locCoord.dataset.mapLat=String(map.latitude);locCoord.dataset.mapLon=String(map.longitude);
      }else{delete locCoord.dataset.mapLat;delete locCoord.dataset.mapLon;}
    }
    if (locState) locState.textContent = point ? `车辆上报 ${new Date(point.reportedAt).toLocaleString('zh-CN',{hour12:false})}` : (labels[info.state] || '尚未获取');
    const caption=document.querySelector('.map-placeholder span');
    if(caption)caption.textContent=point?'车辆最近上报位置':(labels[info.state] || '等待车辆位置');
  }
  if (locRefresh) {
    locRefresh.addEventListener('click', async () => {
      locRefresh.disabled=true;
      try{
        const ok=await refreshLive(false);
        renderLocation();
        if(ok&&positionInfo.state==='ready')pushOp('已读取车辆上报位置',true);
        else if(positionInfo.state!=='ready')pushOp('车辆位置暂不可用',false);
      }finally{locRefresh.disabled=false;}
    });
  }

  renderQuick(); renderLocation();

  const storedSession = auth && auth.loadSession();
  if (storedSession && storedSession.expiresAt > Date.now() && storedSession.vin) {
    liveVin = storedSession.vin;
    renderQuick(); renderAc();
    refreshLive(true); startLivePolling(60);
  }
  $('demo-chip').addEventListener('click', () => manualRefresh());
  document.addEventListener('visibilitychange', () => { if(document.hidden){refreshEpoch++;} else if(liveVin)refreshLive(true); });
  selectVehicle();
})();
