"use strict";
(() => {
  const scope = new URL("./", location.href);
  const cacheName = "bsms-raven-navigation-v1";
  const key = new URL("./__raven_pending_order__",scope).href;
  const ledger = new URL("./artisans-ledger.html",scope);
  let running=false, messageUrl="";
  function valid(raw) {
    try {
      const u=new URL(raw,scope);
      const order=u.searchParams.get("order")||"";
      return u.origin===scope.origin && u.pathname===ledger.pathname && order.length>0 && order.length<=200 ? u : null;
    } catch {return null;}
  }
  async function drain(){
    if(running||document.visibilityState==="hidden")return;
    running=true;
    let cache=null, record=null;
    try {
      if("caches" in window){
        cache=await caches.open(cacheName);
        const response=await cache.match(key);
        if(response)record=await response.json();
      }
    }catch{}
    try{
      const recent=record&&Date.now()-Number(record.at)<180000&&Date.now()>=Number(record.at);
      const destination=valid(recent?record.url:messageUrl);
      messageUrl="";
      if(cache&&record)await cache.delete(key).catch(()=>{});
      if(destination){
        if(location.href!==destination.href)location.assign(destination.href);
      }
    }finally{running=false;}
  }
  if("serviceWorker" in navigator){
    navigator.serviceWorker.addEventListener("message",event=>{
      if(event.data?.type!=="BSMS_RAVEN_OPEN_ORDER")return;
      const target=valid(event.data.url);
      if(target){messageUrl=target.href;void drain();}
    });
  }
  window.addEventListener("pageshow",()=>void drain());
  window.addEventListener("focus",()=>void drain());
  document.addEventListener("visibilitychange",()=>{if(document.visibilityState==="visible")void drain();});
  void drain();
})();
