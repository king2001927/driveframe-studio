/* 车境诊断：不记录账号凭据、原始响应值或车辆位置。 */
(function(root){
 'use strict';
 const KEY='mg-fusion.diagnostics.v1', LIMIT=120;
 let entries=[];
 try { const saved=JSON.parse(localStorage.getItem(KEY)||'[]'); if(Array.isArray(saved)) entries=saved.slice(-LIMIT); } catch(_) {}
 const privateKey=/token|ticket|secret|password|cookie|authorization|signature|vcode|smscode|captcha|validate|mobile|phone|vin|deviceid|uuid|latitude|longitude|(^|_)(lat|lon|lng|address|uid|imei)($|_)/i;
 function shape(value,depth,seen){
  if(depth>5)return '[depth-limit]';
  if(value===null)return 'null';
  if(typeof value==='string'){
   const s=value.trim();
   if(s.length<=262144 && /^[\[{]/.test(s))try{return {'[json-string]':shape(JSON.parse(s),depth+1,seen)};}catch(_){}
   return 'string';
  }
  if(typeof value!=='object')return typeof value;
  if(seen.has(value))return '[cycle]';seen.add(value);
  if(Array.isArray(value))return {type:'array',length:value.length,items:value.slice(0,2).map(x=>shape(x,depth+1,seen))};
  const out={};Object.keys(value).slice(0,60).forEach(k=>{out[k]=privateKey.test(k)?'[redacted]':shape(value[k],depth+1,seen);});return out;
 }
 function describe(value){return shape(value,0,new WeakSet());}
 function scrub(value){
  return String(value||'').replace(/Bearer\s+\S+/ig,'Bearer [redacted]').replace(/CN\d+_[^\s"']+/g,'[captcha-redacted]').replace(/\b1[3-9]\d{9}\b/g,'[phone-redacted]').replace(/\b[A-HJ-NPR-Z0-9]{17}\b/g,'[vin-redacted]').slice(0,800);
 }
 function add(event,detail){
  const safe={};Object.entries(detail||{}).slice(0,20).forEach(([k,v])=>{
   if(privateKey.test(k)){safe[k]='[redacted]';return;}
   if(k==='schema'||k==='paths'||k==='fields')safe[k]=v;
   else if(typeof v==='number'||typeof v==='boolean'||v===null)safe[k]=v;
   else if(typeof v==='string')safe[k]=scrub(v);
  });
  entries.push({time:new Date().toISOString(),event:String(event).slice(0,80),detail:safe});entries=entries.slice(-LIMIT);
  try{localStorage.setItem(KEY,JSON.stringify(entries));}catch(_){}
  root.dispatchEvent(new Event('mg-diagnostics'));
 }
 function clear(){entries=[];try{localStorage.removeItem(KEY);}catch(_){}root.dispatchEvent(new Event('mg-diagnostics'));}
 function exportText(){return '# 车境 0.5.0 诊断\n# 生成时间: '+new Date().toISOString()+'\n# 仅记录字段结构和处理结果，账号凭据及定位已省略\n'+entries.map(e=>e.time+' '+e.event+' '+JSON.stringify(e.detail)).join('\n')+'\n';}
 root.MGFusionDiagnostics=Object.freeze({add,describe,clear,exportText,count:()=>entries.length});
})(globalThis);
