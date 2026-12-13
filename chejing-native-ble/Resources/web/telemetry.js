/* 车境：有界解析车况载荷，保留字段路径；未知值保持 null。 */
(function(root){
 'use strict';
 const FORBIDDEN=new Set(['__proto__','prototype','constructor']);
 function decode(value,depth){
  depth=depth||0;if(depth>8)return value;
  if(typeof value==='string'){
   const text=value.trim();if(text.length>262144)return value;
   if(/^[\[{]/.test(text))try{return decode(JSON.parse(text),depth+1);}catch(_){}
   return value;
  }
  if(Array.isArray(value))return value.slice(0,256).map(item=>decode(item,depth+1));
  if(value&&typeof value==='object'){
   const result=Object.create(null);
   Object.keys(value).slice(0,256).forEach(k=>{if(!FORBIDDEN.has(k))result[k]=decode(value[k],depth+1);});
   return result;
  }
  return value;
 }
 function index(payload){
  const rows=[];let visited=0;
  function walk(node,path,depth){
   if(!node||typeof node!=='object'||depth>8||visited++>1200)return;
   if(Array.isArray(node)){
    node.slice(0,32).forEach((item,i)=>walk(item,path+'['+i+']',depth+1));return;
   }
   Object.keys(node).slice(0,256).forEach(key=>{
    if(FORBIDDEN.has(key))return;
    const value=node[key],p=path?path+'.'+key:key;
    rows.push({key,value,path:p});walk(value,p,depth+1);
   });
  }
  walk(decode(payload),'',0);return rows;
 }
 function number(value){
  if(value===null||value===undefined||typeof value==='boolean'||(typeof value==='string'&&!value.trim()))return null;
  if(typeof value!=='string'&&typeof value!=='number')return null;
  const n=Number(value);return Number.isFinite(n)?n:null;
 }
 function bool(value){
  if(value===true||value===1||value==='1'||value==='true')return true;
  if(value===false||value===0||value==='0'||value==='false')return false;
  return null;
 }
 function field(rows,keys,convert){
  convert=convert||function(v){return v;};
  for(const key of keys){
   const matches=rows.filter(row=>row.key===key).sort((a,b)=>a.path.length-b.path.length);
   for(const row of matches){const value=convert(row.value);if(value!==null&&value!==undefined)return {value,path:row.path};}
  }
  return {value:null,path:null};
 }
 function text(value){return typeof value==='string'&&value.trim()?value.trim():null;}
 function object(x){return x&&typeof x==='object'&&!Array.isArray(x)?x:{};}
 function strictNumber(x){return typeof x==='number'&&Number.isFinite(x)?x:null;}
 function strictBool(x){return typeof x==='boolean'?x:null;}
 function findData(payload){
  const unpacked=decode(payload),rows=index(unpacked);
  // Keep the main envelope separate from any compatibility response attached by our transport.
  if(unpacked&&typeof unpacked==='object'&&unpacked.data&&typeof unpacked.data==='object'&&!Array.isArray(unpacked.data))return unpacked.data;
  if(unpacked&&typeof unpacked==='object'&&['vehicle_value','vehicle_state','vehicle_position','vehicle_security'].some(k=>k in unpacked))return unpacked;
  const node=rows.find(r=>r.value&&typeof r.value==='object'&&['vehicle_value','vehicle_state','vehicle_position','vehicle_security'].some(k=>k in r.value));
  if(node)return node.value;
  const data=field(rows,['data'],v=>v&&typeof v==='object'&&!Array.isArray(v)?v:null).value;
  return data||object(unpacked);
 }
 function timestamp(value,now){return typeof value==='number'&&Number.isFinite(value)&&value>=1e12&&value<=now+60000?value:null;}
 function allClosed(s,keys){const states=keys.map(k=>strictBool(s[k]));return states.some(v=>v===true)?false:states.every(v=>v===false)?true:null;}
 function mapVehicle(payload,now){
  now=now||Date.now();const data=findData(payload),v=object(data.vehicle_value),s=object(data.vehicle_state),mg=Object.keys(v).length>0||Object.keys(s).length>0;
  const flat=object(data),sources={};
  const f=(name,keys,convert)=>{const result=field(index(flat),keys,convert);if(result.path)sources[name]=result.path;return result.value;};
  const n=keys=>f(keys[0],keys,number),b=keys=>f(keys[0],keys,bool);
  const pressure=x=>typeof x==='number'&&Number.isFinite(x)&&x>0?x/100:null;
  const typeTires=Array.isArray(flat.tirePressureBar)?flat.tirePressureBar:[];
  // MG7 is ICE: use the documented fuel fields, never electric SOC/range or fuel-level bars.
  let range=mg?strictNumber(v.fuel_range):n(['fuel_range','rangeKm']);
  if(range!==null&&(range<0||range>5000))range=null;
  let fuel=mg?strictNumber(v.fuel_level_prc):n(['fuel_level_prc','fuelPct']);
  if(fuel!==null&&(fuel<0||fuel>100))fuel=null;
  if(mg&&range!==null)sources.rangeKm='vehicle_value.fuel_range';
  if(mg&&fuel!==null)sources.fuelPct='vehicle_value.fuel_level_prc';
  const mileage=mg?strictNumber(v.odometer):n(['odometerKm','mileage','totalMileage','veh_total_mileage']);
  let cabin=mg?strictNumber(v.interior_temperature):n(['cabinTemp','interiorTemp','insideTemp','vehicleInsideTemp']);if(cabin===-40)cabin=null;
  const tyres=mg?['front_left_tyre_pressure','front_right_tyre_pressure','rear_left_tyre_pressure','rear_right_tyre_pressure'].map(k=>pressure(v[k])):typeTires.map(number);
  const reportAt=timestamp(data.update_time,now);
  const mainEnergyAt=timestamp(v.update_time,now)||reportAt;
  let fuelAt=fuel===null?null:mainEnergyAt,rangeAt=range===null?null:mainEnergyAt;
  let fuelEndpoint='vp/1.2/getVehicleStatus',rangeEndpoint='vp/1.2/getVehicleStatus';
  const extra=payload&&payload.__chejingFuel;
  if(extra&&extra.payload){
   const extraData=findData(extra.payload),extraValues=object(extraData.vehicle_value);
   const extraAt=timestamp(extraValues.update_time,now)||timestamp(extraData.update_time,now);
   const extraFuel=strictNumber(extraValues.fuel_level_prc),extraRange=strictNumber(extraValues.fuel_range);
   if(extraFuel!==null&&extraFuel>=0&&extraFuel<=100&&(fuel===null||(extraAt!==null&&(fuelAt===null||extraAt>fuelAt)))){
    fuel=extraFuel;fuelAt=extraAt;fuelEndpoint=extra.endpoint;sources.fuelPct='vehicle_value.fuel_level_prc';
   }
   if(extraRange!==null&&extraRange>=0&&extraRange<=5000&&(range===null||(extraAt!==null&&(rangeAt===null||extraAt>rangeAt)))){
    range=extraRange;rangeAt=extraAt;rangeEndpoint=extra.endpoint;sources.rangeKm='vehicle_value.fuel_range';
   }
  }
  const energyTimes=[];if(fuel!==null)energyTimes.push(fuelAt);if(range!==null)energyTimes.push(rangeAt);
  const energyAt=energyTimes.length&&energyTimes.every(Number.isFinite)?Math.min(...energyTimes):null;
  const openings={};
  for(const key of ['driver_door','passenger_door','rear_left_door','rear_right_door','boot','bonnet','driver_window','passenger_window','rear_left_window','rear_right_window','sunroof']) openings[key]=strictBool(s[key]);
  const result={openings,live:true,id:'live',name:'我的 MG7',brand:'名爵',model:'MG7',powertrain:'ice',rangeKm:range,fuelPct:fuel,batteryPct:null,
   locked:mg?strictBool(s.lock):b(['locked','lockStatus']),
   doorsClosed:mg?allClosed(s,['driver_door','passenger_door','rear_left_door','rear_right_door','boot','bonnet']):b(['doorsClosed','doors']),
   windowsClosed:mg?allClosed(s,['driver_window','passenger_window','rear_left_window','rear_right_window','sunroof']):b(['windowsClosed','windowClosed']),
   cabin,acOn:mg?strictBool(s.climate):b(['acOn','acRunning','airConditionOn']),tirePressureBar:tyres,
   tankLiters:null,batteryKWh:null,snapshot:mileage===null?null:{odometerKm:mileage,fuelPct:fuel,batteryPct:null},previousSnapshot:null,
   reportedAt:reportAt,readAt:now,energyReportedAt:energyAt,fuelReportedAt:fuelAt,rangeReportedAt:rangeAt,fuelEndpoint,rangeEndpoint,sources,mgSchema:mg};
  result.recognized=['rangeKm','fuelPct','locked','doorsClosed','windowsClosed','cabin','acOn'].filter(k=>result[k]!==null);
  if(!result.recognized.includes('doorsClosed') && !result.recognized.includes('windowsClosed') && Object.values(openings).some(v=>typeof v==='boolean'))result.recognized.push('openings');
  if(mileage!==null)result.recognized.push('odometerKm');
  if(tyres.some(x=>x!==null))result.recognized.push('tirePressureBar');
  return result;
 }
 function parsePosition(payload,now){
  now=now||Date.now();const data=findData(payload),security=object(data.vehicle_security),p=object(data.vehicle_position);
  if(security.position_authorization_status!==true)return {state:'unauthorized',point:null};
  if(!Object.keys(p).length)return {state:'missingPosition',point:null};
  const lat=typeof p.latitude==='string'?number(p.latitude):null,lon=typeof p.longitude==='string'?number(p.longitude):null;
  if(lat===null||lon===null||Math.abs(lat)>90||Math.abs(lon)>180||Math.abs(lat)+Math.abs(lon)<=.001)return {state:'invalidCoordinates',point:null};
  const updated=timestamp(p.update_time,now);
  if(updated===null||updated<=1e12)return {state:'invalidTimestamp',point:null};
  return {state:'ready',point:{latitude:lat,longitude:lon,reportedAt:updated},address:null};
 }
 function gcjToWgs(lat,lon){
  if(lon<72.004||lon>137.8347||lat<.8293||lat>55.8271)return {latitude:lat,longitude:lon};
  const x=lon-105,y=lat-35,pi=Math.PI;
  let dlat=-100+2*x+3*y+.2*y*y+.1*x*y+.2*Math.sqrt(Math.abs(x));
  dlat+=(20*Math.sin(6*x*pi)+20*Math.sin(2*x*pi))*2/3;
  dlat+=(20*Math.sin(y*pi)+40*Math.sin(y*pi/3))*2/3;
  dlat+=(160*Math.sin(y*pi/12)+320*Math.sin(y*pi/30))*2/3;
  let dlon=300+x+2*y+.1*x*x+.1*x*y+.1*Math.sqrt(Math.abs(x));
  dlon+=(20*Math.sin(6*x*pi)+20*Math.sin(2*x*pi))*2/3;
  dlon+=(20*Math.sin(x*pi)+40*Math.sin(x*pi/3))*2/3;
  dlon+=(150*Math.sin(x*pi/12)+300*Math.sin(x*pi/30))*2/3;
  const rad=lat*pi/180,magic=1-.006693421622965943*Math.sin(rad)**2,sqrt=Math.sqrt(magic);
  dlat=dlat*180/((6378245*(1-.006693421622965943))/(magic*sqrt)*pi);
  dlon=dlon*180/(6378245/sqrt*Math.cos(rad)*pi);
  return {latitude:lat-dlat,longitude:lon-dlon};
 }

 root.MGFusionTelemetry=Object.freeze({decode,index,number,bool,field,text,findData,mapVehicle,parsePosition,gcjToWgs});
 if(typeof module==='object'&&module.exports)module.exports=root.MGFusionTelemetry;
})(globalThis);
