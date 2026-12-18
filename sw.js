// sw.js — Line Downtime Tracker Service Worker
// Bump this version string any time you deploy an update.
// The update banner in the app will appear automatically.
const CACHE = 'downtime-tracker-v29';

const ASSETS = [
  './',
  './index.html',
  './manifest.json',
  './icon-192.svg',
  './icon-512.svg',
];

// The Documents tab's PDFs, their search indexes and the PDF.js viewer
// library are big (~20 MB) and rarely change, so they live in their own
// cache that is NOT wiped when CACHE above is bumped — a normal app update
// doesn't re-download them. What belongs in it is decided at install time:
//   • LIB_ASSETS below (rename the vendor folder when upgrading PDF.js)
//   • every document listed in docs/docs.json (rebuilt by tools/build-doc-index.ps1;
//     each URL carries a ?v= so a replaced PDF is fetched again)
// Anything in the cache that is no longer wanted is pruned after a successful install.
const DOCS_CACHE = 'downtime-docs';

const LIB_ASSETS = [
  './vendor/pdfjs-4.10.38/pdf.min.mjs',
  './vendor/pdfjs-4.10.38/pdf.worker.min.mjs',
];

const abs = url => new URL(url, self.location).href;

async function cacheDocsAndLibs() {
  const cache = await caches.open(DOCS_CACHE);

  const manifestRes = await fetch('./docs/docs.json', { cache: 'no-cache' });
  if (!manifestRes.ok) throw new Error('docs.json: ' + manifestRes.status);
  const manifest = await manifestRes.clone().json();

  const files = [...LIB_ASSETS];
  (manifest.docs || []).forEach(d => files.push('./' + d.pdf, './' + d.index));

  // one at a time — keeps memory low while pulling several MB per file
  for (const f of files) {
    if (!(await cache.match(abs(f)))) await cache.add(abs(f));
  }
  // manifest goes in last so a half-finished install never advertises
  // documents that aren't cached yet
  await cache.put(abs('./docs/docs.json'), manifestRes);

  const wanted = new Set([...files, './docs/docs.json'].map(abs));
  for (const req of await cache.keys()) {
    if (!wanted.has(req.url)) await cache.delete(req);
  }
}

// ── INSTALL: cache all assets ──────────────────────────────
// If the document library can't be downloaded the whole install fails and the
// previous version keeps running; the browser retries on the next visit. That
// keeps an app update all-or-nothing: you never get the new Documents tab
// without the documents actually being available offline.
self.addEventListener('install', event => {
  event.waitUntil(Promise.all([
    caches.open(CACHE).then(cache => cache.addAll(ASSETS)),
    cacheDocsAndLibs(),
  ]));
});

// ── ACTIVATE: remove old caches ───────────────────────────
self.addEventListener('activate', event => {
  event.waitUntil(
    caches.keys().then(keys =>
      Promise.all(keys.filter(k => k !== CACHE && k !== DOCS_CACHE).map(k => caches.delete(k)))
    ).then(() => self.clients.claim())
  );
});

// ── FETCH: cache-first, fall back to network ──────────────
self.addEventListener('fetch', event => {
  event.respondWith(
    caches.match(event.request).then(cached => cached || fetch(event.request))
  );
});

// ── MESSAGE: allow app to trigger SW update ───────────────
self.addEventListener('message', event => {
  if (event.data && event.data.type === 'SKIP_WAITING') {
    self.skipWaiting();
  }
});
