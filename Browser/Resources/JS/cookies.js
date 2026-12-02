// Obert — cookie-consent banners.
// Answers consent dialogs with "reject" / "only necessary" when the site offers it; if it doesn't
// (e.g. "accept or subscribe" walls), hides the banner and gives the page its scrolling back.
// Runs in every frame (some consent platforms render inside an iframe), in Obert's isolated world.
(() => {
  if (globalThis.__obertCookies) return;
  globalThis.__obertCookies = true;

  const inFrame = window.top !== window;
  const host = location.hostname;

  // Known consent platforms: container + their own "reject" controls.
  const CMPS = [
    { name: 'onetrust', box: '#onetrust-banner-sdk, #onetrust-consent-sdk', reject: ['#onetrust-reject-all-handler', '.ot-pc-refuse-all-handler', '#onetrust-pc-sdk .ot-pc-refuse-all-handler'], close: ['.onetrust-close-btn-handler'] },
    { name: 'didomi', box: '#didomi-host, #didomi-notice, #didomi-popup', reject: ['#didomi-notice-disagree-button', '.didomi-continue-without-agreeing', '[data-testid="notice-disagree-button"]', '.didomi-button-standard.didomi-disagree-button'], unlockClass: ['didomi-popup-open'] },
    { name: 'cookiebot', box: '#CybotCookiebotDialog', reject: ['#CybotCookiebotDialogBodyButtonDecline', '#CybotCookiebotDialogBodyLevelButtonLevelOptinDeclineAll'] },
    { name: 'quantcast', box: '#qc-cmp2-container, .qc-cmp2-container', reject: [], unlockClass: ['qc-cmp-ui-showing'] },
    { name: 'google-fc', box: '.fc-consent-root, .fc-dialog-container', reject: ['.fc-cta-do-not-consent', 'button.fc-cta-do-not-consent'], unlockClass: ['fc-ab-root'] },
    { name: 'usercentrics', box: '#usercentrics-root, #usercentrics-cmp-ui', reject: ['[data-testid="uc-deny-all-button"]', '#deny'], shadow: true },
    { name: 'trustarc', box: '#truste-consent-track, #truste-consent-content, .truste_box_overlay', reject: ['#truste-consent-required'] },
    { name: 'cookieyes', box: '.cky-consent-container, #cookie-law-info-bar', reject: ['.cky-btn-reject', '#cookie_action_close_header_reject'] },
    { name: 'complianz', box: '.cmplz-cookiebanner', reject: ['.cmplz-deny'] },
    { name: 'iubenda', box: '#iubenda-cs-banner', reject: ['.iubenda-cs-reject-btn'] },
    { name: 'consentmanager', box: '#cmpbox, #cmpbox2, .cmpboxBG', reject: ['.cmpboxbtnno', '.cmpboxbtn.cmpboxbtnno'] },
    { name: 'borlabs', box: '#BorlabsCookieBox', reject: ['a[data-cookie-refuse]', '.brlbs-btn-accept-only-essential'] },
    { name: 'axeptio', box: '#axeptio_overlay', reject: ['#axeptio_btn_dismiss'] },
    { name: 'osano', box: '.osano-cm-window, .osano-cm-dialog', reject: ['.osano-cm-denyAll', '.osano-cm-button--type_denyAll'] },
    { name: 'cookie-notice', box: '#cookie-notice', reject: ['#cn-refuse-cookie'] },
    { name: 'klaro', box: '.klaro .cookie-notice, .klaro .cookie-modal', reject: ['.cn-decline', '.cm-btn-decline'] },
    { name: 'termly', box: '[class*="termly-styles-root"]', reject: ['[data-tid="banner-decline"]'] },
    { name: 'sourcepoint', box: '[id^="sp_message_container"]', reject: [], unlockClass: ['sp-message-open'] },
    { name: 'evidon', box: '#_evidon_banner, #_evidon-barrier-wrapper', reject: ['#_evidon-decline-button'] },
    { name: 'ketch', box: '#lanyard_root', reject: ['button[aria-label*="reject" i]'] }
  ];

  // Button labels that mean "no thanks" (en, es, ca, fr, it, de, pt, nl), compared after normalising.
  const REJECT = new RegExp('^(' + [
    '(reject|decline|deny|refuse|disagree)( all)?( cookies)?', 'i do not agree', 'do not accept', 'no,? thanks',
    '(only|use only|accept only|allow only) (strictly )?(necessary|essential|required)( cookies)?',
    '(strictly )?(necessary|essential|required) (cookies )?only', 'continue without (accepting|agreeing|consent)',
    'rechazar( todo| todas| todas las cookies| cookies)?', 'no acepto', 'no aceptar', 'denegar( todo)?',
    '(aceptar )?(solo|sólo) (las )?(cookies )?(necesarias|esenciales|imprescindibles)', 'continuar sin aceptar',
    'rebutja(r)?( tot| totes| totes les galetes| galetes)?', 'rebutjar-ho tot', 'denega(r)?( tot)?', 'no accepto',
    '(acceptar )?només (les )?(galetes )?(necessàries|essencials|imprescindibles)', 'continua(r)? sense acceptar',
    'tout refuser', 'refuser( tout)?( les cookies)?', 'continuer sans accepter', 'je refuse',
    'rifiuta( tutto| tutti)?', 'continua senza accettare', 'solo necessari',
    'alle ablehnen', 'ablehnen', 'nur (notwendige|erforderliche|essenzielle)( cookies)?', 'weiter ohne einwilligung',
    'rejeitar( tudo| todos)?', 'recusar( tudo| todos)?', 'apenas (os )?necessários',
    'alles weigeren', 'weigeren', 'alleen noodzakelijke( cookies)?'
  ].join('|') + ')$', 'i');
  const COOKIE_WORDS = /cookie|galet|consent|consentiment|consentimiento|einwilligung|rgpd|gdpr/i;
  const CLICKABLE = 'button, a, [role="button"], input[type="button"], input[type="submit"]';

  const norm = s => (s || '').replace(/[ \s]+/g, ' ').replace(/[✕×→›»«‹<>!.:…]+/g, '').trim().toLowerCase();
  const labelOf = el => norm(el.tagName === 'INPUT' ? el.value : (el.innerText || el.textContent || el.getAttribute('aria-label') || ''));
  const visible = el => {
    if (!el || !el.isConnected) return false;
    const r = el.getBoundingClientRect();
    if (r.width < 2 || r.height < 2) return false;
    const cs = getComputedStyle(el);
    return cs.display !== 'none' && cs.visibility !== 'hidden' && parseFloat(cs.opacity || '1') > 0.05;
  };
  const query = (root, sel) => { try { return [...root.querySelectorAll(sel)]; } catch { return []; } };

  // "Subscribe" / newsletter / app pop-ups: their own "not now" buttons.
  const DISMISS = new RegExp('^(' + [
    'ahora no', 'ara no', 'not now', 'no,? gracias', 'no,? gràcies', 'no,? thanks', 'no thank you', 'non merci', 'no grazie',
    'más tarde', 'mas tarde', 'quizás más tarde', 'més tard', 'potser més tard', 'maybe later', 'later', 'remind me later',
    'en otro momento', 'en un altre moment', 'no me interesa', "no m'interessa", 'not interested',
    'seguir leyendo', 'continuar leyendo', 'seguir llegint', 'continuar llegint', 'continua llegint', 'continue reading',
    'cerrar', 'tancar', 'close', 'fermer', 'chiudi', 'schließen', 'dismiss', 'skip', 'saltar', 'omitir'
  ].join('|') + ')$', 'i');
  const PROMO = /suscr[ií]b|subscri[bu]|suscripci|subscripci|abonn|abbona|socio|premium|oferta|offer|newsletter|butllet|bolet[ií]n|notificaci|notifications|descarga la app|download the app|regístrate|registra't|sign up|crea (una|tu) cuenta|crea un compte/i;
  const PROMO_FRAME = /tinypass|piano\.io|poool|zephr|marfeel|pelcro|laterpay|wallkit/i;

  const handled = new WeakSet();
  let enabled = true, nags = true, acted = 0, observer = null;

  function clickFirst(root, selectors) {
    for (const sel of selectors) {
      const el = query(root, sel).find(visible);
      if (el) { el.click(); return true; }
    }
    return false;
  }

  function clickByText(root) {
    const btn = query(root, CLICKABLE).find(el => visible(el) && REJECT.test(labelOf(el)));
    if (btn) { btn.click(); return true; }
    return false;
  }

  function hide(el, cmp) {
    el.style.setProperty('display', 'none', 'important');
    unlockScroll(cmp);
  }

  function unlockScroll(cmp) {
    for (const node of [document.documentElement, document.body]) {
      if (!node) continue;
      (cmp && cmp.unlockClass || []).forEach(c => node.classList.remove(c));
      // don't fight the reader view, which locks the page on purpose with !important
      if (node.style.getPropertyPriority('overflow') === 'important') continue;
      if (getComputedStyle(node).overflow === 'hidden' || getComputedStyle(node).overflowY === 'hidden') {
        node.style.setProperty('overflow', 'auto', 'important');
      }
      if (getComputedStyle(node).position === 'fixed' && node === document.body) node.style.setProperty('position', 'static', 'important');
    }
  }

  function done(how) {
    acted++;
    try { window.webkit?.messageHandlers?.obert?.postMessage({ type: 'COOKIE_BANNER', how, host }); } catch { /* ignore */ }
  }

  // A cookie banner that the site doesn't let you refuse: answer later by hiding it.
  function hideLater(box, cmp) {
    setTimeout(() => { if (visible(box)) { hide(box, cmp); done('hidden'); } }, 1600);
  }

  function handleKnown() {
    for (const cmp of CMPS) {
      for (const box of query(document, cmp.box)) {
        if (handled.has(box) || !visible(box)) continue;
        handled.add(box);
        const roots = [box];
        if (cmp.shadow && box.shadowRoot) roots.unshift(box.shadowRoot);
        // reject controls can live outside the box (e.g. OneTrust's preference centre)
        let ok = roots.some(r => clickFirst(r, cmp.reject)) || clickFirst(document, cmp.reject) || roots.some(clickByText);
        if (ok) { done(cmp.name); setTimeout(() => { if (visible(box)) hide(box, cmp); else unlockScroll(cmp); }, 900); }
        else hideLater(box, cmp);
      }
    }
  }

  // Unknown banners: a fixed / sticky box that talks about cookies and offers a reject button.
  function handleGeneric() {
    const boxes = query(document, '[id*="cookie" i], [class*="cookie" i], [id*="consent" i], [class*="consent" i], [id*="gdpr" i], [class*="gdpr" i], [aria-label*="cookie" i], [role="dialog"], [aria-modal="true"]');
    for (const box of boxes) {
      if (handled.has(box) || !visible(box)) continue;
      const cs = getComputedStyle(box);
      if (cs.position !== 'fixed' && cs.position !== 'sticky') continue;
      const text = box.innerText || '';
      if (text.length > 4000 || !COOKIE_WORDS.test(text)) continue;
      handled.add(box);
      if (clickByText(box)) { done('generic'); setTimeout(() => { if (visible(box)) hide(box); }, 900); }
    }
  }

  // Consent dialogs served from their own domain inside an iframe (Sourcepoint, TrustArc…).
  function handleFrame() {
    if (enabled && /consent|privacy|cmp|sourcepoint|sp-prod|trustarc|truste|cookie|didomi|onetrust|usercentrics|quantcast/i.test(host + location.pathname)) {
      if (clickByText(document)) done('iframe');
    }
    // subscription offers rendered by paywall vendors inside their own iframe
    if (nags && PROMO_FRAME.test(host)) {
      const btn = dismissButtons(document)[0];
      if (btn) { handled.add(btn); btn.click(); done('promo-frame'); }
    }
  }

  function dismissLabel(el) {
    const raw = el.tagName === 'INPUT' ? el.value : el.textContent;
    if (raw && raw.length > 40) return '';
    return norm(raw) || norm(el.getAttribute('aria-label')) || norm(el.getAttribute('title'));
  }

  // A link to another page isn't a "close" button: don't follow it.
  function navigates(el) {
    if (el.tagName !== 'A') return false;
    const href = el.getAttribute('href') || '';
    if (!href || href === '#' || href.startsWith('#') || /^javascript:/i.test(href)) return false;
    try { const u = new URL(href, location.href); return u.pathname !== location.pathname || u.host !== location.host; } catch { return true; }
  }

  function dismissButtons(root) {
    return query(root, CLICKABLE).filter(el => !handled.has(el) && DISMISS.test(dismissLabel(el)) && !navigates(el) && visible(el));
  }

  function overlayAncestor(el) {
    let n = el.parentElement, depth = 0;
    while (n && n !== document.body && n !== document.documentElement && depth++ < 14) {
      const pos = getComputedStyle(n).position;
      if (pos === 'fixed' || pos === 'sticky' || n.tagName === 'DIALOG' ||
          n.getAttribute('role') === 'dialog' || n.getAttribute('aria-modal') === 'true') return n;
      n = n.parentElement;
    }
    return null;
  }

  // Subscribe / newsletter / app pop-ups and bottom sheets: press their own "not now".
  function handleNags() {
    for (const btn of dismissButtons(document)) {
      const box = overlayAncestor(btn);
      if (!box) continue;
      const text = box.textContent || '';
      if (text.length > 3000 || !PROMO.test(text)) continue;
      handled.add(btn);
      btn.click();
      done('promo');
      setTimeout(() => { if (visible(box)) hide(box); }, 900);
    }
  }

  // Elements the user hid with "Hide an Element…" on this site.
  function applyHidden(selectors) {
    if (!selectors || !selectors.length) return;
    const style = document.createElement('style');
    style.id = 'obert-hidden';
    style.textContent = selectors.map(sel => `${sel}{display:none!important}`).join('\n');
    (document.head || document.documentElement).appendChild(style);
    setTimeout(() => unlockScroll(), 300);
  }

  function pass() {
    try {
      if (inFrame) handleFrame();
      else {
        if (enabled) { handleKnown(); handleGeneric(); }
        if (nags) handleNags();
      }
    } catch { /* never break the page */ }
  }

  let scheduled = false;
  function schedule() {
    if (scheduled) return;
    scheduled = true;
    setTimeout(() => { scheduled = false; pass(); }, 600);
  }

  function start() {
    if (!enabled && !nags) return;
    pass();
    observer = new MutationObserver(schedule);
    observer.observe(document.documentElement, { childList: true, subtree: true });
    // cookie banners show up in the first seconds; offers can come later (on scroll, after a while)
    setTimeout(() => { observer && observer.disconnect(); observer = null; }, nags ? 180000 : 20000);
    [800, 2000, 4000, 8000].forEach(t => setTimeout(pass, t));
  }

  const h = window.webkit?.messageHandlers?.obert;
  if (h) {
    h.postMessage({ type: 'GET_SETTINGS' })
      .then(s => {
        enabled = !s || s.cookieBanners !== false;
        nags = !s || s.annoyances !== false;
        if (!inFrame && s && s.hidden) applyHidden(s.hidden);
        start();
      })
      .catch(() => start());
  } else {
    start();
  }

  globalThis.__obertCookieTest = { REJECT, DISMISS, PROMO, norm, labelOf };
})();
