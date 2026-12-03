// Paywall Reader — local unlock strategies + reader view.
// Recreates, inside your own browser, the parts of what archive.is does:
//   1. take the page's own HTML and drop the overlay / un-hide the hidden text
//   2. read the full text from the structured data the page ships (JSON-LD, Next.js, Arc/Fusion…)
//   3. re-fetch the page in a fresh, cookie-less session (resets metered counters)
//   4. reload with paywall scripts blocked and cookies stripped
//   5. show the result as a clean, script-free "snapshot" you can save as a standalone .html
(() => {
  if (globalThis.PWR) return;

  const MIN_CHARS = 800;

  const WALL_SELECTORS = [
    '#paywall', '.paywall', '[class*="paywall" i]', '[id*="paywall" i]', '[data-testid*="paywall" i]',
    '[class*="regwall" i]', '[id*="regwall" i]', '[class*="registration-wall" i]',
    '[class*="subscription-wall" i]', '[class*="subscriber-wall" i]', '[class*="premium-wall" i]',
    '[class*="metered-wall" i]', '[class*="piano-offer" i]', '.tp-modal', '.tp-backdrop', '.tp-container-inner',
    '#poool-widget', '[id^="poool" i]', '[class*="zephr" i]', '[id*="zephr" i]',
    '.lp-paywall', '[class*="laterpay" i]', '#gateway-content', '[class*="ev-paywall" i]',
    '[class*="article-locked" i]', '[class*="content-locked" i]', '[class*="locked-content" i]',
    '[class*="premium-content-overlay" i]', '[class*="subscribe-overlay" i]', '[class*="truncated-content" i]'
  ].join(',');
  // What paywalls say, in Catalan, Spanish, English, French, Italian, German, Portuguese.
  const WALL_TEXT = new RegExp([
    '(aquest|aquesta) (article|notícia|noticia|contingut|entrevista|reportatge) (és|es) (només |exclusiu |exclusivament )?per a (subscriptors|abonats|socis)',
    'contingut (exclusiu|reservat) (per a|per als|als) (subscriptors|abonats|socis)', 'ja ets (subscriptor|subscriptora|soci|sòcia|abonat)\\?',
    'subscriu-?t.? per (continuar|seguir) llegint', 'has esgotat (els|les) (articles|notícies)',
    '(este|esta) (art[ií]culo|noticia|contenido|entrevista|reportaje) es (solo |sólo |exclusiv[oa] )?para (suscriptores|abonados|socios)',
    'contenido (exclusivo|reservado) para (suscriptores|abonados|socios)', 'ya eres (suscriptor|suscriptora|socio|socia|abonado)\\?',
    'suscr[ií]bete para (seguir|continuar) leyendo', 'has (alcanzado|agotado) (el l[ií]mite|tus art[ií]culos)', 'solo para suscriptores',
    'this (article|story|content) is (only )?(available )?(exclusively )?for (paying )?subscribers', 'subscribers?[- ]only',
    'already a subscriber\\?', 'subscribe (now )?to (continue|keep) reading', "you('ve| have) (reached|used) (your|all your)",
    'r[ée]serv[ée] aux abonn[ée]s', 'd[ée]j[àa] abonn[ée]', 'riservato agli abbonati', 'sei gi[àa] abbonato',
    'nur f[üu]r abonnenten', 'bereits abonnent', 'exclusivo para assinantes', 'j[áa] [ée] assinante'
  ].join('|'), 'i');
  const NEGATIVE = /(no-?paywall|paywall-?free|without-?paywall|paywall-?off|unlocked|is-free|free-content)/i;

  const send = msg => chrome.runtime.sendMessage(msg).catch(() => null);
  const textLen = s => (s || '').replace(/\s+/g, ' ').trim().length;
  const safeMatches = (el, sel) => { try { return el.matches(sel); } catch { return false; } };
  const tagOf = el => `${el.id || ''} ${typeof el.className === 'string' ? el.className : ''}`;

  // ------------------------------------------------------------------ UI helpers
  let toastHost = null;
  function toast(text, { sticky = false, actions = [] } = {}) {
    if (!toastHost) {
      toastHost = document.createElement('div');
      toastHost.style.cssText = 'all:initial;position:fixed;z-index:2147483647;right:16px;bottom:16px;';
      toastHost.attachShadow({ mode: 'open' }).innerHTML = `
        <style>.t{font:13px/1.4 system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#1f2a44;color:#fff;border-radius:10px;
          padding:11px 14px;box-shadow:0 6px 24px rgba(0,0,0,.35);max-width:400px;display:flex;gap:10px;align-items:center}
          .m{flex:1} button{font:inherit;border:0;border-radius:6px;padding:6px 10px;cursor:pointer}
          .go{background:#ff922b;color:#1f2a44;font-weight:600} .x{background:transparent;color:#adb5bd}</style>
        <div class="t"><span class="m"></span><span class="a"></span></div>`;
      document.documentElement.appendChild(toastHost);
    }
    const root = toastHost.shadowRoot;
    root.querySelector('.m').textContent = text;
    const a = root.querySelector('.a'); a.textContent = '';
    for (const act of actions) {
      const b = document.createElement('button');
      b.className = act.primary ? 'go' : 'x';
      b.textContent = act.label;
      b.onclick = act.onClick;
      a.appendChild(b);
    }
    clearTimeout(toastHost._t);
    if (!sticky) toastHost._t = setTimeout(hideToast, 6000);
    return root;
  }
  function hideToast() { if (toastHost) { toastHost.remove(); toastHost = null; } }

  // ------------------------------------------------------------------ 1. in-place unlock
  function isVisible(el) {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) < 0.05) return false;
    const r = el.getBoundingClientRect();
    return r.width > 0 && r.height > 0;
  }

  function unlockInPlace() {
    const r = { overlay: 0, inline: 0, revealed: 0 };
    const article = mainArticle();
    const holdsArticle = el => !!article && (el === article || el.contains(article));
    // The pop-up that holds a paywall box: nearest fixed/sticky ancestor, or a modal/dialog container.
    const overlayRoot = el => {
      for (let n = el; n && n !== document.body && n !== document.documentElement; n = n.parentElement) {
        const pos = getComputedStyle(n).position;
        if (pos === 'fixed' || pos === 'sticky' || safeMatches(n, '.modal, [role="dialog"], [aria-modal="true"], dialog')) return n;
      }
      return null;
    };
    // a) paywall boxes. Pop-ups go whole (they sit on top of the text); in-page boxes mean "the text stops here".
    document.querySelectorAll(WALL_SELECTORS).forEach(el => {
      if (!el.isConnected || el === document.body || NEGATIVE.test(tagOf(el)) || holdsArticle(el)) return;
      const root = overlayRoot(el);
      if (root && !holdsArticle(root)) {
        if (isVisible(root)) r.overlay++;
        root.remove();
        return;
      }
      if (textLen(el.innerText) > 1500 && el.querySelectorAll('p').length > 3) return;
      if (isVisible(el)) r.inline++;
      el.remove();
    });
    // a2) walls found by what they say, whatever their class names
    for (const box of textWalls(holdsArticle)) {
      const root = overlayRoot(box);
      const target = root && !holdsArticle(root) ? root : box;
      if (isVisible(target)) { if (root) r.overlay++; else r.inline++; }
      target.remove();
    }
    // b) large fixed overlays / backdrops with a high z-index that don't hold the article
    const vw = innerWidth, vh = innerHeight;
    document.querySelectorAll('body *').forEach(el => {
      if (!el.isConnected || holdsArticle(el)) return;
      const cs = getComputedStyle(el);
      if (cs.position !== 'fixed' && cs.position !== 'sticky') return;
      const box = el.getBoundingClientRect();
      const z = parseInt(cs.zIndex, 10) || 0;
      if (box.width * box.height > vw * vh * 0.30 && z >= 10) { el.remove(); r.overlay++; }
    });
    document.querySelectorAll('.modal-backdrop, .tp-backdrop, [class*="paywall-backdrop" i]').forEach(el => el.remove());
    // c) scroll locks, blur, faded/truncated article boxes, hidden paragraphs
    for (const el of [document.documentElement, document.body]) {
      el.style.setProperty('overflow', 'auto', 'important');
      el.style.setProperty('position', 'static', 'important');
      el.style.setProperty('height', 'auto', 'important');
      [...el.classList].forEach(c => { if (/(no-?scroll|modal-open|ev-modals|locked|paywall|overflow-hidden)/i.test(c)) el.classList.remove(c); });
    }
    document.body.querySelectorAll('*').forEach(el => {
      const cs = getComputedStyle(el);
      if (cs.filter && cs.filter.includes('blur')) { el.style.setProperty('filter', 'none', 'important'); r.overlay++; }
      // frosted-glass or fading layers laid over the text
      const backdrop = cs.getPropertyValue('backdrop-filter') || cs.getPropertyValue('-webkit-backdrop-filter') || cs.backdropFilter || cs.webkitBackdropFilter || '';
      const layered = cs.position === 'absolute' || cs.position === 'fixed' || cs.position === 'sticky';
      if (layered && !holdsArticle(el) && textLen(el.textContent) < 40 && el.getBoundingClientRect().height > 80 &&
          (backdrop.includes('blur') || /gradient/.test(cs.backgroundImage))) { el.remove(); r.overlay++; return; }
      if (cs.color === 'rgba(0, 0, 0, 0)' && cs.textShadow && cs.textShadow !== 'none' && textLen(el.textContent) > 40) {
        el.style.setProperty('color', 'inherit', 'important'); el.style.setProperty('text-shadow', 'none', 'important'); r.revealed++;
      }
      if (cs.userSelect === 'none') el.style.setProperty('user-select', 'text', 'important');
      if (cs.maxHeight !== 'none' && cs.overflow === 'hidden' && el.querySelectorAll('p').length > 1) {
        el.style.setProperty('max-height', 'none', 'important'); el.style.setProperty('overflow', 'visible', 'important'); r.revealed++;
      }
      if (cs.webkitMaskImage && cs.webkitMaskImage !== 'none') el.style.setProperty('-webkit-mask-image', 'none', 'important');
      if ((el.tagName === 'P' || el.querySelector?.(':scope > p')) && cs.display === 'none' && textLen(el.textContent) > 60) {
        el.style.setProperty('display', 'block', 'important'); r.revealed++;
      }
    });
    return r;
  }

  // The box around a sentence like "Aquest article és per a subscriptors": the smallest ancestor
  // that also holds the subscribe / sign-in buttons, without being (or holding) the article.
  function textWalls(holdsArticle) {
    const found = new Set();
    for (const el of document.body.querySelectorAll('h1,h2,h3,h4,h5,h6,p,span,strong,div,a,button,section,aside')) {
      const own = el.textContent || '';
      if (own.length > 400 || !WALL_TEXT.test(own) || !isVisible(el)) continue;
      if (el.closest('nav, header, footer, [role="navigation"]')) continue;
      // a sentence inside the story itself ("…a subscribers-only service…") is not a wall
      const para = el.closest('p');
      if (para && textLen(para.textContent) > 200) continue;
      let box = el, n = el.parentElement;
      for (let d = 0; n && n !== document.body && d < 8; d++, n = n.parentElement) {
        if (holdsArticle(n) || textLen(n.textContent) > 3000 || n.querySelectorAll('p').length > 12) break;
        box = n;
        if (n.querySelectorAll('a[href], button').length >= 1 && textLen(n.textContent) > textLen(el.textContent) + 20) break;
      }
      if (!holdsArticle(box)) found.add(box);
    }
    // keep only the outermost boxes
    return [...found].filter(b => ![...found].some(o => o !== b && o.contains(b)));
  }

  // Is a wall still on screen? (used to never report "unlocked" while one is visible)
  function wallStillVisible() {
    const article = mainArticle();
    const holdsArticle = el => !!article && (el === article || el.contains(article));
    return textWalls(holdsArticle).some(isVisible);
  }

  // Sites often put the wall back after it's removed: keep cleaning for a while.
  let guard = null;
  function guardAfterUnlock(ms = 20000) {
    if (guard) guard.disconnect();
    let pending = false, runs = 0;
    guard = new MutationObserver(() => {
      if (pending || runs > 25) return;
      pending = true;
      setTimeout(() => {
        pending = false;
        if (readerHost) return;          // the reader is showing the text: leave the page alone
        runs++;
        try { unlockInPlace(); } catch { /* ignore */ }
      }, 700);
    });
    guard.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style'] });
    setTimeout(() => { if (guard) { guard.disconnect(); guard = null; } }, ms);
  }

  function mainArticle() {
    return document.querySelector('[itemprop="articleBody"], article, [class*="article-body" i], [class*="article__body" i], main');
  }

  // Length of the full text according to the page's own JSON-LD (articleBody), if it says.
  function declaredArticleLength(doc = document) {
    let best = 0;
    doc.querySelectorAll('script[type="application/ld+json"]').forEach(s => {
      try {
        const walk = o => {
          if (!o || typeof o !== 'object') return;
          if (Array.isArray(o)) return o.forEach(walk);
          if (typeof o.articleBody === 'string') best = Math.max(best, textLen(o.articleBody));
          Object.values(o).forEach(v => { if (v && typeof v === 'object') walk(v); });
        };
        walk(JSON.parse(s.textContent));
      } catch { /* ignore */ }
    });
    return best;
  }

  function visibleArticleLength() {
    const root = document.querySelector('article, [itemprop="articleBody"], main') || document.body;
    let n = 0;
    root.querySelectorAll('p').forEach(p => { if (isVisible(p)) n += textLen(p.innerText); });
    return n;
  }

  // ------------------------------------------------------------------ 2. extraction
  function prepDoc(doc, baseUrl) {
    if (!doc.head.querySelector('base')) { const b = doc.createElement('base'); b.href = baseUrl; doc.head.prepend(b); }
    // drop short paywall boxes
    doc.querySelectorAll(WALL_SELECTORS).forEach(el => {
      if (NEGATIVE.test(tagOf(el))) return;
      if (textLen(el.textContent) < 1500) el.remove();
    });
    // un-hide hidden blocks that contain real paragraphs
    doc.querySelectorAll('[hidden], [aria-hidden="true"], [style*="none" i], [style*="hidden" i]').forEach(el => {
      if (textLen(el.textContent) < 120 || !el.querySelector('p') && el.tagName !== 'P') return;
      el.removeAttribute('hidden'); el.removeAttribute('aria-hidden');
      if (el.style) { el.style.removeProperty('display'); el.style.removeProperty('visibility'); }
    });
    // lazy images
    doc.querySelectorAll('img').forEach(img => {
      const lazy = img.getAttribute('data-src') || img.getAttribute('data-lazy-src') || img.getAttribute('data-original');
      if (lazy && (!img.getAttribute('src') || img.getAttribute('src').startsWith('data:'))) img.setAttribute('src', lazy);
    });
    return doc;
  }

  function readabilityCandidate(doc, baseUrl, source) {
    try {
      const clone = prepDoc(doc.cloneNode(true), baseUrl);
      const art = new Readability(clone, { charThreshold: 300 }).parse();
      if (!art || !art.content) return null;
      return { source, title: art.title, byline: art.byline, siteName: art.siteName, published: art.publishedTime,
               html: art.content, length: textLen(art.textContent) };
    } catch (e) { return null; }
  }

  // Pull a balanced JSON object out of inline JS like `Fusion.globalContent = {...};`
  function jsonAt(text, start) {
    const i = text.indexOf('{', start);
    if (i < 0 || i - start > 5) return null;
    let depth = 0, inStr = false, esc = false;
    for (let j = i; j < text.length && j - i < 6e6; j++) {
      const c = text[j];
      if (inStr) { if (esc) esc = false; else if (c === '\\') esc = true; else if (c === '"') inStr = false; continue; }
      if (c === '"') inStr = true;
      else if (c === '{') depth++;
      else if (c === '}' && --depth === 0) { try { return JSON.parse(text.slice(i, j + 1)); } catch { return null; } }
    }
    return null;
  }

  function structuredCandidates(doc, source) {
    const blobs = [];
    doc.querySelectorAll('script[type="application/ld+json"], script[type="application/json"]').forEach(s => {
      try { blobs.push(JSON.parse(s.textContent)); } catch { /* skip */ }
    });
    const ASSIGN = /(Fusion\.globalContent|window\.__INITIAL_STATE__|window\.__PRELOADED_STATE__|window\.__APOLLO_STATE__|window\.__NUXT__|window\.__DATA__)\s*=\s*/g;
    doc.querySelectorAll('script:not([src])').forEach(s => {
      const t = s.textContent; if (t.length < 200) return;
      let m; ASSIGN.lastIndex = 0;
      while ((m = ASSIGN.exec(t))) { const o = jsonAt(t, m.index + m[0].length); if (o) blobs.push(o); }
    });

    let headline = '';
    const found = [];
    const seen = new WeakSet();
    const BODY_KEY = /^(articleBody|articlebody|body|bodyHtml|body_html|content|contentHtml|text|html|articleText|fullText|story)$/;

    const walk = (o, depth) => {
      if (!o || typeof o !== 'object' || depth > 14 || seen.has(o)) return;
      seen.add(o);
      if (Array.isArray(o)) {
        // Arc Publishing / Fusion: content_elements = [{type:'text', content:'<p>…'}…]
        if (o.length > 2 && o.filter(x => x && typeof x === 'object' && x.type === 'text' && typeof x.content === 'string').length > 2) {
          const html = o.map(x => {
            if (!x || typeof x !== 'object') return '';
            if (x.type === 'text') return `<p>${x.content}</p>`;
            if (x.type === 'header') return `<h${x.level || 2}>${x.content}</h${x.level || 2}>`;
            if (x.type === 'image' && x.url) return `<figure><img src="${x.url}"><figcaption>${x.caption || ''}</figcaption></figure>`;
            if (x.type === 'list' && Array.isArray(x.items)) return '<ul>' + x.items.map(i => `<li>${i.content || ''}</li>`).join('') + '</ul>';
            return '';
          }).join('\n');
          found.push(html);
        }
        o.forEach(x => walk(x, depth + 1));
        return;
      }
      for (const [k, v] of Object.entries(o)) {
        if (!headline && /^(headline|title)$/i.test(k) && typeof v === 'string' && v.length < 300) headline = v;
        if (typeof v === 'string' && BODY_KEY.test(k) && v.length > 400 && v.split(/\s+/).length > 60) found.push(v);
        else if (v && typeof v === 'object') walk(v, depth + 1);
      }
    };
    blobs.forEach(b => walk(b, 0));

    return found.map(s => {
      const html = /<(p|div|br|h\d)[\s>/]/i.test(s) ? s : s.split(/\n+/).map(x => x.trim()).filter(Boolean).map(x => `<p>${escapeHtml(x)}</p>`).join('\n');
      const tmp = new DOMParser().parseFromString(`<body>${html}</body>`, 'text/html');
      return { source, title: headline || doc.title, html, length: textLen(tmp.body.textContent) };
    });
  }

  const escapeHtml = s => s.replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));

  function sanitize(html, baseUrl) {
    const d = new DOMParser().parseFromString(`<body>${html}</body>`, 'text/html');
    d.querySelectorAll('script,style,iframe,frame,object,embed,form,input,button,select,textarea,link,meta,noscript,base,template')
      .forEach(e => e.remove());
    d.body.querySelectorAll('*').forEach(el => {
      for (const a of [...el.attributes]) {
        const n = a.name.toLowerCase();
        if (n.startsWith('on') || n === 'style' || n === 'class' || n === 'id' || n === 'srcset' || n === 'sizes') { el.removeAttribute(a.name); continue; }
        if (['href', 'src', 'poster', 'xlink:href', 'action', 'formaction', 'background'].includes(n)) {
          if (/^\s*(javascript|vbscript|data:(?!image\/))/i.test(a.value)) { el.removeAttribute(a.name); continue; }
          try { el.setAttribute(a.name, new URL(a.value, baseUrl).href); } catch { el.removeAttribute(a.name); }
        }
      }
      if (el.tagName === 'A') { el.setAttribute('target', '_blank'); el.setAttribute('rel', 'noopener noreferrer'); }
      if (el.tagName === 'IMG') el.setAttribute('loading', 'lazy');
    });
    return d.body.innerHTML;
  }

  // ------------------------------------------------------------------ 3. clean (cookie-less) fetch
  async function cleanFetchDoc(url) {
    const r = await send({ type: 'CLEAN_FETCH', url });
    if (!r || !r.ok || !r.html) return null;
    const doc = new DOMParser().parseFromString(r.html, 'text/html');
    return { doc, url: r.url || url };
  }

  // ------------------------------------------------------------------ reader view
  let readerPrefs = { theme: 'auto', font: 'serif', size: 19, width: 'normal' };
  const READER_CSS = `
    .wrap{--bg:#fbfaf7;--fg:#1d1d1f;--muted:#6c757d;--link:#1c5dbf;--rule:#d9d4c7;--font:'Iowan Old Style','Palatino',Georgia,serif;--w:680px;
          position:fixed;inset:0;overflow:auto;-webkit-overflow-scrolling:touch;background:var(--bg);color:var(--fg);
          font-family:var(--font);font-size:var(--size,19px);line-height:1.65;-webkit-text-size-adjust:100%}
    .wrap.f-sans{--font:-apple-system,system-ui,'Helvetica Neue',Arial,sans-serif}
    .wrap.f-rounded{--font:ui-rounded,'SF Pro Rounded',-apple-system,system-ui,sans-serif}
    .wrap.w-narrow{--w:560px} .wrap.w-wide{--w:880px}
    .wrap.t-light{--bg:#fff;--fg:#1d1d1f;--muted:#6e6e73;--link:#0a66c2;--rule:#e5e5ea}
    .wrap.t-sepia{--bg:#f6efe2;--fg:#4a3b2a;--muted:#8a7560;--link:#a0522d;--rule:#dccbb0}
    .wrap.t-dark{--bg:#1c1c1e;--fg:#e5e5ea;--muted:#a1a1aa;--link:#7cc4ff;--rule:#3a3a3c}
    .wrap.t-black{--bg:#000;--fg:#d1d1d6;--muted:#8e8e93;--link:#7cc4ff;--rule:#2c2c2e}
    @media (prefers-color-scheme: dark){.wrap.t-auto{--bg:#16181d;--fg:#e9ecef;--muted:#adb5bd;--link:#7cc4ff;--rule:#34373d}}
    article{max-width:var(--w);margin:0 auto;padding:28px 22px 140px}
    h1{font-size:1.7em;line-height:1.18;margin:0 0 .4em;letter-spacing:-.01em}
    h2,h3{line-height:1.25} .meta{font:14px -apple-system,system-ui,sans-serif;color:var(--muted);margin-bottom:2em}
    img,video,figure{max-width:100%;height:auto;border-radius:6px} figure{margin:1.6em 0} figcaption{font-size:.72em;color:var(--muted);line-height:1.4}
    a{color:var(--link)} blockquote{border-left:3px solid var(--rule);margin:1.2em 0;padding-left:1em;color:var(--muted)}
    pre{white-space:pre-wrap} table{border-collapse:collapse} td,th{border:1px solid var(--rule);padding:4px} hr{border:0;border-top:1px solid var(--rule)}`;

  const wrapClass = p => `wrap t-${p.theme} f-${p.font} w-${p.width}`;
  function applyPrefs(wrap, p = readerPrefs) {
    wrap.className = wrapClass(p);
    wrap.style.setProperty('--size', `${p.size}px`);
  }
  function loadPrefs() {
    return send({ type: 'GET_SETTINGS' }).then(s => { if (s && s.reader) readerPrefs = { ...readerPrefs, ...s.reader }; return readerPrefs; });
  }
  const ICON = {
    close: '<svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6L6 18"/></svg>',
    listen: '<svg viewBox="0 0 24 24"><path d="M4 15v-3a8 8 0 0 1 16 0v3"/><rect x="3" y="14" width="4" height="7" rx="1.5"/><rect x="17" y="14" width="4" height="7" rx="1.5"/></svg>',
    later: '<svg viewBox="0 0 24 24"><circle cx="6.5" cy="15" r="3.5"/><circle cx="17.5" cy="15" r="3.5"/><path d="M10 15h4M3 15l2-8h2M21 15l-2-8h-2"/></svg>',
    save: '<svg viewBox="0 0 24 24"><path d="M12 4v11M7 10l5 5 5-5M5 20h14"/></svg>'
  };

  let readerHost = null, savedOverflow = '', addedViewport = null;
  function openReader(c) {
    closeReader();
    const url = location.href;
    const content = sanitize(c.html, url);
    const labels = { page: 'this page', 'page-data': 'data in this page', clean: 'a cookie-less copy',
                     'clean-data': 'data in a cookie-less copy', reload: 'a clean reload' };
    readerHost = document.createElement('div');
    readerHost.style.cssText = 'all:initial;position:fixed;inset:0;z-index:2147483646;';
    const root = readerHost.attachShadow({ mode: 'open' });
    root.innerHTML = `
      <style>
        :host{all:initial}
        ${READER_CSS}
        .bar{position:sticky;top:0;display:flex;gap:6px;align-items:center;padding:8px 10px;background:rgba(31,42,68,.96);color:#fff;
             -webkit-backdrop-filter:blur(12px);backdrop-filter:blur(12px);font:13px -apple-system,system-ui,sans-serif;z-index:2}
        .bar .src{flex:1;min-width:0;opacity:.8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;font-size:12px}
        .bar button{font:600 15px -apple-system,system-ui,sans-serif;border:0;border-radius:9px;height:34px;min-width:34px;padding:0 8px;cursor:pointer;
                    background:rgba(255,255,255,.12);color:#fff;display:inline-flex;align-items:center;justify-content:center;gap:4px}
        .bar button.go{background:#ff922b;color:#1f2a44}
        .bar button.on{background:#ff922b;color:#1f2a44}
        .bar svg{width:19px;height:19px;fill:none;stroke:currentColor;stroke-width:2;stroke-linecap:round;stroke-linejoin:round}
        .panel{position:fixed;top:54px;right:10px;width:288px;max-width:calc(100vw - 20px);box-sizing:border-box;padding:14px;border-radius:16px;
               background:#fff;color:#1d1d1f;box-shadow:0 12px 40px rgba(0,0,0,.25);font:14px -apple-system,system-ui,sans-serif;z-index:3;display:none}
        .panel.open{display:block}
        .panel .row{display:flex;gap:8px;align-items:center;margin:0 0 12px} .panel .row:last-child{margin:0}
        .panel .seg{flex:1;display:flex;background:#f2f2f7;border-radius:10px;padding:2px}
        .panel .seg button{flex:1;border:0;background:transparent;border-radius:8px;height:32px;font:inherit;color:inherit;cursor:pointer}
        .panel .seg button.sel{background:#fff;box-shadow:0 1px 3px rgba(0,0,0,.15);font-weight:600}
        .panel .size{flex:1;text-align:center;font-weight:600}
        .panel .sw{width:38px;height:38px;border-radius:50%;border:1px solid rgba(0,0,0,.15);cursor:pointer;padding:0;position:relative}
        .panel .sw.sel{box-shadow:0 0 0 3px #ff922b}
        .panel .sw span{font:600 15px Georgia,serif}
        .f-serif-l{font-family:Georgia,serif} .f-sans-l{font-family:-apple-system,system-ui,sans-serif} .f-rounded-l{font-family:ui-rounded,-apple-system,sans-serif}
        @media (prefers-color-scheme: dark){.panel{background:#2c2c2e;color:#f2f2f7}.panel .seg{background:#1c1c1e}.panel .seg button.sel{background:#48484a}}
      </style>
      <div class="${wrapClass(readerPrefs)}" style="--size:${readerPrefs.size}px">
        <div class="bar">
          <button id="close" title="Show original">${ICON.close}</button>
          <span class="src"></span>
          <button id="aa" title="Text and theme">Aa</button>
          <button id="listen" title="Listen">${ICON.listen}</button>
          <button id="later" title="Read later">${ICON.later}</button>
          <button id="save" class="go" title="Save snapshot">${ICON.save}</button>
        </div>
        <div class="panel" id="panel">
          <div class="row"><button class="sw" id="smaller" style="background:transparent;border-radius:10px;width:52px">A−</button>
            <span class="size" id="sizeLabel"></span>
            <button class="sw" id="bigger" style="background:transparent;border-radius:10px;width:52px;font-size:19px">A+</button></div>
          <div class="row" id="themes" style="justify-content:space-between">
            <button class="sw" data-theme="auto" title="Match system" style="background:linear-gradient(135deg,#fbfaf7 50%,#16181d 50%)"></button>
            <button class="sw" data-theme="light" title="Light" style="background:#fff"></button>
            <button class="sw" data-theme="sepia" title="Sepia" style="background:#f6efe2"></button>
            <button class="sw" data-theme="dark" title="Dark" style="background:#1c1c1e"></button>
            <button class="sw" data-theme="black" title="Black" style="background:#000"></button>
          </div>
          <div class="row"><div class="seg" id="fonts">
            <button data-font="serif" class="f-serif-l">Serif</button><button data-font="sans" class="f-sans-l">Sans</button><button data-font="rounded" class="f-rounded-l">Rounded</button>
          </div></div>
          <div class="row"><div class="seg" id="widths">
            <button data-width="narrow">Narrow</button><button data-width="normal">Normal</button><button data-width="wide">Wide</button>
          </div></div>
        </div>
        <article><h1></h1><div class="meta"></div><div class="body">${content}</div></article>
      </div>`;
    root.querySelector('h1').textContent = c.title || document.title;
    root.querySelector('.meta').textContent = [c.byline, c.siteName || location.hostname, c.published && new Date(c.published).toLocaleDateString()].filter(Boolean).join(' · ');
    const words = Math.round(c.length / 5.5);
    root.querySelector('.src').textContent = `From ${labels[c.source] || c.source} · ${Math.max(1, Math.round(words / 220))} min read`;
    const wrap = root.querySelector('.wrap');
    const panel = root.getElementById('panel');

    const refresh = () => {
      applyPrefs(wrap);
      root.getElementById('sizeLabel').textContent = `${readerPrefs.size} pt`;
      root.querySelectorAll('[data-theme]').forEach(b => b.classList.toggle('sel', b.dataset.theme === readerPrefs.theme));
      root.querySelectorAll('[data-font]').forEach(b => b.classList.toggle('sel', b.dataset.font === readerPrefs.font));
      root.querySelectorAll('[data-width]').forEach(b => b.classList.toggle('sel', b.dataset.width === readerPrefs.width));
      root.getElementById('aa').classList.toggle('on', panel.classList.contains('open'));
    };
    const change = patch => {
      readerPrefs = { ...readerPrefs, ...patch };
      refresh();
      send({ type: 'SAVE_READER_PREFS', prefs: readerPrefs });
    };
    root.getElementById('aa').onclick = e => { e.stopPropagation(); panel.classList.toggle('open'); refresh(); };
    wrap.addEventListener('click', e => { if (!panel.contains(e.target) && e.target.id !== 'aa' && panel.classList.contains('open')) { panel.classList.remove('open'); refresh(); } });
    root.getElementById('smaller').onclick = () => change({ size: Math.max(13, readerPrefs.size - 1) });
    root.getElementById('bigger').onclick = () => change({ size: Math.min(32, readerPrefs.size + 1) });
    root.querySelectorAll('[data-theme]').forEach(b => { b.onclick = () => change({ theme: b.dataset.theme }); });
    root.querySelectorAll('[data-font]').forEach(b => { b.onclick = () => change({ font: b.dataset.font }); });
    root.querySelectorAll('[data-width]').forEach(b => { b.onclick = () => change({ width: b.dataset.width }); });
    root.getElementById('close').onclick = closeReader;
    root.getElementById('save').onclick = () => saveSnapshot(root, c);
    root.getElementById('listen').onclick = () => send({ type: 'LISTEN' });
    root.getElementById('later').onclick = () => {
      send({ type: 'READ_LATER' });
      const b = root.getElementById('later'); b.classList.add('on'); b.title = 'Added to Reading List';
    };
    refresh();
    loadPrefs().then(refresh);
    // Pages without a mobile viewport render at 980px wide on phones; give the reader a proper one.
    if (!document.querySelector('meta[name="viewport"]')) {
      addedViewport = document.createElement('meta');
      addedViewport.name = 'viewport';
      addedViewport.content = 'width=device-width, initial-scale=1';
      document.head.appendChild(addedViewport);
    }
    savedOverflow = document.documentElement.style.overflow;
    document.documentElement.style.setProperty('overflow', 'hidden', 'important');
    document.documentElement.appendChild(readerHost);
    PWR.lastCandidate = c;
  }
  function closeReader() {
    if (!readerHost) return;
    readerHost.remove(); readerHost = null;
    if (addedViewport) { addedViewport.remove(); addedViewport = null; }
    document.documentElement.style.overflow = savedOverflow;
  }

  // ------------------------------------------------------------------ listen / read later
  const BLOCKS = 'h1,h2,h3,h4,h5,h6,p,li,blockquote,figcaption,pre';
  function blockTexts(root) {
    const out = [];
    root.querySelectorAll(BLOCKS).forEach(el => {
      const anc = el.parentElement && el.parentElement.closest(BLOCKS);
      if (anc && root.contains(anc)) return;           // nested inside another block: read once
      const t = (el.textContent || '').replace(/\s+/g, ' ').trim();
      if (t.length > 1 && out[out.length - 1] !== t) out.push(t);
    });
    return out;
  }

  function bestLocalCandidate() {
    if (readerHost && PWR.lastCandidate) return PWR.lastCandidate;
    const cands = [];
    const pc = readabilityCandidate(document, location.href, 'page'); if (pc) cands.push(pc);
    cands.push(...structuredCandidates(document, 'page-data'));
    cands.sort((a, b) => b.length - a.length);
    return cands[0] || null;
  }

  // Text for "Listen to Page", split into paragraphs.
  function listenText() {
    const c = bestLocalCandidate();
    let paragraphs = [];
    if (c && c.html) paragraphs = blockTexts(new DOMParser().parseFromString(`<body>${c.html}</body>`, 'text/html').body);
    if (paragraphs.join(' ').length < 200) {
      const root = document.querySelector('article, [itemprop="articleBody"], main') || document.body;
      paragraphs = blockTexts(root);
      if (paragraphs.join(' ').length < 200) paragraphs = (document.body.innerText || '').split(/\n+/).map(x => x.trim()).filter(x => x.length > 1);
    }
    const title = ((c && c.title) || document.title || '').trim();
    if (title && paragraphs[0] !== title) paragraphs.unshift(title);
    return { title, lang: (document.documentElement.lang || '').trim(), paragraphs: paragraphs.slice(0, 600) };
  }

  // Context for the AI assistant: what the user is looking at.
  function aiContext(max = 24000) {
    const t = listenText();
    let text = t.paragraphs.join('\n\n');
    // Pages that aren't articles (job ads, shops, apps): fall back to everything visible.
    if (text.length < 600) {
      let all = '';
      try { all = (document.querySelector('main') || document.body).innerText || ''; } catch { /* ignore */ }
      all = all.replace(/[ \t]+\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
      if (all.length > text.length) text = all;
    }
    let selection = '';
    try { selection = String(window.getSelection() || ''); } catch { /* ignore */ }
    if (!selection && readerHost) {
      try { selection = String(readerHost.shadowRoot.getSelection ? readerHost.shadowRoot.getSelection() : ''); } catch { /* ignore */ }
    }
    return { title: t.title || document.title, url: location.href, lang: t.lang, selection: selection.slice(0, 4000),
             text: text.slice(0, max), truncated: text.length > max, characters: text.length,
             readerOpen: !!readerHost };
  }

  // Scrolls to a quoted passage and highlights it (page or open reader).
  function highlightText(q) {
    q = (q || '').replace(/\s+/g, ' ').trim();
    if (!q) return false;
    const root = (readerHost && readerHost.shadowRoot && readerHost.shadowRoot.querySelector('article')) || document.body;
    for (const needle of [q, q.slice(0, 80), q.slice(0, 40)]) {
      if (needle.length < 4) continue;
      const lower = needle.toLowerCase();
      const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
      while (walker.nextNode()) {
        const node = walker.currentNode;
        const start = node.nodeValue.replace(/\s/g, ' ').toLowerCase().indexOf(lower);
        if (start < 0) continue;
        const range = document.createRange();
        range.setStart(node, start);
        range.setEnd(node, Math.min(node.nodeValue.length, start + needle.length));
        const mark = document.createElement('mark');
        mark.style.cssText = 'background:#ffd43b;color:inherit;border-radius:3px;padding:0 2px;box-shadow:0 0 0 3px rgba(255,146,43,.35)';
        try { range.surroundContents(mark); } catch { continue; }
        mark.scrollIntoView({ behavior: 'smooth', block: 'center' });
        return true;
      }
    }
    return false;
  }

  // Clean, self-contained copy of the article for the Reading List (readable offline).
  async function readLaterSnapshot() {
    let c = bestLocalCandidate();
    if (!(readerHost && PWR.lastCandidate) && /^https?:/.test(location.href) && !document.querySelector('meta[name="obert-saved"]')) {
      // a paywalled page may not show the whole text: also try a fresh cookie-less copy
      try {
        const cf = await cleanFetchDoc(location.href);
        if (cf) {
          const more = [readabilityCandidate(cf.doc, cf.url, 'clean'), ...structuredCandidates(cf.doc, 'clean-data')].filter(Boolean);
          for (const m of more) if (!c || m.length > c.length * 1.15) c = m;
        }
      } catch { /* keep what we have */ }
    }
    if (!c || c.length < 250) return null;
    const d = new DOMParser().parseFromString(`<body>${sanitize(c.html, location.href)}</body>`, 'text/html');
    let budget = 6e6;
    for (const img of [...d.body.querySelectorAll('img')].slice(0, 14)) {
      if (!img.src || img.src.startsWith('data:') || budget <= 0) continue;
      const r = await send({ type: 'FETCH_DATAURL', url: img.src });
      if (r?.ok && r.dataUrl.length < budget) { img.src = r.dataUrl; budget -= r.dataUrl.length; }
    }
    const text = d.body.textContent.replace(/\s+/g, ' ').trim();
    const words = text ? text.split(' ').length : 0;
    const firstP = [...d.body.querySelectorAll('p')].map(p => p.textContent.replace(/\s+/g, ' ').trim()).find(t => t.length > 60) || text;
    const excerpt = firstP.length > 180 ? firstP.slice(0, 177).replace(/\s+\S*$/, '') + '…' : firstP;
    const title = (c.title || document.title || '').trim();
    const meta = [c.byline, c.siteName || location.hostname.replace(/^www\./, '')].filter(Boolean).join(' · ');
    const when = new Date();
    const p = readerPrefs;
    const html = `<!doctype html><html lang="${escapeHtml(document.documentElement.lang || '')}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="obert-saved" content="${when.toISOString()}">
<title>${escapeHtml(title)}</title><style>${READER_CSS}
body{margin:0} .wrap{position:static;min-height:100vh}
.saved{display:flex;gap:10px;align-items:center;max-width:var(--w);margin:0 auto;padding:12px 22px;border-bottom:1px solid var(--rule);
       font:13px -apple-system,system-ui,sans-serif;color:var(--muted)} .saved a{margin-left:auto;font-weight:600;text-decoration:none;white-space:nowrap}</style></head>
<body><div class="${wrapClass(p)}" style="--size:${p.size}px"><div class="saved"><span>Saved ${escapeHtml(when.toLocaleDateString())} · ${Math.max(1, Math.round(words / 220))} min read</span>
<a href="${escapeHtml(location.href)}">Live page →</a></div>
<article><h1>${escapeHtml(title)}</h1><div class="meta">${escapeHtml(meta)}</div>${d.body.innerHTML}</article></div></body></html>`;
    return { html, title, excerpt, words };
  }

  // Saved Reading List copies follow the current reader settings.
  if (document.querySelector('meta[name="obert-saved"]')) {
    loadPrefs().then(() => { const w = document.querySelector('.wrap'); if (w) applyPrefs(w); });
  }

  // Self-contained .html (images inlined as data: URLs) — your own local "archive" copy.
  async function saveSnapshot(root, c) {
    const btn = root.getElementById('save');
    btn.textContent = 'Saving…'; btn.disabled = true;
    const body = root.querySelector('.body').cloneNode(true);
    const imgs = [...body.querySelectorAll('img')].slice(0, 40);
    await Promise.all(imgs.map(async img => {
      const r = await send({ type: 'FETCH_DATAURL', url: img.src });
      if (r?.ok) img.src = r.dataUrl;
    }));
    const title = c.title || document.title;
    const when = new Date();
    const style = root.querySelector('style').textContent.replace(/\.bar[^}]*}/g, '');
    const html = `<!doctype html><html><head><meta charset="utf-8"><title>${escapeHtml(title)}</title>
<style>${style} body{margin:0} .wrap{position:static} .snap{font:13px system-ui,sans-serif;background:#fff4e6;padding:10px 16px;color:#a1410b}</style></head>
<body><div class="wrap"><div class="snap">Snapshot of <a href="${escapeHtml(location.href)}">${escapeHtml(location.href)}</a> · saved ${when.toLocaleString()} with Paywall Reader</div>
<article><h1>${escapeHtml(title)}</h1><div class="meta">${escapeHtml(root.querySelector('.meta').textContent)}</div>${body.innerHTML}</article></div></body></html>`;
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob([html], { type: 'text/html' }));
    const slug = title.toLowerCase().normalize('NFKD').replace(/[^\w\s-]/g, '').trim().replace(/\s+/g, '-').slice(0, 60) || 'article';
    a.download = `${slug}-${when.toISOString().slice(0, 10)}.html`;
    document.documentElement.appendChild(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(a.href), 10000);
    btn.textContent = 'Saved ✓'; btn.disabled = false;
  }

  // ------------------------------------------------------------------ orchestrator
  let running = false;
  async function unlock({ forceReader = false, afterCleanReload = false, prevLen = 0 } = {}) {
    if (running) return;
    running = true;
    try {
      const settings = (await send({ type: 'GET_SETTINGS' })) || {};
      toast('Unlocking…', { sticky: true });

      const before = visibleArticleLength();
      const inPlace = unlockInPlace();
      const visible = visibleArticleLength();

      const cands = [];
      const src = afterCleanReload ? 'reload' : 'page';
      const pc = readabilityCandidate(document, location.href, src); if (pc) cands.push(pc);
      cands.push(...structuredCandidates(document, afterCleanReload ? 'reload' : 'page-data'));

      if (settings.cleanFetch !== false && !afterCleanReload) {
        toast('Unlocking… fetching a fresh copy without cookies', { sticky: true });
        const cf = await cleanFetchDoc(location.href);
        if (cf) {
          const c = readabilityCandidate(cf.doc, cf.url, 'clean'); if (c) cands.push(c);
          cands.push(...structuredCandidates(cf.doc, 'clean-data'));
        }
      }

      cands.sort((a, b) => b.length - a.length);
      const best = cands[0];
      const better = best && best.length >= MIN_CHARS && best.length > visible * 1.2;

      // After a clean reload: success if the reload itself delivered clearly more text than before.
      const now = Math.max(visible, best?.length || 0);
      if (afterCleanReload && !forceReader && now >= MIN_CHARS && now > prevLen * 1.3) {
        if (best && better) { hideToast(); openReader(best); }
        else if (wallStillVisible() && best && best.length >= MIN_CHARS) { hideToast(); openReader(best); }
        else toast('Unlocked ✓ — reloaded without cookies and paywall scripts', { actions: [
          { label: 'Reader view', primary: true, onClick: () => { hideToast(); unlock({ forceReader: true }); } }] });
        await send({ type: 'UNLOCK_RESULT', ok: true, how: 'reload', afterCleanReload });
        return { ok: true, how: 'reload' };
      }

      if (best && (better || forceReader)) {
        hideToast();
        openReader(best);
        await send({ type: 'UNLOCK_RESULT', ok: true, how: best.source, afterCleanReload });
        return { ok: true, how: best.source };
      }
      // In-place counts if hidden text was revealed, a pure overlay sat on top of a full-length article,
      // or the page itself says how long the article is and all of it is now visible.
      const declared = declaredArticleLength();
      const revealedText = visible >= MIN_CHARS && visible > before * 1.3;
      const overlayOnly = inPlace.overlay > 0 && inPlace.inline === 0 && visible >= 2000;
      const complete = declared >= 300 && visible >= declared * 0.85 && (inPlace.overlay > 0 || inPlace.revealed > 0);
      // a wall still on screen means the page put it back or we missed it: show the text in the reader instead
      if ((revealedText || overlayOnly || complete) && wallStillVisible() && best && best.length >= MIN_CHARS) {
        hideToast();
        openReader(best);
        await send({ type: 'UNLOCK_RESULT', ok: true, how: best.source, afterCleanReload });
        return { ok: true, how: best.source };
      }
      if (revealedText || overlayOnly || complete) {
        guardAfterUnlock();
        toast('Paywall overlay removed ✓', { actions: [{ label: 'Reader view', primary: true, onClick: () => { hideToast(); unlock({ forceReader: true }); } }] });
        await send({ type: 'UNLOCK_RESULT', ok: true, how: 'in-place', afterCleanReload });
        return { ok: true, how: 'in-place' };
      }
      if (settings.cleanReload !== false && !afterCleanReload) {
        toast('Reloading with paywall scripts blocked and cookies stripped…', { sticky: true });
        await send({ type: 'CLEAN_RELOAD', url: location.href, prevLen: now });
        return { ok: null, how: 'reloading' };
      }
      toast('Couldn’t unlock: the full text isn’t sent to this browser (server-side / hard paywall).', { sticky: true,
        actions: [{ label: '✕', onClick: hideToast }] });
      await send({ type: 'UNLOCK_RESULT', ok: false, afterCleanReload });
      return { ok: false };
    } finally {
      running = false;
    }
  }

  globalThis.PWR = { WALL_SELECTORS, WALL_TEXT, NEGATIVE, unlock, openReader, closeReader, toast, hideToast, listenText, readLaterSnapshot,
                     aiContext, highlightText,
                     _test: { structuredCandidates, readabilityCandidate, sanitize } };
})();
