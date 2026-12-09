/* Arrow Bloom web app helper (installed by tools/pwa/prepare.py).
 *
 * - Registers the offline service worker (index.service.worker.js).
 * - Finds new builds: checks on start, every 15 minutes and when the tab comes
 *   back. A new build downloads in the background; the game shows an
 *   "Update" bar and calls ArrowPWA.applyUpdate(). A build that finished
 *   downloading while the game was closed is applied on the next start,
 *   before the game loads.
 * - "Add to Home screen": keeps Chrome's install prompt for an in-game button,
 *   and tells iPhone players how to do it from Safari's Share menu.
 * - A plain HTML text box for feedback notes, so phone keyboards, paste,
 *   emoji and Arabic work the same as on any web page.
 * - Reminders (P.reminders): the plan from game/scripts/reminders.gd, shown
 *   by the service worker.
 * The game reads everything through JavaScriptBridge (game/scripts/tester.gd).
 */
(function () {
  var P = window.ArrowPWA = {
    channel: '__CHANNEL__',         // "stable" or "beta", set by tools/pwa/site.py
    build: '__BUILD__',             // short git commit, set by tools/pwa/prepare.py
    canInstall: false,
    installed: false,
    updateReady: false,
    swActive: false,
    text: null,                     // feedback text box result: null = open, string = done
    textOpen: false,
  };
  if (P.channel.indexOf('__') === 0) P.channel = 'dev';
  if (P.build.indexOf('__') === 0) P.build = 'local';

  var ua = navigator.userAgent || '';
  P.isIOS = /iPad|iPhone|iPod/.test(ua) || (navigator.platform === 'MacIntel' && navigator.maxTouchPoints > 1);
  P.isStandalone = function () {
    return (window.matchMedia && window.matchMedia('(display-mode: standalone)').matches) || navigator.standalone === true;
  };
  P.installed = P.isStandalone();

  // ------------------------------------------------------------ install
  var deferred = null;
  window.addEventListener('beforeinstallprompt', function (e) {
    e.preventDefault();
    deferred = e;
    P.canInstall = true;
  });
  window.addEventListener('appinstalled', function () {
    deferred = null;
    P.canInstall = false;
    P.installed = true;
  });
  P.install = function () {
    if (!deferred) return false;
    deferred.prompt();
    deferred.userChoice.then(function () { deferred = null; P.canInstall = false; });
    return true;
  };

  // ------------------------------------------------------------ updates
  var reg = null;
  var reloading = false;
  function markWaiting(r) {
    if (r && r.waiting && navigator.serviceWorker.controller) P.updateReady = true;
  }
  P.applyUpdate = function () {
    if (reg && reg.waiting) {
      reg.waiting.postMessage('skipWaiting');
      // If the worker can't take over (rare), reload anyway after a moment.
      setTimeout(function () { if (!reloading) location.reload(); }, 4000);
    } else {
      location.reload();
    }
  };
  P.checkUpdate = function () {
    if (reg) reg.update().catch(function () {});
  };
  if ('serviceWorker' in navigator && location.protocol !== 'file:') {
    navigator.serviceWorker.addEventListener('controllerchange', function () {
      if (reloading || !P.hadController) return;
      reloading = true;
      location.reload();
    });
    P.hadController = !!navigator.serviceWorker.controller;
    navigator.serviceWorker.register('index.service.worker.js').then(function (r) {
      reg = r;
      P.swActive = !!r.active;
      // A build downloaded last time and the game hasn't started yet: switch now.
      if (r.waiting && navigator.serviceWorker.controller && !window.__abGameStarted) {
        P.applyUpdate();
        return;
      }
      markWaiting(r);
      r.addEventListener('updatefound', function () {
        var w = r.installing;
        if (!w) return;
        w.addEventListener('statechange', function () {
          if (w.state === 'installed') markWaiting(r);
          if (w.state === 'activated') P.swActive = true;
        });
      });
      setInterval(P.checkUpdate, 15 * 60 * 1000);
      document.addEventListener('visibilitychange', function () {
        if (document.visibilityState === 'visible') P.checkUpdate();
      });
    }).catch(function (err) { console.warn('Offline mode unavailable', err); });
  }

  // ------------------------------------------------------------ reminders
  // game/scripts/reminders.gd plans at most one reminder a day for the next
  // 3 days and hands the list over with R.set(json). It is kept in Cache
  // Storage, where the service worker reads it: on Periodic Background Sync
  // (Chrome, installed app) and, while a tab is open in the background, when
  // this page asks it to check every minute.
  var R = P.reminders = { plan: [], asked: '' };
  var RCACHE = 'arrow-bloom-reminders-' + P.channel;
  var RKEY = new URL('__reminders.json', location.href).href;
  R.supported = function () {
    return 'Notification' in window && 'serviceWorker' in navigator && location.protocol !== 'file:' && !!window.caches;
  };
  R.permission = function () { return R.supported() ? Notification.permission : 'unsupported'; };
  function registerSync() {
    navigator.serviceWorker.ready.then(function (r) {
      if (!r.periodicSync || !navigator.permissions) return;
      navigator.permissions.query({ name: 'periodic-background-sync' }).then(function (s) {
        if (s.state === 'granted') r.periodicSync.register('reminders', { minInterval: 6 * 3600 * 1000 }).catch(function () {});
      }).catch(function () {});
    }).catch(function () {});
  }
  R.request = function () {
    if (!R.supported()) return;
    var ask = function () {
      try {
        Notification.requestPermission().then(function (p) {
          R.asked = p;
          if (p === 'granted') registerSync();
        });
      } catch (e) { R.asked = 'error'; }
    };
    ask();
    // Some browsers only ask during a tap: try once more on the next tap.
    document.addEventListener('pointerup', function again() {
      document.removeEventListener('pointerup', again, true);
      if (Notification.permission === 'default') ask();
    }, true);
  };
  R.set = function (json) {
    if (!R.supported()) return;
    try { R.plan = JSON.parse(json); } catch (e) { R.plan = []; }
    caches.open(RCACHE).then(function (c) {
      return c.match(RKEY).then(function (old) { return old ? old.json() : {}; }).catch(function () { return {}; })
        .then(function (st) {
          st.plan = R.plan;
          st.shown = st.shown || [];
          return c.put(RKEY, new Response(JSON.stringify(st), { headers: { 'Content-Type': 'application/json' } }));
        });
    }).catch(function () {});
    if (Notification.permission === 'granted') registerSync();
  };
  setInterval(function () {
    if (!R.plan.length || document.visibilityState === 'visible' || !R.supported() || Notification.permission !== 'granted') return;
    var now = Date.now() / 1000;
    var due = R.plan.some(function (it) { return it.at <= now; });
    if (due && navigator.serviceWorker.controller) navigator.serviceWorker.controller.postMessage('reminders-check');
  }, 60 * 1000);

  // ------------------------------------------------------------ share / copy
  P.shared = 0;    // 0 = waiting, 1 = shared or copied, -1 = failed or cancelled
  P.share = function (title, text) {
    P.shared = 0;
    function copy() {
      var ok = function () { P.shared = 2; };
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(ok, function () { P.shared = -1; });
      } else {
        P.shared = -1;
      }
    }
    if (navigator.share) {
      navigator.share({ title: title, text: text }).then(function () { P.shared = 1; }, function (e) {
        // AbortError = the player closed the share sheet.
        if (e && e.name === 'AbortError') P.shared = -1; else copy();
      });
    } else {
      copy();
    }
  };

  // ------------------------------------------------------------ text box
  P.askText = function (title, placeholder, initial, done, cancel) {
    P.closeText();
    P.text = null;
    P.textOpen = true;
    var wrap = document.createElement('div');
    wrap.id = 'ab-textbox';
    wrap.style.cssText = 'position:fixed;inset:0;z-index:50;background:rgba(0,0,0,.55);display:flex;align-items:flex-start;justify-content:center;padding:6vh 16px;font-family:system-ui,sans-serif';
    var card = document.createElement('div');
    card.style.cssText = 'background:#fffaf2;color:#1d1b26;border-radius:18px;padding:18px;width:100%;max-width:520px;box-shadow:0 10px 40px rgba(0,0,0,.35)';
    var h = document.createElement('div');
    h.textContent = title;
    h.style.cssText = 'font-weight:800;font-size:20px;margin-bottom:10px';
    var ta = document.createElement('textarea');
    ta.dir = 'auto';
    ta.maxLength = 1000;
    ta.rows = 6;
    ta.placeholder = placeholder || '';
    ta.value = initial || '';
    ta.style.cssText = 'font-family:inherit;width:100%;box-sizing:border-box;font-size:17px;padding:12px;border-radius:12px;border:2px solid #e4dccf;background:#fff;color:#1d1b26;resize:vertical';
    var row = document.createElement('div');
    row.style.cssText = 'display:flex;gap:10px;margin-top:12px;justify-content:flex-end';
    function btn(label, bg, fg, cb) {
      var b = document.createElement('button');
      b.textContent = label;
      b.style.cssText = 'font-size:17px;font-weight:700;border:0;border-radius:12px;padding:12px 18px;background:' + bg + ';color:' + fg;
      b.onclick = cb;
      row.appendChild(b);
    }
    btn(cancel || 'Cancel', '#e9e3d8', '#1d1b26', function () { P.text = ''; P.closeText(); });
    btn(done || 'Done', '#FF7A3D', '#fff', function () { P.text = ta.value.trim() || ''; if (!P.text) P.text = ' '; P.closeText(); });
    card.appendChild(h); card.appendChild(ta); card.appendChild(row); wrap.appendChild(card);
    // Keep taps on the box away from the game canvas underneath.
    ['pointerdown', 'touchstart', 'mousedown', 'keydown', 'keyup'].forEach(function (t) {
      wrap.addEventListener(t, function (e) { e.stopPropagation(); }, true);
    });
    document.body.appendChild(wrap);
    setTimeout(function () { ta.focus(); }, 50);
  };
  P.closeText = function () {
    var w = document.getElementById('ab-textbox');
    if (w) w.remove();
    P.textOpen = false;
    var c = document.getElementById('canvas');
    if (c) c.focus();
  };

  // A small summary of the device for feedback.
  P.device = function () {
    var m = ua.match(/(Android [\d.]+|iPhone OS [\d_]+|CPU OS [\d_]+|Windows NT [\d.]+|Mac OS X [\d_]+|CrOS|Linux)/);
    var b = ua.match(/(Edg|OPR|SamsungBrowser|CriOS|FxiOS|Firefox|Chrome|Version)\/([\d]+)/);
    var browser = b ? (b[1] === 'Version' ? 'Safari' : b[1]) + ' ' + b[2] : 'browser';
    return (m ? m[1].replace(/_/g, '.') : navigator.platform) + ', ' + browser + ', ' + screen.width + 'x' + screen.height +
      (P.isStandalone() ? ', installed' : '') + ', ' + (navigator.language || '');
  };
})();
