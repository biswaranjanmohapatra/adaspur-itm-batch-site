// Retired service worker.
// The site briefly shipped an offline-capable service worker. Browsers that
// installed it fetch this file when they check for updates; it deletes the old
// caches, unregisters itself and reloads open tabs so they get the current site.
self.addEventListener('install', () => self.skipWaiting());

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    const keys = await caches.keys();
    await Promise.all(keys.map((key) => caches.delete(key)));
    await self.registration.unregister();
    const windows = await self.clients.matchAll({ type: 'window' });
    windows.forEach((client) => client.navigate(client.url));
  })());
});
