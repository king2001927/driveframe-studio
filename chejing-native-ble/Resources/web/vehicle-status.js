(() => {
 'use strict';
 const $=id=>document.getElementById(id), dash=$('dashboard'), board=dash.querySelector('.board');
 const icon=name=>`<svg class="icon" aria-hidden="true"><use href="#i-${name}"></use></svg>`;
 const entry=document.createElement('button');
 entry.id='status-open';entry.type='button';entry.setAttribute('aria-controls','status-page');
 entry.innerHTML=`${icon('grid')}车况详情<span id="st-hint"></span>${icon('chevron')}`;
 board.querySelector('.status-grid').before(entry);
 const back=document.createElement('button');back.type='button';back.id='status-back';back.className='round-icon';
 back.setAttribute('aria-label','返回首页');back.innerHTML=icon('chevron');back.hidden=true;
 $('home-brand').before(back);
 const heading=document.createElement('div');heading.className='mast-title';heading.hidden=true;
 heading.innerHTML='<h1>车况详情</h1><span>MG7 · 燃油</span>';
 const original=document.querySelector('.mast-title');original.before(heading);
 const page=document.createElement('div');page.id='status-page';page.hidden=true;dash.append(page);
 const title=(symbol,name,note='')=>`<h2>${icon(symbol)}${name}<small>${note}</small></h2>`;
 const fields=(items)=>items.map(([id,name])=>`<div><dt>${name}</dt><dd id="st-${id}">—</dd></div>`).join('');
 const positions=[['driver','左前'],['passenger','右前'],['rear_left','左后'],['rear_right','右后']];
 const rows=positions.map(([k,name])=>`<tr><th scope="row">${name}</th><td id="st-${k}_door"></td><td id="st-${k}_window"></td></tr>`).join('');
 const tires=positions.map(([k,name],i)=>`<div><dt>${name}</dt><dd id="st-tire${i}"></dd></div>`).join('');
 page.innerHTML=`<p class="st-time" id="st-time"></p>
 <article class="card st-summary"><dl>${fields([['fuel','剩余油量'],['range','剩余续航'],['odo','总里程'],['temp','车内温度'],['ac','空调'],['lock','中央门锁']])}</dl><p id="st-energy" hidden></p></article>
 <article class="card">${title('door','车门与车窗','<span id="st-alert"></span>')}
 <table><thead><tr><th scope="col">位置</th><th scope="col">车门</th><th scope="col">车窗</th></tr></thead><tbody>${rows}</tbody></table>
 <dl class="st-other">${fields([['bonnet','引擎盖'],['sunroof','天窗'],['boot','后备箱']])}</dl></article>
 <article class="card">${title('wheel','四轮胎压','单位 bar')}<dl class="st-tyres">${tires}</dl></article>
 <p class="st-note">显示最近一次读取的车况，未上报的项目以「—」表示。</p>`;
 const car=board.querySelector('.top-car').cloneNode(true);car.removeAttribute('class');car.classList.add('st-car');page.querySelector('.st-tyres').append(car);
 let saved=0;
 function show(on,restore=true){
  if(on===!page.hidden)return;
  if(on)saved=window.scrollY;
  board.hidden=original.hidden=$('home-brand').hidden=on;
  back.hidden=heading.hidden=page.hidden=!on;
  if(on)page.prepend($('refresh-progress'));else $('hero').after($('refresh-progress'));
  if(!restore)return;
  (on?back:entry).focus({preventScroll:true});window.scrollTo(0,on?0:saved);
 }
 entry.onclick=()=>show(true);back.onclick=()=>show(false);
 document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!page.hidden)show(false);});
 document.querySelectorAll('.dock-item').forEach(button=>button.addEventListener('click',()=>show(false,false)));
 new MutationObserver(()=>{if(dash.hidden)show(false,false);}).observe(dash,{attributes:true,attributeFilter:['hidden']});
 const put=(key,value,warn=false)=>{const n=$('st-'+key);n.textContent=value;n.classList.toggle('warn',warn);n.classList.toggle('unknown',value==='—');};
 const yesNo=(b,y,n)=>b===true?y:b===false?n:'—';
 const metric=(n,unit)=>Number.isFinite(n)?n.toLocaleString('zh-CN',{maximumFractionDigits:2})+unit:'—';
 const stamp=t=>Number.isFinite(t)?new Date(t).toLocaleString('zh-CN',{year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:false}):'—';
 function render(v){
  const s=v.openings||{};
  put('time',v.live?`车辆上报  ${stamp(v.reportedAt)}`:'尚未同步 · 点击右上角刷新');
  put('fuel',metric(v.fuelPct,'%'));put('range',metric(v.rangeKm,' km'));
  put('odo',metric(v.snapshot?.odometerKm,' km'));put('temp',metric(v.cabin,' °C'));
  put('ac',yesNo(v.acOn,'已开启','已关闭'));put('lock',yesNo(v.locked,'已锁止','未锁止'),v.locked===false);
  const times=[];
  if(Number.isFinite(v.fuelPct)&&v.fuelReportedAt!==v.reportedAt)times.push('油量上报 '+stamp(v.fuelReportedAt));
  if(Number.isFinite(v.rangeKm)&&v.rangeReportedAt!==v.reportedAt)times.push('续航上报 '+stamp(v.rangeReportedAt));
  put('energy',times.join('\n'));$('st-energy').hidden=!times.length;
  const keys=['boot','bonnet','sunroof'];
  positions.forEach(([k],i)=>{
   keys.push(k+'_door',k+'_window');const n=v.tirePressureBar?.[i];
   put('tire'+i,Number.isFinite(n)&&n>0?n.toFixed(2):'—');
  });
  for(const k of keys)put(k,yesNo(s[k],'已打开','已关闭'),s[k]===true);
  const count=keys.filter(k=>s[k]===true).length;
  const unknown=keys.filter(k=>typeof s[k]!=='boolean').length;
  const alert=count?`${count} 处未关`:unknown===0?'全部关闭':unknown===keys.length?'':'部分未上报';
  put('alert',alert,count>0);put('hint',count?alert:v.locked===false?'未锁止':'',count>0||v.locked===false);
 }
 window.ChejingStatus=Object.freeze({render});
})();
