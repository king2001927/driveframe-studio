(() => {
  'use strict';
  const $ = id => document.getElementById(id);
  const tabs = ['tab-dash','tab-keys','tab-location','tab-mine'];
  function showTab(id) {
    const tab = $(id); if (!tab) return;
    tab.click(); window.scrollTo({top:0, behavior:'smooth'});
  }
  $('home-brand').addEventListener('click', () => showTab('tab-dash'));
  tabs.forEach(id => $(id).addEventListener('click', () => {
    window.scrollTo({top:0, behavior:'smooth'});
  }));
  document.querySelectorAll('[data-home-action]').forEach(button => {
    button.addEventListener('click', () => {
      const action = button.dataset.homeAction;
      if (action === 'climate') {
        const panel=$('climate-panel');panel.hidden=!panel.hidden;
        button.setAttribute('aria-expanded',String(!panel.hidden));
        if(!panel.hidden)panel.scrollIntoView({behavior:'smooth',block:'center'});
        return;
      }
      const target = $('q-' + action);
      if (!target || target.disabled) {
        showTab('tab-mine');
        $('auth-message').textContent = '请先登录并同步你的 MG7';
        $('auth-message').dataset.tone = 'error';
        return;
      }
      target.click();
    });
  });
  const toast = document.createElement('div');
  toast.className = 'toast'; toast.setAttribute('role','status');
  document.body.appendChild(toast);
  let timer;
  const message = $('auth-message');
  new MutationObserver(() => {
    if ($('mine').hidden && message.textContent.trim()) {
      toast.textContent = message.textContent;
      toast.classList.add('is-visible');
      clearTimeout(timer); timer = setTimeout(() => toast.classList.remove('is-visible'), 4500);
    }
  }).observe(message, {childList:true, subtree:true, characterData:true});
  const coords = $('loc-coord'), map = $('open-map');
  function updateMap() {
    const values = coords.dataset.mapLat && coords.dataset.mapLon ? [Number(coords.dataset.mapLon),Number(coords.dataset.mapLat)] : [];
    const valid = values.length === 2 && values.every(Number.isFinite) && Math.abs(values[0]) <= 180 && Math.abs(values[1]) <= 90;
    map.hidden = !valid;
    if (valid) map.href = 'https://maps.apple.com/?q=MG7&ll='+encodeURIComponent(values[1]+','+values[0]);
    const caption = document.querySelector('.map-placeholder span');
    if(valid)caption.textContent = '车辆最近上报位置';
  }
  new MutationObserver(updateMap).observe(coords, {childList:true,subtree:true,characterData:true,attributes:true,attributeFilter:['data-map-lat','data-map-lon']});
  updateMap();
  const diagnostics = window.MGFusionDiagnostics;
  function updateDiagnostics() {
    if ($('diag-count') && diagnostics) $('diag-count').textContent = `${diagnostics.count()} 条读取记录 · 0.6.1（61）`;
  }
  function exposeDiagnostics(text) {
    const field = $('diag-export');
    if (field) { field.value = text; field.hidden = false; field.focus(); field.select(); }
  }
  async function exportDiagnostics(copyOnly) {
    if (!diagnostics) return;
    const text = diagnostics.exportText();
    const file = new File([text], `chejing-0.6.1-${new Date().toISOString().replace(/[:.]/g,'-')}.log`, {type:'text/plain'});
    if (!copyOnly && window.ChejingShareDiagnostics) {
      try { await window.ChejingShareDiagnostics(text, file.name); return; }
      catch (error) { message.textContent = error.message || '系统分享未完成'; exposeDiagnostics(text); return; }
    }
    if (!copyOnly && navigator.share && navigator.canShare && navigator.canShare({files:[file]})) {
      try { await navigator.share({title:'车镜读取诊断',files:[file]}); return; }
      catch (error) { if (error && error.name === 'AbortError') return; }
    }
    if (copyOnly && navigator.clipboard && navigator.clipboard.writeText) {
      try { await navigator.clipboard.writeText(text); message.textContent='脱敏诊断已复制'; return; } catch (_) {}
    }
    exposeDiagnostics(text);
    if (copyOnly) {
      const ok=document.execCommand('copy'); message.textContent=ok?'脱敏诊断已复制':'诊断已展开，长按复制即可';
    } else {
      const url=URL.createObjectURL(file),a=document.createElement('a');a.href=url;a.download=file.name;document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),60000);
      message.textContent='诊断已导出；也可复制下方诊断内容';
    }
  }
  if ($('diag-copy')) $('diag-copy').addEventListener('click',()=>exportDiagnostics(true));
  if ($('diag-share')) $('diag-share').addEventListener('click',()=>exportDiagnostics(false));
  if ($('diag-clear')) $('diag-clear').addEventListener('click',()=>{ diagnostics.clear(); if($('diag-export'))$('diag-export').hidden=true; updateDiagnostics(); });
  window.addEventListener('mg-diagnostics',updateDiagnostics); updateDiagnostics();
})();
