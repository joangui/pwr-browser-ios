// Paywall Reader — paywall detector + trigger (runs after unlock.js on every web page)
(() => {
  if (window.top !== window || window.__pwrDetector) return;
  window.__pwrDetector = true;

  const THRESHOLD = 3, WATCH_MS = 20000;
  const send = msg => chrome.runtime.sendMessage(msg).catch(() => null);

  const STRONG = [
    /subscribe (now )?to (continue|keep) reading/i, /(continue|keep) reading with (a|your) subscription/i,
    /this (article|story|content) is (only )?(available )?(exclusively )?for (paying )?subscribers/i,
    /subscribers?[- ]only (article|content|story)/i, /you('ve| have) (reached|used) (your|all your) (limit of )?free (articles|stories)/i,
    /to read (the full|this) (article|story),? (please )?(subscribe|sign in|log in)/i, /already a subscriber\?\s*(sign|log) in/i,
    /subscriu-?t(e|’|')? per (continuar|seguir) llegint/i, /contingut exclusiu (per a|per als) (subscriptors|abonats|socis)/i,
    /(article|contingut|notícia) (només|nomes) per a (subscriptors|abonats|socis)/i, /has esgotat (els|les) (articles|notícies) gratu/i,
    /suscr[ií]bete para (seguir|continuar) leyendo/i, /contenido exclusivo para (suscriptores|abonados|socios)/i,
    /(este|esta) (art[ií]culo|noticia|contenido) es exclusiv[oa] para (suscriptores|abonados)/i,
    /has (alcanzado|agotado) (el l[ií]mite de )?(tus )?(art[ií]culos|noticias) gratu/i, /solo para suscriptores/i,
    /r[ée]serv[ée] aux abonn[ée]s/i, /abonnez-vous pour (lire|continuer)/i, /la suite est r[ée]serv[ée]e/i,
    /nur f[üu]r abonnenten/i, /jetzt (weiterlesen|abonnieren und weiterlesen)/i, /mit (\w+\+|plus) weiterlesen/i,
    /abbonati per (continuare|leggere)/i, /riservato agli abbonati/i, /exclusivo para assinantes/i,
    /(aquest|aquesta) (article|not[ií]cia|contingut|entrevista|reportatge) (és|es) (només |exclusiu )?per a (subscriptors|abonats|socis)/i,
    /(este|esta) (art[ií]culo|noticia|contenido|entrevista|reportaje) es (solo |sólo )?para (suscriptores|abonados|socios)/i,
    /this (article|story) is for subscribers/i, /ja ets (subscriptor|subscriptora|soci|abonat)\?\s*(accedeix|inicia)/i,
    /ya eres (suscriptor|suscriptora|socio|abonado)\?\s*(accede|inicia|entra)/i
  ];
  const WEAK = [
    /to continue reading/i, /continue reading for free/i, /create a free account to (continue|read)/i,
    /register to (continue|read)/i, /per (continuar|seguir) llegint/i, /para (seguir|continuar) leyendo/i,
    /registra'?t (gratis|gratu[ïi]tament)? per (continuar|llegir)/i, /reg[ií]strate (gratis )?para (seguir|continuar|leer)/i,
    /pour lire la suite/i, /weiterlesen/i, /per continuare a leggere/i
  ];

  function visible(el) {
    const cs = getComputedStyle(el);
    if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity) < 0.05) return false;
    const r = el.getBoundingClientRect();
    return r.width > 60 && r.height > 30;
  }
  const insideChrome = el => !!el.closest('nav, footer, [role="navigation"], [role="contentinfo"], [class*="cookie" i], [id*="cookie" i], [class*="consent" i], [id*="consent" i], [id*="didomi" i], [class*="didomi" i]');

  function jsonLdNotFree() {
    let hit = false;
    const walk = (o, d = 0) => {
      if (!o || d > 8 || hit || typeof o !== 'object') return;
      if (Array.isArray(o)) return o.forEach(x => walk(x, d + 1));
      for (const [k, v] of Object.entries(o)) {
        if (/^isAccessibleForFree$/i.test(k) && (v === false || String(v).toLowerCase() === 'false')) hit = true;
        else if (v && typeof v === 'object') walk(v, d + 1);
      }
    };
    document.querySelectorAll('script[type="application/ld+json"]').forEach(s => { try { walk(JSON.parse(s.textContent)); } catch {} });
    return hit;
  }

  function collectText() {
    const parts = [];
    let budget = 4000;
    for (const el of document.querySelectorAll('div, section, aside, p, h2, h3, h4, span, a, button, [role="dialog"]')) {
      if (budget-- <= 0) break;
      const t = el.innerText;
      if (!t || t.length > 600 || t.length < 12 || insideChrome(el) || !visible(el)) continue;
      parts.push(t);
    }
    return parts.join('\n').replace(/\s+/g, ' ');
  }

  function detect() {
    let score = 0; const signals = [];
    if (jsonLdNotFree()) { score += 2; signals.push('JSON-LD isAccessibleForFree=false'); }
    const tier = document.querySelector('meta[property="article:content_tier"], meta[name="article:content_tier"], meta[name="content_tier"]');
    const tv = (tier?.getAttribute('content') || '').toLowerCase();
    if (tv === 'locked') { score += 2; signals.push('meta content_tier=locked'); }
    else if (tv === 'metered') { score += 1; signals.push('meta content_tier=metered'); }
    try {
      for (const el of document.querySelectorAll(PWR.WALL_SELECTORS)) {
        const tag = `${el.id} ${typeof el.className === 'string' ? el.className : ''}`;
        if (PWR.NEGATIVE.test(tag) || el === document.body || insideChrome(el) || !visible(el)) continue;
        score += 3; signals.push(`paywall element: ${el.tagName.toLowerCase()}${el.id ? '#' + el.id : ''}`); break;
      }
    } catch {}
    const text = collectText();
    const s = STRONG.find(re => re.test(text));
    if (s) { score += 3; signals.push('paywall wording'); }
    else if (WEAK.find(re => re.test(text))) { score += 2; signals.push('possible paywall wording'); }
    return { score, signals, isPaywall: score >= THRESHOLD };
  }

  // ---------------------------------------------------------------- flow
  let reported = false, cancelled = false, observer = null, debounce = null, startedAt = 0, lastUrl = location.href;

  async function report() {
    if (reported || cancelled) return;
    const r = detect();
    if (!r.isPaywall) return;
    reported = true; stopWatching();
    const res = await send({ type: 'PAYWALL_DETECTED', url: location.href, score: r.score, signals: r.signals });
    if (!res) return;
    if (res.mode === 'auto') countdown(res.countdown);
    else if (res.mode === 'ask') PWR.toast('Paywall detected on this page.', { sticky: true, actions: [
      { label: 'Unlock', primary: true, onClick: () => { PWR.hideToast(); PWR.unlock(); } },
      { label: '✕', onClick: () => { cancelled = true; PWR.hideToast(); } }
    ] });
  }

  function countdown(seconds) {
    if (!seconds) return PWR.unlock();
    let left = seconds, timer;
    const render = () => PWR.toast(`Paywall detected — unlocking in ${left}s`, { sticky: true, actions: [
      { label: 'Now', primary: true, onClick: () => { clearInterval(timer); PWR.unlock(); } },
      { label: 'Cancel', onClick: () => { clearInterval(timer); cancelled = true; PWR.hideToast(); } }
    ] });
    render();
    timer = setInterval(() => { left--; if (left <= 0) { clearInterval(timer); if (!cancelled) PWR.unlock(); } else render(); }, 1000);
  }

  function schedule() { clearTimeout(debounce); debounce = setTimeout(report, 400); if (Date.now() - startedAt > WATCH_MS) stopWatching(); }
  function startWatching() {
    startedAt = Date.now();
    observer = new MutationObserver(schedule);
    observer.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'style'] });
    [0, 1500, 4000, 8000, 15000].forEach(ms => setTimeout(report, ms));
    setTimeout(stopWatching, WATCH_MS + 500);
  }
  function stopWatching() { if (observer) { observer.disconnect(); observer = null; } }

  setInterval(() => {                       // single-page apps
    if (location.href !== lastUrl) { lastUrl = location.href; reported = cancelled = false; stopWatching(); startWatching(); }
  }, 1000);

  chrome.runtime.onMessage.addListener((msg, _s, sendResponse) => {
    if (msg.type === 'DETECT_NOW') sendResponse(detect());
    if (msg.type === 'UNLOCK_NOW') { PWR.unlock({ forceReader: !!msg.reader }); sendResponse({ ok: true }); }
  });

  (async () => {
    // After a "clean reload" (paywall scripts blocked, cookies stripped) unlock straight away.
    const flags = await send({ type: 'GET_FLAGS', url: location.href });
    if (flags?.cleanReload) {
      setTimeout(async () => { await PWR.unlock({ afterCleanReload: true, prevLen: flags.prevLen }); send({ type: 'CLEAN_DONE' }); }, 1500);
      return;
    }
    startWatching();
  })();
})();
