// Network only, so people never see a stale app. Shows a plain message when offline.
self.addEventListener('fetch', e => {
  if(e.request.mode === 'navigate') e.respondWith(fetch(e.request).catch(() => new Response('You are offline. Reconnect to use Sound Board.', { headers:{ 'Content-Type':'text/plain' } })));
});
self.addEventListener('push', e => {
  let n = {};
  try{ n = e.data.json(); }catch(err){}
  e.waitUntil(self.registration.showNotification(n.title || 'Sound Board', { body:n.body || '', icon:'icon-192.png', badge:'icon-192.png', tag:n.id }));
});
self.addEventListener('notificationclick', e => {
  e.notification.close();
  const id = e.notification.tag || '';
  e.waitUntil(clients.matchAll({ type:'window', includeUncontrolled:true }).then(list => {
    if(!list.length) return clients.openWindow(id ? '/?n=' + encodeURIComponent(id) : '/');
    list[0].postMessage({ n:id });
    return list[0].focus();
  }));
});
