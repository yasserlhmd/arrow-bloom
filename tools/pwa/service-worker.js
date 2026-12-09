/* Arrow Bloom offline service worker. tools/pwa/prepare.py puts it in place of
 * Godot's own index.service.worker.js and fills in the file list and build id;
 * tools/pwa/site.py fills in the channel.
 *
 * - Install: downloads the whole game (about 40 MB) into a cache named after
 *   this build, so the next start is instant and works with no connection.
 *   An update downloads fresh copies (no HTTP cache) and then waits.
 * - The page tells a waiting build to take over (message "skipWaiting") and
 *   reloads; old caches of the same channel are then deleted.
 * - Reminders: the game's plan (pwa.js P.reminders) is kept in its own cache;
 *   due ones are shown on Periodic Background Sync or when the page asks.
 * - Only files directly in this folder are served from the cache, so the
 *   stable site never answers for /beta/ and the other way round.
 */
const CHANNEL = '__CHANNEL__';
const BUILD = '__BUILD__';
const FILES = __FILES__;
const PREFIX = 'arrow-bloom-' + CHANNEL + '-';
const CACHE = PREFIX + BUILD;
const SCOPE = new URL('./', self.location).href;

self.addEventListener('install', (event) => {
  const updating = !!self.registration.active;
  event.waitUntil(caches.open(CACHE).then((cache) => Promise.all(FILES.map((f) =>
    fetch(new Request(SCOPE + f, { cache: updating ? 'reload' : 'default' })).then((r) => {
      if (!r.ok) throw new Error(f + ' ' + r.status);
      return cache.put(SCOPE + f, r);
    })))));
  // The very first install takes over right away; updates wait for the page.
  if (!updating) self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(caches.keys()
    .then((keys) => Promise.all(keys.filter((k) => k.startsWith(PREFIX) && k !== CACHE).map((k) => caches.delete(k))))
    .then(() => self.clients.claim()));
});

self.addEventListener('message', (event) => {
  if (event.data === 'skipWaiting') self.skipWaiting();
  if (event.data === 'reminders-check') event.waitUntil(checkReminders());
});

// ------------------------------------------------------------ reminders
const RCACHE = 'arrow-bloom-reminders-' + CHANNEL;
const RKEY = SCOPE + '__reminders.json';
const LATE = 6 * 3600;   // a reminder more than 6 hours late is skipped

async function checkReminders() {
  const c = await caches.open(RCACHE);
  const r = await c.match(RKEY);
  if (!r) return;
  const st = await r.json();
  const now = Date.now() / 1000;
  const shown = st.shown || [];
  let changed = false;
  for (const it of st.plan || []) {
    const key = it.id + '@' + it.at;
    if (it.at > now || it.at < now - LATE || shown.includes(key)) continue;
    shown.push(key);
    changed = true;
    if (self.Notification && Notification.permission === 'granted') {
      await self.registration.showNotification(it.title || 'Arrow Bloom', {
        body: it.body || '', tag: 'arrow-bloom-reminder', icon: SCOPE + 'index.icon.png', data: { url: SCOPE },
      });
    }
  }
  if (changed) {
    st.shown = shown.slice(-20);
    await c.put(RKEY, new Response(JSON.stringify(st), { headers: { 'Content-Type': 'application/json' } }));
  }
}

self.addEventListener('periodicsync', (event) => {
  if (event.tag === 'reminders') event.waitUntil(checkReminders());
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  event.waitUntil(self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((list) => {
    for (const w of list) if (w.url.startsWith(SCOPE) && 'focus' in w) return w.focus();
    return self.clients.openWindow(SCOPE);
  }));
});

function local(url) {
  if (!url.startsWith(SCOPE)) return null;
  const rest = url.slice(SCOPE.length).split('#')[0].split('?')[0];
  if (rest.includes('/')) return null;          // a subfolder (e.g. beta/) has its own worker
  return rest === '' ? 'index.html' : rest;
}

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const name = local(req.url);
  if (name === null || (req.mode !== 'navigate' && !FILES.includes(name))) return;
  const key = SCOPE + (req.mode === 'navigate' ? 'index.html' : name);
  event.respondWith(caches.open(CACHE).then((cache) => cache.match(key).then((hit) => {
    if (hit) return hit;
    return fetch(req).then((r) => {
      if (r.ok && FILES.includes(name)) cache.put(key, r.clone());
      return r;
    });
  })));
});
