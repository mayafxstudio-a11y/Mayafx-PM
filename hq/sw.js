// Mayafx HQ service worker (v2). Always loads the newest HQ from the network,
// skipping the browser cache, so updates show up the next time the app opens.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(self.clients.claim()));
self.addEventListener('fetch', e => {
  const req = e.request, url = new URL(req.url);
  if (req.method !== 'GET' || url.origin !== self.location.origin) return;
  if (req.mode === 'navigate' || /\.(html|js|webmanifest)$/.test(url.pathname) || url.pathname.endsWith('/')) {
    e.respondWith(fetch(req, { cache: 'no-store' }).catch(() => fetch(req)));
  }
});
