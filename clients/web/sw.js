const CACHE = 'vlcmodern-companion-v2';
const ASSETS = ['/client/', '/client/index.html', '/client/style.css', '/client/app.mjs', '/client/catalog-core.mjs', '/client/catalog-worker.mjs', '/client/manifest.webmanifest', '/client/icon.svg', '/client/vendor/hls.min.js'];
self.addEventListener('install', event => event.waitUntil(caches.open(CACHE).then(cache => cache.addAll(ASSETS)).then(() => self.skipWaiting())));
self.addEventListener('activate', event => event.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(key => key.startsWith('vlcmodern-companion-') && key !== CACHE).map(key => caches.delete(key)))).then(() => self.clients.claim())));
self.addEventListener('fetch', event => {
  const url = new URL(event.request.url);
  if (event.request.method !== 'GET' || url.origin !== self.location.origin || url.search || !ASSETS.includes(url.pathname)) return;
  // Never intercept/cache API calls, session secrets, provider URLs or media.
  event.respondWith(caches.match(url.pathname).then(cached => cached || fetch(event.request)));
});
