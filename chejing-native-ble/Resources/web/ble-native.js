/* Native BLE discovery/transport UI. No key import or vehicle command interfaces. */
(() => {
 'use strict';
 const $=id=>document.getElementById(id),native=window.ChejingNative;
 const state=$('ble-state'),note=$('ble-note'),scan=$('ble-connect'),stop=$('ble-stop'),disconnect=$('ble-disconnect'),prepare=$('ble-prepare'),list=$('ble-devices');
 let snapshot={state:'idle',devices:[],authenticated:false,digitalKeyReady:false},busy=false,lastState='';
 const labels={idle:'未连接',waitingForBluetooth:'等待系统授权',scanning:'扫描中',connecting:'连接中',discovering:'检测车辆服务',linked:'蓝牙已连接 · 钥匙未认证',pairing:'建立协议传输',transportReady:'传输就绪 · 钥匙未认证',failed:'连接失败',connectionTimeout:'连接超时',unavailable:'蓝牙不可用',unauthorized:'未授予蓝牙权限'};
 function writeMessage(text){if($('auth-message')){$('auth-message').textContent=text;$('auth-message').dataset.tone='error';}}
 function log(event,detail){window.MGFusionDiagnostics?.add(event,detail);}
 function render(value){
  if(value&&typeof value==='object')snapshot=value;
  state.textContent=native?(labels[snapshot.state]||'读取蓝牙状态'):'请在原生蓝牙测试版内使用';
  note.textContent=native?(snapshot.message||'点击扫描附近设备'):'此网页预览没有 CoreBluetooth 接口，不会模拟扫描或钥匙认证。';
  scan.disabled=!native||busy||snapshot.scanning===true||snapshot.linkConnected===true||['connecting','discovering','pairing'].includes(snapshot.state);
  scan.textContent=snapshot.scanning?'扫描中（最多12秒）':'扫描附近设备';
  stop.disabled=!native||busy||!snapshot.scanning;
  disconnect.disabled=!native||busy||!snapshot.linkConnected&&!['connecting','discovering','pairing','transportReady'].includes(snapshot.state);
  prepare.disabled=!native||busy||!snapshot.linkConnected||!snapshot.compatibleGATT||snapshot.protocolReady||snapshot.state==='pairing';
  for(const id of ['ble-passive','ble-leave'])if($(id)){$(id).checked=false;$(id).disabled=true;}
  if($('ble-auth-status'))$('ble-auth-status').textContent='未认证：钥匙授权与认证链尚未接通';
  list.replaceChildren();
  const devices=Array.isArray(snapshot.devices)?snapshot.devices:[];
  if(!devices.length){const p=document.createElement('p');p.className='explain';p.textContent=snapshot.scanning?'正在接收附近蓝牙广播…':'扫描结果将在这里显示';list.append(p);}
  for(const device of devices.slice(0,80)){
   const row=document.createElement('div');row.className='native-device';
   const info=document.createElement('div'),name=document.createElement('strong'),sub=document.createElement('small');
   name.textContent=device.name||'未命名蓝牙设备';
   sub.textContent=`${Number.isFinite(device.rssi)&&device.rssi!==127?device.rssi+' dBm':'信号未知'} · ${String(device.id||'').slice(-8)}`;
   info.append(name,sub);const button=document.createElement('button');button.className='jump';button.type='button';
   button.textContent=device.connected?'已连接':'连接';
   button.disabled=!native||busy||device.connected||snapshot.linkConnected||['connecting','discovering','pairing'].includes(snapshot.state);
   button.addEventListener('click',()=>command('connect',{device:device.id}));row.append(info,button);list.append(row);
  }
  if(native&&snapshot.state!==lastState){lastState=snapshot.state;log('bluetooth.state',{state:snapshot.state,radio:snapshot.radio,permission:snapshot.permission,found:devices.length,compatibleGATT:snapshot.compatibleGATT===true,protocolReady:snapshot.protocolReady===true,authenticated:false});}
 }
 async function command(action,extra={}){
  if(!native||busy)return;
  if(action==='connect'&&!window.confirm('确认连接你选中的蓝牙设备？连接不代表车辆身份或钥匙认证。'))return;
  if(action==='prepare'&&!window.confirm('准备读取配对特征并订阅通知；如系统弹出配对窗口，请核对车辆后确认。此操作不会发送开锁指令。'))return;
  busy=true;render();
  try{render(await native.request('ble',{action,...extra}));}
  catch(error){writeMessage(error.message||'原生蓝牙操作失败');log('bluetooth.error',{action,reason:error.message||'未知错误'});}
  finally{busy=false;render();}
 }
 scan.addEventListener('click',()=>command('scan'));stop.addEventListener('click',()=>command('stop'));disconnect.addEventListener('click',()=>command('disconnect'));prepare.addEventListener('click',()=>command('prepare'));
 $('ble-settings').addEventListener('click',()=>native?.request('app',{route:'app-settings:'}).catch(e=>writeMessage(e.message)));
 $('ble-open-mgcontrol').addEventListener('click',()=>{if(native)native.request('app',{route:'mgcontrol://bluetooth'}).catch(e=>writeMessage(e.message));else writeMessage('请在安装后的车境中打开 MGControl');});
 window.addEventListener('chejing-bluetooth',event=>render(event.detail));
 window.addEventListener('chejing-signout',()=>command('disconnect'));
 document.addEventListener('visibilitychange',()=>{if(!document.hidden&&native)native.request('ble',{action:'state'}).then(render).catch(()=>{});});
 render();if(native)native.request('ble',{action:'state'}).then(render).catch(e=>writeMessage(e.message));
})();
