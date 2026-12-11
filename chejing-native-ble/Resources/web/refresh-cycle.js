/* Manual refresh: one update request, bounded reads, only a newer report is fresh. */
(function(root){
 'use strict';
 function stamp(sample){
  if(!sample||typeof sample!=='object')return null;
  if(!Number.isFinite(sample.fuelPct)||!Number.isFinite(sample.rangeKm))return null;
  return Number.isFinite(sample.energyReportedAt)?sample.energyReportedAt:null;
 }
 async function run(options){
  const now=options.now||Date.now;
  const wait=options.wait||(ms=>new Promise(resolve=>setTimeout(resolve,ms)));
  const current=options.current||(()=>true),stage=options.stage||(()=>{});
  const limit=Math.min(15,Math.max(1,options.maxAttempts||15));
  const interval=options.intervalMs===undefined?3000:options.intervalMs;
  const baseline=stamp(options.baseline);
  if(!current())return {state:'cancelled',attempts:0};
  const requestedAt=now(), earliestReport=Math.floor(requestedAt/1000)*1000;
  const deadline=requestedAt+Math.min(120000,Math.max(3000,options.maxDurationMs||75000));
  stage({state:'requesting',attempt:0});
  await options.submit();
  if(!current())return {state:'cancelled',attempts:0};
  stage({state:'waiting',attempt:0,limit});
  let latest=null,advanced=false,attempts=0;
  for(let attempt=1;attempt<=limit;attempt++){
   if(now()>=deadline)break;
   await wait(Math.min(interval,Math.max(0,deadline-now())));
   if(!current())return {state:'cancelled',attempts};
   if(now()>=deadline)break;
   latest=await options.read();attempts=attempt;
   if(!current())return {state:'cancelled',attempts};
   const time=stamp(latest);
   const forward=time!==null&&(baseline===null||time>baseline);
   advanced=advanced||forward;
   // Reports have second-level precision; a new value alone is not proof of freshness.
   const fresh=now()<=deadline&&forward&&time>=earliestReport&&time<=now()+60000;
   stage({state:fresh?'fresh':'waiting',attempt,limit,reportedAt:time,advanced:forward});
   if(fresh)return {state:'fresh',attempts,sample:latest,reportedAt:time,requestedAt};
  }
  stage({state:'unchanged',attempt:attempts,limit,advanced});
  return {state:'unchanged',attempts,sample:latest,advanced,requestedAt};
 }
 root.MGFusionRefresh=Object.freeze({run,stamp});
 if(typeof module==='object'&&module.exports)module.exports=root.MGFusionRefresh;
})(globalThis);
