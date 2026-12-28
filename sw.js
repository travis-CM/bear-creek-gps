// App files + course data: network first, but fall back to the saved copy after 4 s (weak signal on the course).
// Map tiles are cached by the app itself (bcgps-tiles, Cache API); the service worker leaves them alone so they are not stored twice.
const V = 'bcgps-v20';
const PRECACHE = ['./', 'index.html', 'app.js', 'sw.js', 'course.json', 'dem.bin', 'dem_tcc.bin', 'dem_lk.bin', 'manifest.json', 'icon.svg', 'icon-180.png', 'logo-golfhub.png',
  'vendor/leaflet.js', 'vendor/leaflet.css', 'vendor/leaflet-rotate.js'];
// A new version takes over only when every file the app needs was saved: if one fails, this install fails, the old worker and its full cache stay, and the browser tries again later. Icons may be missing.
const OPTIONAL = /^(manifest\.json|icon|logo)/;
self.addEventListener('install', e => { self.skipWaiting(); e.waitUntil(caches.open(V).then(c => Promise.all(PRECACHE.map(f => { const p = c.add(new Request(f, {cache: 'reload'})); return OPTIONAL.test(f) ? p.catch(() => {}) : p; })))); });
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => /^bcgps-v/.test(k) && k !== V).map(k => caches.delete(k)))).then(() => self.clients.claim())));
let slowUntil = 0; // the page itself had to come from the saved copy: give its files from the copy at once, one 4 s wait instead of three
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url), nav = e.request.mode === 'navigate';
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  if (u.searchParams.has('live')) { e.respondWith(fetch(e.request, {cache: 'no-store'})); return; } // the Update button asks the server or nobody; it saves the files itself once all of them arrived
  const key = u.origin + u.pathname; // one cache entry per file, whatever the ?v= / ?u= query
  const net = fetch(e.request, {cache: 'no-store'}).then(async r => { if (r.ok) { const cp = r.clone(); await r.clone().arrayBuffer(); /* the whole file, not just its headers: a stalled download must lose to the saved copy */ caches.open(V).then(c => c.put(key, cp)).catch(() => {}); } return r; });
  // slow or offline: the saved copy; nothing saved yet: keep waiting for the network instead of failing
  const saved = () => caches.match(key).then(r => r || (nav ? caches.match('index.html').then(x => x || net) : net));
  if (!nav && Date.now() < slowUntil) { e.respondWith(caches.match(key).then(r => r || net)); e.waitUntil(net.catch(() => {})); return; }
  const slow = () => { if (nav) slowUntil = Date.now() + 15000; return saved(); };
  e.respondWith(Promise.race([net, new Promise((_, rej) => setTimeout(rej, 4000))]).then(r => {
    if (r.status === 404 || r.status >= 500) return caches.match(key).then(c => c ? slow() : r); // the server is up but broken (half-finished deploy, error page): a saved app file beats an error
    if (nav) slowUntil = 0;
    return r;
  }, slow));
});
