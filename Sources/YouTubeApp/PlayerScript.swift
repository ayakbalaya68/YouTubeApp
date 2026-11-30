/// Injected at document start: the page always reports itself as visible, so YouTube does not
/// pause or throttle playback when the window is hidden, the lid closes or the display sleeps.
let alwaysVisibleScript = #"""
(() => {
  const def = (obj, name, value) => {
    try { Object.defineProperty(obj, name, { configurable: true, get: () => value }); } catch (_) {}
  };
  def(Document.prototype, 'hidden', false);
  def(Document.prototype, 'webkitHidden', false);
  def(Document.prototype, 'visibilityState', 'visible');
  def(Document.prototype, 'webkitVisibilityState', 'visible');
  for (const type of ['visibilitychange', 'webkitvisibilitychange']) {
    window.addEventListener(type, (e) => e.stopImmediatePropagation(), true);
    document.addEventListener(type, (e) => e.stopImmediatePropagation(), true);
  }
})();
"""#

/// Injected at document start: opens connections to YouTube's image and script hosts before the
/// page asks for them, so thumbnails and avatars appear sooner.
let preconnectScript = #"""
(() => {
  const head = document.head || document.documentElement;
  for (const host of ['https://i.ytimg.com', 'https://yt3.ggpht.com', 'https://www.gstatic.com',
                      'https://fonts.gstatic.com']) {
    const l = document.createElement('link');
    l.rel = 'preconnect'; l.href = host; l.crossOrigin = '';
    head.appendChild(l);
  }
})();
"""#

/// Injected into youtube.com: adds a TV button to the player and turns the AirPlay button
/// into a small menu (AirPlay / TV code pairing for TizenTube). Talks to the app via
/// `window.webkit.messageHandlers.tv`.
let playerScript = #"""
(() => {
  if (window.__ytTVInstalled) return;
  window.__ytTVInstalled = true;
  const post = (type) => { try { window.webkit.messageHandlers.tv.postMessage({ type }); } catch (_) {} };
  const AIRPLAY = '.ytp-airplay-button, .ytp-remote-button,button[aria-label*="AirPlay" i], button[title*="AirPlay" i], button[data-tooltip-title*="AirPlay" i]';
  const TV_SVG = '<svg viewBox="0 0 24 24" width="100%" height="100%" fill="none" stroke="#fff" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="4" y="6" width="16" height="10.5" rx="1.5"/><path d="M9 19.5h6"/><path d="M10.5 9.5l3.5 1.75-3.5 1.75z" fill="#fff" stroke="none"/></svg>';

  const style = document.createElement('style');
  style.textContent = `
    .yt-tv-cast { display:inline-flex !important; align-items:center; justify-content:center; padding:0 10px !important; }
    .yt-tv-cast svg { width:26px; height:26px; }
    .yt-tv-menu { position:fixed; z-index:2147483647; min-width:240px; background:rgba(28,28,28,.96);
      border-radius:12px; padding:6px 0; box-shadow:0 8px 30px rgba(0,0,0,.45);
      font:14px -apple-system, "SF Pro Text", sans-serif; color:#fff; }
    .yt-tv-menu button { display:flex; gap:10px; align-items:center; width:100%; background:none; border:0;
      color:inherit; font:inherit; text-align:left; padding:10px 16px; cursor:pointer; }
    .yt-tv-menu button:hover { background:rgba(255,255,255,.12); }
    .yt-tv-menu .sub { opacity:.6; font-size:12px; }`;
  (document.head || document.documentElement).appendChild(style);

  let menu = null;
  const closeMenu = () => { menu?.remove(); menu = null; };

  function showMenu(anchor) {
    closeMenu();
    menu = document.createElement('div');
    menu.className = 'yt-tv-menu';
    const item = (icon, title, sub, fn) => {
      const b = document.createElement('button');
      b.innerHTML = `<span style="font-size:18px">${icon}</span><span><div>${title}</div>${sub ? `<div class="sub">${sub}</div>` : ''}</span>`;
      b.addEventListener('click', (e) => { e.stopPropagation(); closeMenu(); fn(); });
      menu.appendChild(b);
    };
    item('📺', 'TizenTube’da oynat', 'TV kodu ile bağlı TV’ye gönder', () => post('cast'));
    item('🔢', 'TV kodu ile bağlan…', 'TizenTube → Ayarlar → TV kodu ile bağla', () => post('pair'));
    item('', 'AirPlay', 'Apple TV / AirPlay destekli TV', () => {
      // Runs inside the click, so WebKit accepts it as a user gesture.
      const v = document.querySelector('video');
      if (v && v.webkitShowPlaybackTargetPicker) v.webkitShowPlaybackTargetPicker();
    });
    document.body.appendChild(menu);
    const r = anchor.getBoundingClientRect();
    const w = menu.offsetWidth, h = menu.offsetHeight;
    menu.style.left = Math.max(8, Math.min(r.right - w, innerWidth - w - 8)) + 'px';
    menu.style.top = (r.top - h - 8 > 8 ? r.top - h - 8 : r.bottom + 8) + 'px';
  }

  // Intercept the AirPlay button and show our menu instead.
  document.addEventListener('click', (e) => {
    if (menu && !menu.contains(e.target)) closeMenu();
    const b = e.target.closest && e.target.closest(AIRPLAY);
    if (!b) return;
    e.preventDefault(); e.stopImmediatePropagation();
    showMenu(b);
  }, true);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') closeMenu(); }, true);

  // Add a TV button to the player's right-hand controls.
  function addButton() {
    document.querySelectorAll('.ytp-right-controls').forEach((bar) => {
      if (bar.querySelector('.yt-tv-cast')) return;
      const btn = document.createElement('button');
      btn.className = 'ytp-button yt-tv-cast';
      btn.title = 'TV’de oynat (TizenTube / AirPlay)';
      btn.setAttribute('aria-label', btn.title);
      btn.innerHTML = TV_SVG;
      btn.addEventListener('click', (e) => { e.preventDefault(); e.stopPropagation(); showMenu(btn); }, true);
      bar.insertBefore(btn, bar.firstChild);
    });
  }
  setInterval(addButton, 1500);
  addButton();
})();
"""#

/// Injected into youtube.com: reports the playing video's title and state to the app so it can
/// publish it to the system "Now Playing" (Control Center, media keys, HomePod / AirPlay).
let nowPlayingScript = #"""
(() => {
  if (window.__ytNPInstalled) return;
  window.__ytNPInstalled = true;
  const post = (o) => { try { window.webkit.messageHandlers.tv.postMessage(o); } catch (_) {} };

  function report() {
    const v = document.querySelector('video');
    if (!v || isNaN(v.duration) || v.duration <= 0) return;
    const title = (document.title || 'YouTube').replace(/\s*-\s*YouTube\s*$/, '').trim();
    post({
      type: 'np',
      title: title || 'YouTube',
      playing: !v.paused && !v.ended,
      time: v.currentTime || 0,
      duration: v.duration || 0,
    });
  }

  setInterval(report, 1000);
  for (const ev of ['play', 'pause', 'ended', 'seeked', 'loadedmetadata']) {
    document.addEventListener(ev, report, true);
  }
})();
"""#

/// Injected into youtube.com: remembers each video's playback position and resumes it when you
/// open that video again — after pressing the Back button, or later from the History page or a
/// thumbnail. Positions are kept in localStorage so they survive app restarts. YouTube otherwise
/// restarts the video from the beginning on in-app back navigation.
let resumePositionScript = #"""
(() => {
  if (window.__ytResumeInstalled) return;
  window.__ytResumeInstalled = true;

  const KEY = '__ytResumePositions';
  const MAX = 300; // cap how many videos we remember

  const load = () => { try { return JSON.parse(localStorage.getItem(KEY)) || {}; } catch (_) { return {}; } };
  const store = (o) => { try { localStorage.setItem(KEY, JSON.stringify(o)); } catch (_) {} };

  function videoId() {
    try {
      const u = new URL(location.href);
      if (u.pathname === '/watch') return u.searchParams.get('v');
      const m = u.pathname.match(/\/shorts\/([^/?#]+)/);
      if (m) return m[1];
    } catch (_) {}
    return null;
  }

  // An ad is playing, not the real video: don't record or restore against it.
  function adShowing() {
    const p = document.querySelector('.html5-video-player');
    return !!(p && (p.classList.contains('ad-showing') || p.classList.contains('ad-interrupting')));
  }

  let lastId = null;
  let doneFor = null;     // video id whose resume has been resolved
  let pendingSince = 0;   // when the current video id first appeared
  let lastSaved = -1;     // throttle writes

  setInterval(() => {
    const v = document.querySelector('video');
    const id = videoId();
    if (!v || !id || adShowing()) return;

    if (id !== lastId) { lastId = id; doneFor = null; pendingSince = Date.now(); lastSaved = -1; }

    // Resolve the resume FIRST. On a fresh page load YouTube can snap currentTime back to 0
    // while the player initialises, so we re-apply the saved position every tick for a short
    // window until it sticks. We must not save during this time — otherwise playback from 0
    // would overwrite the saved spot before we ever reach it.
    if (doneFor !== id) {
      const t = load()[id];
      const withinWindow = Date.now() - pendingSince < 20000;
      if (!t || t <= 3) {
        doneFor = id;                                    // nothing worth restoring
      } else if (Math.abs(v.currentTime - t) <= 3) {
        doneFor = id;                                    // reached the saved spot
      } else if (v.currentTime < 12 && withinWindow && (!v.duration || t < v.duration - 5)) {
        try { v.currentTime = t; } catch (_) {}          // (re)apply; may be reset, retry next tick
        return;
      } else {
        doneFor = id;                                    // user scrubbed on, or window elapsed
      }
    }

    // Save only after the resume is resolved, so a pending position is never clobbered.
    if (doneFor === id && v.currentTime > 3 && (!v.duration || v.currentTime < v.duration - 5)) {
      const now = Math.floor(v.currentTime);
      if (now !== lastSaved) {
        lastSaved = now;
        const o = load();
        if (!(id in o) && Object.keys(o).length >= MAX) delete o[Object.keys(o)[0]];
        o[id] = now;
        store(o);
      }
    }
  }, 700);
})();
"""#
