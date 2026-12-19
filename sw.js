// Poppie's app service worker (19 Dec 2026): Josh's iPhone alerts only. Registered only when Josh turns alerts on
// from the Josh tab. No fetch handler, so it never caches or changes how pages load on any device.
self.addEventListener("push", (e) => {
  let d = {};
  try { d = e.data ? e.data.json() : {}; } catch (_) { d = { body: e.data ? e.data.text() : "" }; }
  // iOS stops delivering if a push shows nothing, so every push shows a notification.
  e.waitUntil(self.registration.showNotification(String(d.title || "Poppie's"), {
    body: String(d.body || ""), icon: "icons/icon-192.png", tag: d.tag ? String(d.tag) : undefined, data: { url: String(d.url || "./") },
  }));
});
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const url = new URL((e.notification.data && e.notification.data.url) || "./", self.registration.scope).href;
  e.waitUntil(self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((cs) => {
    for (const c of cs) if ("focus" in c) return c.focus();
    return self.clients.openWindow(url);
  }));
});
