(function(root){
'use strict';
const key='mg-fusion.diagnostics.v1', pref='chejing.log.mode',limit=2000;
const labels={
 'auth.start':'开始登录','auth.ok':'登录成功','auth.failed':'登录失败','auth.signout':'退出登录','auth.sms':'请求短信验证码','auth.sent':'短信请求已提交','auth.sms.failed':'验证码请求失败','auth.captcha':'开始人机验证','auth.verified':'人机验证通过','auth.missing':'未获取到车辆',
 'status.start':'开始读取车况','status.parsed':'车况解析完成','status.empty':'未读到有效车况','status.failed':'车况读取失败','status.discarded':'账号或车辆已变更，忽略本次响应','status.update.submitted':'更新请求已提交',
 'fuel.compatibility':'补充读取燃油数据','fuel.compatibility.failed':'补充读取燃油数据失败',
 'refresh.requesting':'请求车辆更新','refresh.waiting':'等待车辆上报','refresh.fresh':'车况已更新','refresh.unchanged':'等待结束，车况未更新','refresh.failed':'车辆更新失败',
 'vehicle.request':'发送读取请求','vehicle.response':'收到接口响应','vehicle.failed':'车辆接口失败','vehicle.authorized':'车辆授权完成','api.response':'收到接口响应','api.failed':'接口请求失败',
 'control.request':'提交车控请求','control.submitted':'请求已返回，未确认车辆执行','control.failed':'车控请求失败',
 'bluetooth.state':'蓝牙状态变化','bluetooth.request':'发起蓝牙操作','bluetooth.reply':'收到蓝牙操作响应','bluetooth.error':'蓝牙操作失败'};
const group={auth:'登录',status:'车况',fuel:'车况',refresh:'车况',vehicle:'接口',api:'接口',control:'车控',bluetooth:'蓝牙'};
const ops={lock:'锁车',unlock:'解锁',boot:'后备箱',horn:'寻车',acOn:'开启空调',acOff:'关闭空调',acHeat:'制热',acCool:'制冷',windowOpen:'打开车窗',windowClose:'关闭车窗',connect:'连接',disconnect:'断开',scan:'扫描',stop:'停止扫描',prepare:'准备传输',status:'车况查询',send:'短信',login:'登录',exchange:'授权',vehicles:'车辆列表',fuelStatus:'燃油',refresh:'更新'};
const statuses='idle scanning connecting connected disconnecting pairing transportReady failed denied unauthorized unsupported off on unknown poweredOff poweredOn connectionFailed connectionTimeout bluetoothWaitTimeout serviceTimeout transportFailed peerDisconnected accountExpired sessionExpired backgroundConnected disconnected ready unavailable authorized allowedAlways restricted resetting notDetermined'.split(' ');
const fields='rangeKm fuelPct locked doorsClosed windowsClosed cabin acOn tirePressureBar odometerKm openings'.split(' ');
const flags=['超时','网络异常','授权或会话异常','数据格式异常','请求被拒绝','未完成','读取异常'];
function reason(s){if(flags.includes(s))return s;return /超时|Timeout|Abort/i.test(s)?flags[0]:/网络|连接服务|fetch|network/i.test(s)?flags[1]:/登录|授权|会话|过期|权限/i.test(s)?flags[2]:/格式|解析|JSON/i.test(s)?flags[3]:/拒绝|拒收/.test(s)?flags[4]:/取消|未完成/.test(s)?flags[5]:flags[6];}
const own=(o,k)=>typeof k==='string'&&Object.prototype.hasOwnProperty.call(o,k);
function clean(d){
 const a={};if(!d||typeof d!=='object')return a;
 for(const k of ['action','endpoint'])if(own(ops,d[k]))a[k]=d[k];
 for(const k of ['state','radio','permission','failureCode'])if(statuses.includes(d[k]))a[k]=d[k];
 for(const k of ['ms','http','found','attempt','fieldCount'])if(Number.isInteger(d[k])&&d[k]>=0&&d[k]<=(k==='http'?599:600000))a[k]=d[k];
 for(const k of ['available','advanced','changed'])if(typeof d[k]==='boolean')a[k]=d[k];
 if(typeof d.reason==='string')a.reason=reason(d.reason);
 if(Array.isArray(d.fields))a.fields=fields.filter(x=>d.fields.includes(x));
 return a;
}
function describe(obj){return {fieldCount:obj&&typeof obj==='object'?Object.keys(obj).length:0};}
function level(e,d){
 if(/\.(failed|error|missing|empty)$/.test(e)||d.http>=400||e==='bluetooth.state'&&(/fail|timeout|denied|unauthor|unsupported|expired/i.test([d.state,d.failureCode,d.permission].join(' '))))return 'error';
 return ['auth.start','auth.sms','auth.captcha','auth.verified','status.start','status.discarded','vehicle.request','vehicle.response','api.response','refresh.waiting','bluetooth.request','bluetooth.reply','control.request'].includes(e)?'detail':'normal';
}
const modes=['error','standard','detail'];let mode='standard',items=[],storageOK=true;
function entry(e,d,time){const detail=clean(d);return {time,event:e,category:group[e.split('.')[0]],level:level(e,detail),detail};}
try{
 const value=localStorage.getItem(pref);if(modes.includes(value))mode=value;
 const saved=JSON.parse(localStorage.getItem(key)||'[]');
 if(Array.isArray(saved))for(const x of saved.slice(-limit))if(x&&own(labels,x.event)&&Number.isFinite(Date.parse(x.time)))items.push(entry(x.event,x.detail,new Date(x.time).toISOString()));
}catch(_){storageOK=false;}
function update(){root.dispatchEvent(new Event('mg-diagnostics'));}
function save(){try{localStorage.setItem(pref,mode);if(items.length)localStorage.setItem(key,JSON.stringify(items));else localStorage.removeItem(key);storageOK=true;}catch(_){storageOK=false;}update();}
function add(e,d={}){
 if(!own(labels,e))return;
 const x=entry(e,d,new Date().toISOString());
 if(mode==='error'&&x.level!=='error'||mode==='standard'&&x.level==='detail')return;
 if(mode!=='detail'&&e==='status.parsed')delete x.detail.fields;
 items.push(x);if(items.length>limit)items.shift();save();
}
const levels={error:'错误',normal:'常规',detail:'详细'};
const names={action:'操作',endpoint:'接口',ms:'耗时',http:'HTTP',reason:'原因',found:'设备数',state:'状态',radio:'蓝牙',permission:'权限',attempt:'重试',fieldCount:'顶层字段数',fields:'已解析',changed:'时间更新',advanced:'上报推进',available:'可用',failureCode:'异常'};
function summary(x){return Object.entries(x.detail).map(([k,v])=>names[k]+'：'+(k==='action'||k==='endpoint'?ops[v]:typeof v==='boolean'?(v?'是':'否'):Array.isArray(v)?v.join(', '):v)+(k==='ms'?' ms':'')).join(' · ');}
function query({category='',level='',q='',since=0}={}){
 const word=q.trim().toLowerCase();return items.filter(x=>(!category||x.category===category)&&(!level||level===x.level)&&(!since||Date.parse(x.time)>=since)&&(!word||[x.event,labels[x.event],x.category,levels[x.level],summary(x)].join(' ').toLowerCase().includes(word))).reverse();
}
function exportText(rows=query()){return `# 车镜 0.6.2 · 脱敏日志 · ${rows.length} 条 · UTC\n`+rows.map(x=>`${x.time} ${x.category} ${levels[x.level]} ${x.event} ${labels[x.event]} ${JSON.stringify(x.detail)}`).join('\n');}
root.MGFusionDiagnostics=Object.freeze({add,describe,query,summary,title:x=>labels[x.event],levels,exportText,count:()=>items.length,mode:()=>mode,stored:()=>storageOK,setMode(v){if(modes.includes(v)){mode=v;save();}},clear(){items=[];save();}});
if(storageOK&&items.length)save();
})(globalThis);
