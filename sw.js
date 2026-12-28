// Network only, so people never see a stale app. Shows a plain message when offline.
self.addEventListener('fetch', e => {
  if(e.request.mode === 'navigate') e.respondWith(fetch(e.request).catch(() => new Response('You are offline. Reconnect to use Sound Board.', { headers:{ 'Content-Type':'text/plain' } })));
});
