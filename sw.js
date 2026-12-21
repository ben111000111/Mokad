// Service worker: the app opens even without a connection. Data itself is synced by the app with Supabase.
const VERSION = 'mokad-2.1.0';   // the same number as APP_VER in index.html
const SHELL = ['./', './index.html', './config.js', './manifest.webmanifest', './icon-192.png', './icon-512.png', './vendor/supabase.js',
  './vendor/xlsx.full.min.js'];
self.addEventListener('install', e => { e.waitUntil(caches.open(VERSION).then(c => Promise.all(SHELL.map(u => c.add(u).catch(() => null)))).then(() => self.skipWaiting())); });
self.addEventListener('activate', e => { e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== VERSION).map(k => caches.delete(k)))).then(() => self.clients.claim())); });
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.hostname.endsWith('supabase.co') || u.hostname.endsWith('supabase.in')) return; // never cache data or auth
  // app files: network first (so updates arrive), cache as fallback when offline
  e.respondWith(fetch(e.request).then(r => { if (r.ok && (u.origin === location.origin || SHELL.includes(e.request.url) || u.hostname.includes('fonts.g'))) { const c = r.clone(); caches.open(VERSION).then(x => x.put(e.request, c)); } return r; })
    .catch(() => caches.match(e.request).then(r => r || caches.match('./index.html'))));
});
