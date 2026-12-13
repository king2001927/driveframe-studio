(() => {
  'use strict';
  const pref='chejing.appearance', root=document.documentElement;
  const media=window.matchMedia('(prefers-color-scheme: dark)');
  const valid=value=>['light','dark','system'].includes(value);
  let mode=window.chejingInitialAppearance;
  if(!valid(mode))try{mode=localStorage.getItem(pref);}catch(_){}
  if(!valid(mode))mode='system';
  function refresh(){
    const palette=mode==='system'?(media.matches?'dark':'light'):mode;
    root.dataset.theme=palette;
    root.dataset.appearance=mode;
    document.querySelector('meta[name="theme-color"]').content=palette==='light'?'#f2f6fb':'#090d1a';
    document.querySelectorAll('.appearance-picker button').forEach(button=>button.setAttribute('aria-pressed',String(button.dataset.mode===mode)));
    const label=document.getElementById('appearance-now');
    if(label)label.textContent=palette==='dark'?'当前为深色':'当前为浅色';
  }
  function setMode(value){
    if(!valid(value))return;
    mode=value;
    try{localStorage.setItem(pref,mode);}catch(_){}
    refresh();
    if(window.ChejingNative)window.ChejingNative.request('appearance',{mode}).catch(()=>{
      if(mode===value)document.getElementById('appearance-now').textContent='系统外观同步失败，请重试';
    });
  }
  refresh();
  media.addEventListener('change',refresh);
  window.addEventListener('pageshow',refresh);
  document.addEventListener('visibilitychange',refresh);
  document.addEventListener('DOMContentLoaded',()=>{
    document.querySelectorAll('.appearance-picker button').forEach(button=>button.addEventListener('click',()=>setMode(button.dataset.mode)));
    refresh();
  });
})();
