"use strict";

self.addEventListener(
  "push",
  event => {
    let payload = {
      title:
        "Black Stag Marketing Studio",

      body:
        "You have something scheduled tomorrow.",

      tag:
        "black-stag-reminder",

      data: {
        url:
          "./?view=calendar"
      }
    };

    try {
      if (
        event.data
      ) {
        payload = {
          ...payload,
          ...event.data.json()
        };
      }
    } catch (error) {
      try {
        payload.body =
          event.data?.text?.() ||
          payload.body;
      } catch {}
    }

    event.waitUntil(
      self.registration
        .showNotification(
          payload.title,
          {
            body:
              payload.body,

            tag:
              payload.tag ||
              "black-stag-reminder",

            data:
              payload.data ||
              {
                url:
                  "./?view=calendar"
              },

            renotify:
              false
          }
        )
    );
  }
);


self.addEventListener("install", event => { event.waitUntil(self.skipWaiting()); });
self.addEventListener("activate", event => { event.waitUntil(self.clients.claim()); });

self.addEventListener("notificationclick", event => {
  event.notification.close();
  event.waitUntil((async () => {
    const scope = new URL(self.registration.scope);
    let target;
    try {
      target = new URL(event.notification.data?.url || "./?view=calendar", scope);
      if (target.origin !== scope.origin || !target.pathname.startsWith(scope.pathname)) throw Error("Outside scope");
    } catch {
      target = new URL("./", scope);
    }
    const windows = (await self.clients.matchAll({type:"window",includeUncontrolled:true})).filter(client => {
      try {const u=new URL(client.url);return u.origin===scope.origin&&u.pathname.startsWith(scope.pathname);} catch {return false;}
    });
    const exact=windows.find(client=>client.url===target.href);
    if(exact){await exact.focus();return;}
    const existing=windows.find(client=>typeof client.navigate==="function");
    if(existing){
      try {
        const navigated=await existing.navigate(target.href);
        if(navigated){await navigated.focus();return;}
      } catch {}
    }
    if(self.clients.openWindow)await self.clients.openWindow(target.href);
  })());
});
