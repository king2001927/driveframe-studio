(() => {
'use strict';
const $=id=>document.getElementById(id),d=window.MGFusionDiagnostics;
const page=$('log-center'),entry=$('open-logs'),mine=$('mine');
const hints={standard:'记录关键操作、处理结果及错误。',error:'只记录失败和异常，保留已有日志。',detail:'额外记录请求耗时、解析字段和连接过程。'};
let shown=30,scroll=0;
function rows(){const hours=Number($('log-time').value);return d.query({category:$('log-type').value,level:$('log-level').value,q:$('log-search').value,since:hours?Date.now()-hours*3600000:0});}
function node(tag,txt){const el=document.createElement(tag);el.textContent=txt;return el;}
function render(){
 $('diag-count').textContent=`${{standard:'标准',error:'仅错误',detail:'详细'}[d.mode()]} · ${d.count()} 条记录`;
 if(page.hidden)return;
 page.querySelectorAll('[data-logmode]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.logmode===d.mode())));
 $('mode-hint').textContent=hints[d.mode()]+(d.stored()?'':' 存储不可用，当前仅临时保存。');
 const all=rows();$('log-total').textContent=`显示 ${all.length} / ${d.count()} 条`;
 $('log-more').hidden=all.length<=shown;
 $('diag-share').disabled=$('diag-copy').disabled=!all.length;$('diag-clear').disabled=!d.count();
 const list=$('log-list');list.textContent='';
 if(!all.length)list.append(node('p',d.count()?'没有匹配记录，请调整筛选条件。':'暂无记录。登录或刷新车况后再来查看。'));
 for(const x of all.slice(0,shown)){
  const item=node('article','');item.className='log-entry';item.dataset.level=x.level;
  const head=node('div','');head.append(node('b',x.category+' · '+d.levels[x.level]),node('time',new Date(x.time).toLocaleString('zh-CN',{hour12:false})));
  item.append(head,node('h3',d.title(x)));if(d.summary(x))item.append(node('p',d.summary(x)));item.append(node('small',x.event));list.append(item);
 }
}
function hideExport(){const t=$('diag-export');t.hidden=true;t.value='';$('log-feedback').textContent='';}
function filter(){shown=30;hideExport();render();}
function close(back){if(page.hidden)return;page.hidden=true;$('mine-body').hidden=false;hideExport();if(back){entry.focus({preventScroll:true});window.scrollTo(0,scroll);}}
entry.onclick=()=>{scroll=window.scrollY;$('mine-body').hidden=true;page.hidden=false;filter();window.scrollTo(0,0);};
$('log-back').onclick=()=>close(true);
document.querySelectorAll('.dock-item').forEach(b=>b.addEventListener('click',()=>close(false)));
new MutationObserver(()=>{if(mine.hidden)close(false);}).observe(mine,{attributes:true,attributeFilter:['hidden']});
page.querySelectorAll('[data-logmode]').forEach(b=>b.onclick=()=>d.setMode(b.dataset.logmode));
for(const k of ['log-type','log-level','log-time'])$(k).onchange=filter;
$('log-search').oninput=filter;
$('log-reset').onclick=()=>{for(const k of ['log-type','log-level','log-time','log-search'])$(k).value='';filter();};
$('log-more').onclick=()=>{shown+=30;render();};
$('diag-clear').onclick=()=>{if(confirm('清空全部 '+d.count()+' 条本机日志？包括筛选之外的记录，清空后无法恢复。')){hideExport();d.clear();}};
window.chejingFilteredLogs=()=>d.exportText(rows());
window.addEventListener('mg-diagnostics',render);render();
})();
