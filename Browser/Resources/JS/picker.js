// Obert — "Hide an Element…": tap something on the page to hide it on this site from now on.
// Runs in Obert's isolated world (main frame). Started from the app with ObertPicker.start().
(() => {
  if (globalThis.ObertPicker) return;

  const send = msg => {
    try { return window.webkit.messageHandlers.obert.postMessage(msg); } catch { return Promise.resolve(null); }
  };
  const esc = s => (window.CSS && CSS.escape) ? CSS.escape(s) : s.replace(/[^a-zA-Z0-9_-]/g, c => '\\' + c);
  const DYNAMIC = /\d{3,}|^(is-|has-|js-)|active|open|show|visible|hidden|hover|focus|selected|animat|fade|ng-|css-[a-z0-9]{5,}|^sc-|^_/i;

  let ui = null, target = null, history = [], box = null, bar = null;

  // Prefer the whole pop-up: the nearest fixed / sticky ancestor if there is one.
  function suggest(el) {
    let n = el, depth = 0;
    while (n && n !== document.body && depth++ < 14) {
      const pos = getComputedStyle(n).position;
      if (pos === 'fixed' || pos === 'sticky') return n;
      n = n.parentElement;
    }
    return el;
  }

  function matchesOnly(sel, el) {
    try {
      const all = document.querySelectorAll(sel);
      return all.length >= 1 && all.length <= 3 && [...all].includes(el);
    } catch { return false; }
  }

  function piece(el) {
    const tag = el.tagName.toLowerCase();
    const classes = [...el.classList].filter(c => c.length < 40 && !DYNAMIC.test(c)).slice(0, 3);
    return tag + classes.map(c => '.' + esc(c)).join('');
  }

  // A short, stable CSS selector for the element.
  function selectorFor(el, depth = 0) {
    if (el.id && !DYNAMIC.test(el.id) && matchesOnly('#' + esc(el.id), el)) return '#' + esc(el.id);
    const p = piece(el);
    if (p.includes('.') && matchesOnly(p, el)) return p;
    for (const a of ['data-testid', 'data-module', 'data-component', 'data-name', 'data-type', 'aria-label', 'role']) {
      const v = el.getAttribute(a);
      if (v && v.length < 60 && !/\d{4,}/.test(v)) {
        const s = `${el.tagName.toLowerCase()}[${a}="${v.replace(/"/g, '\\"')}"]`;
        if (matchesOnly(s, el)) return s;
      }
    }
    const parent = el.parentElement;
    if (!parent || parent === document.body || parent === document.documentElement || depth > 6) return p;
    const same = [...parent.children].filter(c => c.tagName === el.tagName);
    const nth = same.length > 1 ? `:nth-of-type(${same.indexOf(el) + 1})` : '';
    return `${selectorFor(parent, depth + 1)} > ${p}${nth}`;
  }

  function place() {
    if (!target || !box) return;
    const r = target.getBoundingClientRect();
    Object.assign(box.style, { left: `${r.left}px`, top: `${r.top}px`, width: `${r.width}px`, height: `${r.height}px`, display: 'block' });
    bar.querySelector('.what').textContent = `${target.tagName.toLowerCase()} · ${Math.round(r.width)}×${Math.round(r.height)}`;
    bar.querySelector('.actions').style.display = 'flex';
    bar.querySelector('.hint').style.display = 'none';
  }

  // iOS only sends "click" for elements it considers clickable, so taps are read from the touch
  // events themselves (a tap = a touch that didn't move); scrolling keeps working.
  let touchStart = null, lastTouchPick = 0;
  function pick(x, y) {
    const el = document.elementFromPoint(x, y);
    if (!el || el === document.documentElement || el === document.body || (ui && ui.contains(el))) return;
    history = [];
    target = suggest(el);
    place();
  }
  function onTouchStart(e) {
    if (ui && e.composedPath().includes(ui)) return;
    const t = e.touches[0];
    touchStart = t ? { x: t.clientX, y: t.clientY, at: Date.now() } : null;
  }
  function onTouchEnd(e) {
    if (ui && e.composedPath().includes(ui)) return;
    const t = e.changedTouches[0];
    if (!touchStart || !t) return;
    const moved = Math.hypot(t.clientX - touchStart.x, t.clientY - touchStart.y);
    touchStart = null;
    if (moved > 10) return;              // that was a scroll
    e.preventDefault();                  // no click → links and buttons don't fire
    e.stopPropagation();
    lastTouchPick = Date.now();
    pick(t.clientX, t.clientY);
  }
  // mouse / pointer devices, and swallowing any click that still gets through
  function onClick(e) {
    if (ui && e.composedPath().includes(ui)) return;
    e.preventDefault();
    e.stopPropagation();
    e.stopImmediatePropagation();
    // trackpad / mouse clicks pick too; a click right after a handled tap is the same tap
    if (e.type === 'click' && Date.now() - lastTouchPick > 800) pick(e.clientX, e.clientY);
  }
  function stop() {
    document.removeEventListener('touchstart', onTouchStart, true);
    document.removeEventListener('touchend', onTouchEnd, true);
    ['click', 'mousedown', 'mouseup'].forEach(t => document.removeEventListener(t, onClick, true));
    const cur = document.getElementById('obert-picker-cursor'); if (cur) cur.remove();
    window.removeEventListener('scroll', place, true);
    if (ui) ui.remove();
    ui = box = bar = target = null;
    history = [];
  }

  function hideTarget() {
    if (!target) return;
    const sel = selectorFor(target);
    const style = document.getElementById('obert-hidden') || (() => {
      const s = document.createElement('style'); s.id = 'obert-hidden';
      (document.head || document.documentElement).appendChild(s); return s;
    })();
    style.textContent += `\n${sel}{display:none!important}`;
    // a hidden overlay often leaves the page unscrollable
    for (const n of [document.documentElement, document.body]) {
      if (n && getComputedStyle(n).overflow === 'hidden' && n.style.getPropertyPriority('overflow') !== 'important') {
        n.style.setProperty('overflow', 'auto', 'important');
      }
    }
    send({ type: 'SAVE_HIDDEN', selector: sel });
    stop();
  }

  function start() {
    if (ui) return;
    ui = document.createElement('div');
    ui.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483647;pointer-events:none;';
    const root = ui.attachShadow({ mode: 'open' });
    root.innerHTML = `
      <style>
        .box{position:fixed;display:none;outline:3px solid #ff922b;background:rgba(255,146,43,.22);border-radius:4px;pointer-events:none;transition:all .12s}
        .bar{position:fixed;left:10px;right:10px;top:calc(env(safe-area-inset-top) + 10px);pointer-events:auto;background:rgba(31,42,68,.97);color:#fff;
             border-radius:16px;padding:12px 14px;font:14px -apple-system,system-ui,sans-serif;box-shadow:0 10px 30px rgba(0,0,0,.3)}
        .row{display:flex;align-items:center;gap:8px}
        .what{flex:1;opacity:.75;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
        .hint{flex:1}
        button{font:600 14px -apple-system,system-ui,sans-serif;border:0;border-radius:10px;height:34px;padding:0 12px;background:rgba(255,255,255,.14);color:#fff}
        button.go{background:#ff922b;color:#1f2a44}
        .actions{display:none;gap:8px;margin-top:10px}
        .actions button{flex:1}
      </style>
      <div class="box"></div>
      <div class="bar">
        <div class="row"><span class="hint">Tap what you want to hide on this site</span><span class="what"></span><button class="cancel">Cancel</button></div>
        <div class="actions"><button class="smaller">Smaller</button><button class="larger">Larger</button><button class="go hide">Hide</button></div>
      </div>`;
    box = root.querySelector('.box');
    bar = root.querySelector('.bar');
    root.querySelector('.cancel').onclick = stop;
    root.querySelector('.hide').onclick = hideTarget;
    root.querySelector('.larger').onclick = () => {
      const p = target && target.parentElement;
      if (p && p !== document.body && p !== document.documentElement) { history.push(target); target = p; place(); }
    };
    root.querySelector('.smaller').onclick = () => {
      if (history.length) { target = history.pop(); place(); }
    };
    document.documentElement.appendChild(ui);
    document.addEventListener('touchstart', onTouchStart, { capture: true, passive: true });
    document.addEventListener('touchend', onTouchEnd, { capture: true, passive: false });
    ['click', 'mousedown', 'mouseup'].forEach(t => document.addEventListener(t, onClick, { capture: true, passive: false }));
    // makes every element "clickable" for iOS while picking
    const cur = document.createElement('style'); cur.id = 'obert-picker-cursor';
    cur.textContent = 'body *{cursor:pointer!important}';
    (document.head || document.documentElement).appendChild(cur);
    window.addEventListener('scroll', place, true);
  }

  globalThis.ObertPicker = { start, stop, selectorFor, suggest };
})();
