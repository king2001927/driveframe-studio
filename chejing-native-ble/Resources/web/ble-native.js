/* BLE discovery/transport only. No key, automatic connection or GATT write API. */
(() => {
 'use strict';
 const $=id=>document.getElementById(id),native=typeof window.ChejingNative?.request==='function'?window.ChejingNative:null;
 const state=$('ble-state'),note=$('ble-note'),scan=$('ble-connect'),stop=$('ble-stop'),disconnect=$('ble-disconnect'),prepare=$('ble-prepare'),list=$('ble-devices');
 if(!list||!state||!note)return;
 const text=(node,value)=>{if(node&&node.textContent!==value)node.textContent=value;};
 function node(tag,id,cls){const el=document.createElement(tag);if(id)el.id=id;if(cls)el.className=cls;return el;}
 const status=node('p','ble-readiness','ble-readiness'),errorBox=node('p','ble-error','ble-error'),retry=node('button','ble-context-retry','jump');
 status.setAttribute('role','status');errorBox.setAttribute('role','alert');errorBox.hidden=true;retry.type='button';retry.hidden=true;text(retry,'重试同步登录状态');
 note.parentNode.insertBefore(status,note);note.parentNode.insertBefore(errorBox,note.nextSibling);note.parentNode.insertBefore(retry,errorBox.nextSibling);
 const filters=node('div','ble-filters','ble-filters'),searchLabel=node('label'),search=node('input','ble-search'),namedLabel=node('label','', 'ble-named-filter'),named=node('input','ble-named-only'),count=node('p','ble-count','explain');
 text(searchLabel,'搜索设备');search.type='search';search.placeholder='名称、UUID 或广播服务';search.setAttribute('aria-label','搜索名称、UUID 或广播服务');searchLabel.append(search);
 named.type='checkbox';namedLabel.append(named,document.createTextNode('只看有名称设备'));filters.append(searchLabel,namedLabel,count);list.parentNode.insertBefore(filters,list);
 list.setAttribute('aria-live','off');const empty=node('p','ble-empty','explain');list.append(empty);
 const stageBox=$('ble-auth-stages'),stageRows=[];
 if(stageBox){while(stageBox.firstChild)stageBox.removeChild(stageBox.firstChild);const ol=node('ol');for(let i=0;i<5;i++){const li=node('li');stageRows.push(li);ol.append(li);}stageBox.append(ol);}
 const labels={backgroundConnected:'锁屏后台保留连接',idle:'未连接',waitingForBluetooth:'等待系统授权',scanning:'扫描中',connecting:'连接中',discovering:'检测车辆服务',linked:'蓝牙已连接 · 钥匙未认证',pairing:'建立协议传输 · 钥匙未认证',transportReady:'传输就绪 · 钥匙未认证',disconnecting:'断开中',failed:'连接失败',connectionTimeout:'连接超时',unavailable:'蓝牙不可用',unauthorized:'未授予蓝牙权限',permissionDenied:'未授予蓝牙权限',accountExpired:'账号会话已过期',suspended:'蓝牙操作已暂停',transportFailed:'协议传输失败 · 钥匙未认证'};
 const rows=new Map(),seen=new Map();let order=0,snapshot={state:'idle',devices:[]},scope=null,contextSequence=0,contextPromise=Promise.resolve(),contextPending=false,bound=false,nativeGeneration=null,revision=0,nativeRevision=-1,busy=null,operation=0,expiryTimer,tickTimer,lastState='',failureAction='',contextError=false;
 const log=(event,detail)=>window.MGFusionDiagnostics?.add(event,detail);
 function message(value){text(errorBox,String(value||'原生蓝牙操作失败'));errorBox.hidden=false;}
 function clearMessage(){text(errorBox,'');errorBox.hidden=true;}
 function request(channel,payload){return new Promise((resolve,reject)=>{let done=false;const timer=setTimeout(()=>finish(new Error('原生响应超时，请重试')),10000);function finish(error,value){if(done)return;done=true;clearTimeout(timer);error?reject(error):resolve(value);}try{Promise.resolve(native.request(channel,payload)).then(v=>finish(null,v),e=>finish(e));}catch(e){finish(e);}});}
 function validScope(){return !!scope&&scope.expiresAt>Date.now();}
 const linked=()=>snapshot.linkConnected===true;
 const disconnectingIDs=()=>Array.isArray(snapshot.disconnectingIDs)?snapshot.disconnectingIDs.map(id=>String(id).toLowerCase()):[];
 const dropping=()=>snapshot.disconnecting===true||snapshot.state==='disconnecting'||disconnectingIDs().length>0;
 const working=()=>['connecting','discovering','pairing'].includes(snapshot.state);
 function signal(device){return typeof device.rssi==='number'&&Number.isFinite(device.rssi)&&device.rssi>=-127&&device.rssi<=20?device.rssi:null;}
 function services(device){return (Array.isArray(device.services)?device.services:Array.isArray(device.serviceUUIDs)?device.serviceUUIDs:[]).filter(x=>typeof x==='string').join(', ');}
 function timestamp(device){const raw=device.lastSeen??device.lastSeenAt;if(typeof raw==='number'&&Number.isFinite(raw)&&raw>0)return raw<1e11?raw*1000:raw;if(typeof raw==='string'){const value=Date.parse(raw);if(Number.isFinite(value))return value;}return null;}
 function deviceList(){const unique=new Map();for(const device of Array.isArray(snapshot.devices)?snapshot.devices:[]){if(!device||typeof device.id!=='string'||!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(device.id))continue;const id=device.id.toLowerCase();unique.set(id,{...device,id});}
  return [...unique.values()].sort((a,b)=>{const sa=signal(a),sb=signal(b);if((sa===null)!==(sb===null))return sa===null?1:-1;const ra=rows.get(a.id),rb=rows.get(b.id);if(ra&&rb)return ra.order-rb.order;if(ra||rb)return ra?-1:1;return (sb??-999)-(sa??-999)||a.id.localeCompare(b.id);}).slice(0,80);
 }
 function updateRows(){
  const devices=deviceList(),ids=new Set(devices.map(d=>d.id)),query=search.value.trim().toLowerCase();let visible=0;
  for(const [id,item] of rows)if(!ids.has(id)){item.row.remove();rows.delete(id);seen.delete(id);}
  let cursor=list.firstChild;
  for(const device of devices){let item=rows.get(device.id);if(!item){const row=node('div','', 'native-device'),info=node('div'),name=node('strong'),identity=node('small'),rssi=node('small'),age=node('small'),advert=node('small'),button=node('button','', 'jump');row.dataset.deviceId=device.id;button.type='button';info.append(name,identity,rssi,age,advert);row.append(info,button);item={row,name,identity,rssi,age,advert,button,order:++order};rows.set(device.id,item);button.addEventListener('click',()=>command('connect',{device:device.id}));}
   // insertBefore is used only for membership/order changes; RSSI broadcasts keep nodes.
   if(item.row!==cursor){const focused=document.activeElement;list.insertBefore(item.row,cursor);if(focused&&item.row.contains(focused)&&document.activeElement!==focused)focused.focus({preventScroll:true});}cursor=item.row.nextSibling;
   const name=typeof device.name==='string'?device.name.trim():'',svc=services(device),stamp=timestamp(device),fingerprint=[name,signal(device),svc].join('|'),previous=seen.get(device.id);
   const nativeAge=typeof device.ageSeconds==='number'&&Number.isFinite(device.ageSeconds)&&device.ageSeconds>=0?device.ageSeconds:null;
   const last=stamp??(nativeAge!==null?(!previous||previous.revision!==revision?Date.now()-nativeAge*1000:previous.last):(!previous||previous.fingerprint!==fingerprint?Date.now():previous.last));seen.set(device.id,{last,fingerprint,revision});
   const selected=String(snapshot.selectedDeviceID||'').toLowerCase()===device.id,isConnected=device.connected===true||(selected&&linked()),isDropping=disconnectingIDs().includes(device.id)||((selected||isConnected)&&(snapshot.disconnecting===true||snapshot.state==='disconnecting'||device.disconnecting===true)),isConnecting=selected&&['connecting','discovering','pairing'].includes(snapshot.state);
   text(item.name,name||'未命名蓝牙设备');text(item.identity,'UUID · '+device.id);text(item.rssi,signal(device)===null?'信号未知':signal(device)+' dBm');text(item.age,'最近出现 '+Math.max(0,Math.floor((Date.now()-last)/1000))+' 秒前');text(item.advert,svc?'广播服务 · '+svc:'未广播服务 UUID');
   text(item.button,isDropping?'断开中…':isConnecting?'连接中…':isConnected?'已连接':selected?'已选中':'连接');item.row.dataset.selected=selected?'true':'false';item.row.dataset.connected=isConnected?'true':'false';item.button.setAttribute('aria-label',(isConnected?'已连接 ':'连接 ')+(name||device.id));
   item.button.disabled=!native||!!busy||contextPending||!bound||!validScope()||isConnected||linked()||working()||dropping();
   item.row.hidden=(named.checked&&!name)||!!(query&&!([name,device.id,svc].join(' ').toLowerCase().includes(query)));if(!item.row.hidden)visible++;
  }
  empty.hidden=visible>0;text(empty,devices.length?'没有符合筛选的设备':snapshot.scanning?'正在接收附近蓝牙广播…':'尚无设备，请点击扫描');text(count,`显示 ${visible} / ${devices.length} 台 · 最多 80 台`);
 }
 function render(){
  text(state,native?(labels[snapshot.state]||'读取蓝牙状态'):'网页预览 · 无原生蓝牙');
  text(note,native?(snapshot.message||'点击扫描附近设备；普通连接不等于钥匙认证。'):'此网页预览没有 CoreBluetooth 接口，不会模拟扫描、设备或钥匙认证。');
  const radio={on:'已开启',poweredOn:'已开启',off:'已关闭',poweredOff:'已关闭',notInitialized:'尚未初始化',unsupported:'不支持',resetting:'重置中',unauthorized:'权限受限'}[snapshot.radio]||'待系统报告';
  const denied=snapshot.permissionDenied===true||['denied','restricted','permissionDenied'].includes(snapshot.permission)||['unauthorized','permissionDenied'].includes(snapshot.state);
  const permission=denied?'未授权':snapshot.permission==='allowed'?'已授权':snapshot.permission==='notDetermined'?'待系统询问':'待系统报告';
  text(status,`${validScope()?(contextPending?'登录：同步中':bound?'登录：已登录，车辆上下文已隔离':'登录：等待同步'):'登录：未登录或会话已过期'} · 蓝牙电源：${native?radio:'不可用'} · 权限：${native?permission:'网页无权限接口'} · 钥匙：未认证`);
  text($('ble-background-status'),native?(snapshot.appActive===false&&snapshot.backgroundConnected?'锁屏后台：iOS 已保留手动连接并等待系统蓝牙事件；不保证持续测距':'锁屏后台：等待原生连接状态；用户强退后不会自动重启'):'锁屏后台：仅原生 App 可用');
  scan.disabled=!native||!!busy||contextPending||snapshot.scanning===true||snapshot.scanRequested===true||linked()||working()||dropping();
  const remaining=typeof snapshot.scanRemaining==='number'&&Number.isFinite(snapshot.scanRemaining)?`（剩余 ${Math.max(0,Math.ceil(snapshot.scanRemaining))} 秒）`:'';
  text(scan,busy?.action==='scan'?'请求扫描中…':snapshot.scanning?'扫描中'+remaining:snapshot.scanRequested?'等待蓝牙授权或电源':'扫描附近设备');stop.disabled=!native||!!busy||!(snapshot.scanning||snapshot.scanRequested||snapshot.state==='waitingForBluetooth');
  disconnect.disabled=!native||!!busy||dropping()||(!linked()&&!working()&&snapshot.state!=='transportReady');text(disconnect,dropping()||busy?.action==='disconnect'?'断开中…':'断开');
  prepare.disabled=!native||!!busy||contextPending||!bound||!validScope()||!linked()||dropping()||!snapshot.compatibleGATT||snapshot.protocolReady===true||(snapshot.state==='pairing'&&failureAction!=='prepare');text(prepare,busy?.action==='prepare'?'准备传输中…':failureAction==='prepare'?'重试准备传输':'准备协议传输');
  for(const id of ['ble-passive','ble-leave'])if($(id)){$(id).checked=false;$(id).disabled=true;}
  text($('ble-auth-status'),'合法钥匙授权 provider 未接入 · 钥匙未认证；普通连接和传输就绪均不代表认证成功。');
  const phase={awaitingVersion:'等待版本消息',awaitingReader:'等待车辆随机数',awaitingPeerProof:'等待对端证明',awaitingPeerAcceptance:'等待车辆接受',signedTimeRequired:'等待服务端校时',invalidated:'本次握手已失效'}[snapshot.handshakePhase]||'未开始';
  ['账号车辆上下文：'+(bound&&validScope()?'已隔离（非所有权认证）':'等待登录及同步'),'本机合法钥匙：未配置，授权 provider 未接入','双向握手：'+phase+'；钥匙未认证','服务端校时及初始化：尚未接通','蓝牙开锁：不可用'].forEach((value,i)=>text(stageRows[i],value));
  retry.hidden=!native||contextPending||(!contextError&&(!validScope()||bound));retry.disabled=!!busy;
  updateRows();if(native&&snapshot.state!==lastState){lastState=snapshot.state;log('bluetooth.state',{state:snapshot.state,failureCode:snapshot.failureCode,radio:snapshot.radio,permission:snapshot.permission,found:rows.size,authenticated:false});}
 }
 function accept(value){if(!value||typeof value!=='object')return false;const incoming=typeof value.revision==='number'&&Number.isFinite(value.revision)?value.revision:null;if(incoming!==null&&incoming<nativeRevision)return false;if(incoming!==null)nativeRevision=incoming;if(value.contextBound===false)bound=false;snapshot={...value,contextBound:bound&&validScope(),authenticated:false,digitalKeyReady:false};revision++;if(['failed','connectionTimeout','unavailable','unauthorized','permissionDenied','accountExpired','suspended','transportFailed'].includes(snapshot.state)||snapshot.permissionDenied===true||snapshot.failureCode)message(snapshot.message||'蓝牙不可用，请检查电源与权限');else if(typeof snapshot.error==='string'&&snapshot.error)message(snapshot.error);render();return true;}
 function sameGeneration(value){return nativeGeneration===null||value?.contextGeneration===undefined||value.contextGeneration===nativeGeneration;}
 function clearLocal(){snapshot={state:'idle',devices:[],contextBound:false};bound=false;nativeGeneration=null;busy=null;failureAction='';revision++;clearMessage();for(const item of rows.values())item.row.remove();rows.clear();seen.clear();}
 function readScope(forceEmpty){if(forceEmpty)return null;const session=window.MGFusionAuth?.loadSession(),token=session&&(session.accountToken||session.token);if(!token||!session.vin||!Number.isFinite(session.expiresAt)||session.expiresAt<=Date.now())return null;
  const sign=window.MGFusionSign;if(!sign)throw new Error('会话隔离模块未加载，请重试');const digest=value=>sign.hex(sign.sha256(sign.utf8Bytes(String(value))));return {account:digest(token),vehicle:digest(session.vin),expiresAt:session.expiresAt};
 }
 function armExpiry(){clearTimeout(expiryTimer);if(scope)expiryTimer=setTimeout(()=>{if(!validScope())syncContext(true,true);else armExpiry();},Math.min(2147483647,Math.max(1,scope.expiresAt-Date.now())));}
 function syncContext(force=false,forceEmpty=false){
  if(!native)return Promise.resolve();let next,readError;try{next=readScope(forceEmpty);}catch(error){next=null;readError=error;}
  const changed=JSON.stringify(scope)!==JSON.stringify(next);if(!force&&!changed&&!contextError)return contextPromise;
  const generation=++contextSequence;scope=next;clearLocal();contextPending=true;contextError=false;armExpiry();render();
  const payload=scope?{action:'context',...scope}:{action:'context'};
  contextPromise=request('ble',payload).then(value=>{if(generation!==contextSequence)return;if(scope&&!validScope()){syncContext(true,true);return;}contextPending=false;nativeGeneration=value?.contextGeneration??null;bound=!!scope&&value?.contextBound===true;accept(value);if(readError){contextError=true;message(readError.message);render();}}).catch(error=>{if(generation!==contextSequence)return;contextPending=false;contextError=true;bound=false;message(error.message||'蓝牙上下文同步失败');render();});
  return contextPromise;
 }
 async function command(action,extra={}){
  if(!native||busy)return;if(scope&&!validScope()){syncContext(true,true);return;}
  if(action==='connect'&&!window.confirm('确认连接你选中的蓝牙设备？普通连接不代表车辆身份或钥匙认证。'))return;
  if(action==='prepare'&&!window.confirm('准备读取配对特征并订阅通知；如系统弹出配对窗口，请核对车辆后确认。此操作不代表钥匙认证，也不会发送开锁指令。'))return;
  const started=Date.now();log('bluetooth.request',{action});const generation=contextSequence,task={id:++operation,action};busy=task;failureAction='';clearMessage();render();
  try{if(['connect','prepare'].includes(action)){await contextPromise;if(generation!==contextSequence)return;if(!bound||!validScope())throw new Error('请先登录并同步车辆上下文');}
   if(generation!==contextSequence)return;const version=revision;const value=await request('ble',{action,...extra});log('bluetooth.reply',{action,ms:Date.now()-started});if(generation===contextSequence&&busy===task&&(revision===version||typeof value?.revision==='number')&&sameGeneration(value))accept(value);
  }catch(error){if(generation===contextSequence&&busy===task){failureAction=action;message(error.message||'原生蓝牙操作失败');log('bluetooth.error',{action,reason:'原生蓝牙操作失败'});}}
  finally{if(generation===contextSequence&&busy===task){busy=null;render();}}
 }
 scan.addEventListener('click',()=>command('scan'));stop.addEventListener('click',()=>command('stop'));disconnect.addEventListener('click',()=>command('disconnect'));prepare.addEventListener('click',()=>command('prepare'));retry.addEventListener('click',()=>syncContext(true));
 search.addEventListener('input',()=>updateRows());named.addEventListener('change',()=>updateRows());
 function open(route){if(!native){message('网页预览不支持此入口，请在原生蓝牙测试版内使用');return;}const generation=contextSequence;request('app',{route}).catch(error=>{if(generation===contextSequence)message(error.message);});}
 $('ble-settings')?.addEventListener('click',()=>open('app-settings:'));$('ble-open-mgcontrol')?.addEventListener('click',()=>open('mgcontrol://bluetooth'));
 window.addEventListener('chejing-bluetooth',event=>{if(scope&&!validScope()){syncContext(true,true);return;}if(!contextPending&&!contextError&&sameGeneration(event.detail)){if(event.detail?.state==='accountExpired'){syncContext(true,true);message(event.detail.message||'账号会话已过期，请重新登录');}else accept(event.detail);}});
 window.addEventListener('chejing-session-change',()=>syncContext());window.addEventListener('chejing-signout',()=>syncContext(true,true));
 document.addEventListener('visibilitychange',()=>{if(document.hidden||!native)return;syncContext().then(async()=>{const generation=contextSequence,version=revision;try{const value=await request('ble',{action:'state'});if(generation===contextSequence&&(version===revision||typeof value?.revision==='number')&&sameGeneration(value))accept(value);}catch(error){if(generation===contextSequence)message(error.message);}});});
 function tick(){if(scope&&!validScope())syncContext(true,true);else updateRows();tickTimer=setTimeout(tick,1000);}
 render();if(native)syncContext(true);tickTimer=setTimeout(tick,1000);
})();
