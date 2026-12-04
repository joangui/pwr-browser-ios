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
    'cerrar', 'tancar', 'close', 'fermer', 'chiudi', 'schließen', 'dismiss', 'skip', 'saltar', 'omitir', 'x'
  ].join('|') + ')$', 'i');
  const PROMO = /suscr[ií]b|subscri[bu]|suscripci|subscripci|abonn|abbona|socio|premium|oferta|offer|newsletter|butllet|bolet[ií]n|notificaci|notifications|descarga la app|download the app|regístrate|registra't|sign up|crea (una|tu) cuenta|crea un compte/i;
  // Self-promotion boxes ("Suscríbete por 1€", "Hazte premium", "Descarga la app"…), on any site.
  const CTA = new RegExp('^(' + [
    'suscr[ií]bete', 'suscr[ií]bete ya', 'suscr[ií]bete ahora', 'suscribirme', 'subscriu-te', 'subscriu-te ara', "subscriure'm",
    'subscribe', 'subscribe now', 'subscribe today', 'hazte (premium|socio|suscriptor|suscriptora)', 'fes-te (premium|soci|subscriptor|subscriptora)',
    'ver (las )?ofertas?', 'veure (les )?ofertes', 'aprovecha (la )?oferta', "aprofita l'oferta", 'descubre (la )?oferta', 'consigue (la )?oferta',
    'quiero (la oferta|suscribirme)', 'vull subscriure.m', 'prueba gratis', 'prova gratis', 'prova-ho gratis', 'empieza gratis', 'comenzar prueba',
    'get (the )?offer', 'claim (the )?offer', 'start (your )?(free )?trial', 'try (it )?(for )?free', 'see offers?', 'join now', 'become a (member|subscriber)',
    "abonnez-vous", "je m'abonne", 'abbonati', 'jetzt abonnieren', 'assine( já)?', 'descarga la app', 'descarrega l.app', 'get the app', 'download the app'
  ].join('|') + ')', 'i');
  const OFFER = /€|\$\s?\d|£\s?\d|\d\s?(€|euros?)|\b\d+\s?%|\bgratis\b|gratu[ií]t|\bfree\b|oferta|ofertes|\boffer|descuento|descompte|discount|primer mes|primers? mesos|first month|al mes|\/mes|per month|a month|anual|annual|\bpremium\b|black friday|cyber monday|últimos días|darrers dies|last days|app store|google play/i;
  // Text that means "this is the paywall itself": leave it to the unlock engine.
  const GATE = /exclusiv[oa]s? para|exclusiu per a|para (seguir|continuar) leyendo|per (seguir|continuar) llegint|to (continue|keep) reading|keep reading|has (alcanzado|agotado|arribat)|you('ve| have) (reached|read)|art[ií]culos? gratuit|articles? gratu[ïi]ts?|free articles?|ya eres suscriptor|ja ets subscriptor|already (a )?subscriber/i;

  const PROMO_FRAME = /tinypass|piano\.io|poool|zephr|marfeel|pelcro|laterpay|wallkit/i;

  const handled = new WeakSet();
  // Lightboxes and galleries the reader opens look like pop-ups: leave alone what follows a tap.
  // Only real taps count (scrolling also touches the screen, and offers like to pop up on scroll);
  // Obert's own clicks are not "trusted" events, so they don't count either.
  let lastTouch = 0;
  for (const ev of ['click', 'keydown']) {
    document.addEventListener(ev, e => { if (e.isTrusted) lastTouch = Date.now(); }, { capture: true, passive: true });
  }
  const PROMO_LINK = 'a[href*="suscri" i], a[href*="subscri" i], a[href*="abonn" i], a[href*="abbona" i], a[href*="oferta" i], a[href*="premium" i], a[href*="/offer" i]';
  const covers = (el, share) => { const r = el.getBoundingClientRect(); return r.width * r.height >= share * innerWidth * innerHeight; };
  // Full-screen dimmed layers left behind once a pop-up is gone.
  function hideBackdrops() {
    for (const el of query(document, 'body *')) {
      if (el.children.length > 2 || (el.textContent || '').trim() || el.querySelector('img, iframe, video, svg')) continue;
      const cs = getComputedStyle(el);
      if (cs.position !== 'fixed' || !visible(el) || !covers(el, 0.85)) continue;
      el.style.setProperty('display', 'none', 'important');
    }
    unlockScroll();
  }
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
      if (text.length > 3000) continue;
      const promo = PROMO.test(text) || !!box.querySelector(PROMO_LINK) ||
        [...box.querySelectorAll('img')].some(i => PROMO.test(i.alt || '') || /suscri|subscri|promo|oferta|offer/i.test(i.src || ''));
      // An offer or ad drawn as a picture / in an ad frame, covering the page, that the reader didn't open.
      const interstitial = !promo && text.trim().length < 200 && !!box.querySelector('iframe, img, picture, video') &&
        covers(box, 0.3) && Date.now() - lastTouch > 3000;
      if (!promo && !interstitial) continue;
      handled.add(btn);
      btn.click();
      done(promo ? 'promo' : 'interstitial');
      setTimeout(() => { if (visible(box)) hide(box); hideBackdrops(); }, 900);
    }
  }

  const CLOSEISH = /(^|[-_ ])(close|cerrar|tancar|dismiss|cross)([-_ ]|$)|btn-?x\b|closer/i;
  function closeControl(box) {
    const scope = box.parentElement && box.parentElement !== document.body ? box.parentElement : box;
    const cands = query(scope, CLICKABLE + ', [class*="close" i], [id*="close" i], [aria-label], div, span, i, svg');
    return cands.find(e => {
      if (!visible(e) || navigates(e) || handled.has(e)) return false;
      const r = e.getBoundingClientRect();
      if (r.width > 140 || r.height > 140) return false;
      const label = dismissLabel(e), raw = (e.textContent || '').trim();
      return DISMISS.test(label) || /^[x×✕✖╳]$/i.test(raw) ||
        CLOSEISH.test((e.getAttribute('class') || '') + ' ' + (e.id || '') + ' ' + (e.getAttribute('aria-label') || ''));
    });
  }

  // Full-screen offers and ads that are a picture or an ad frame: no text to read, often an "X"
  // that isn't a button. Recognised by size and position, unless the reader just opened it.
  function handleInterstitials() {
    if (Date.now() - lastTouch < 3000) return;
    for (const media of query(document, 'iframe, img, picture, video')) {
      if (!visible(media) || !covers(media, 0.2)) continue;
      const box = overlayAncestor(media);
      if (!box || handled.has(box) || !visible(box) || !covers(box, 0.3)) continue;
      if ((box.textContent || '').trim().length > 200 || box.querySelector('article, main, h1')) continue;
      if (media.tagName === 'VIDEO' && !media.muted) continue;     // a video the reader is watching
      handled.add(box);
      const x = closeControl(box);
      if (x) { handled.add(x); x.click(); }
      done('interstitial');
      setTimeout(() => { if (visible(box)) hide(box); hideBackdrops(); }, x ? 700 : 0);
    }
  }

  // "Accept tracking or pay" walls (Contentpass, "pur" subscriptions…): there is no free "no",
  // so the wall is put away without answering and the page gets its scrolling back.
  const CONSENT_PAY = /contentpass|pur[- ]?abo|(continue|continuar|seguir|continua) (with|con|amb) (ads|anuncios|publicidad|publicitat)|(ad-?free|sin (anuncios|publicidad)|sense publicitat|werbefrei).{0,120}(month|mes|monat)|(accept|acepta|accepta).{0,60}(or|o) (subscribe|suscr|subscri)/i;
  function textOf(el) {
    let t = el.innerText || el.textContent || '';
    if (el.shadowRoot) t += ' ' + (el.shadowRoot.textContent || '');
    return t;
  }
  function unblur() {
    for (const el of [document.documentElement, document.body, ...(document.body ? document.body.children : [])]) {
      if (el && /blur/.test(getComputedStyle(el).filter || '')) el.style.setProperty('filter', 'none', 'important');
    }
  }
  function putAwayWall(box) {
    handled.add(box);
    box.style.setProperty('display', 'none', 'important');
    hideBackdrops();
    unblur();
    for (const c of ['sp-message-open', 'cp-open', 'contentpass-open', 'didomi-popup-open', 'no-scroll', 'noscroll', 'overflow-hidden']) {
      document.documentElement.classList.remove(c);
      document.body && document.body.classList.remove(c);
    }
    unlockScroll();
    done('consent-wall');
  }
  function handleConsentWalls() {
    const cands = query(document, 'body > *, body > * > *, [id*="contentpass" i], [class*="contentpass" i], [id^="sp_message_container"]');
    for (const el of cands) {
      if (handled.has(el) || !visible(el)) continue;
      const pos = getComputedStyle(el).position;
      if (pos !== 'fixed' && pos !== 'absolute' && !el.shadowRoot && !el.matches('[id^="sp_message_container"], [id*="contentpass" i], [class*="contentpass" i]')) continue;
      if (!covers(el, 0.5)) continue;
      const text = textOf(el);
      if (text.length > 6000 || !CONSENT_PAY.test(text)) continue;
      if (el.querySelector('article, main') || el.matches('article, main')) continue;
      putAwayWall(el);
    }
  }

  // An offer inside an ad frame tells the page around it, which hides the frame's pop-up.
  function frameIsOffer() {
    const links = query(document, PROMO_LINK);
    if (!links.length) return false;
    const big = links.some(a => covers(a, 0.25) || a.querySelector('img'));
    return big || PROMO.test((document.body && document.body.innerText) || '');
  }
  if (!inFrame) {
    window.addEventListener('message', e => {
      if (e.data && e.data.obertConsentWall === true && enabled) {
        const frame = query(document, 'iframe').find(f => f.contentWindow === e.source);
        if (frame && !handled.has(frame)) putAwayWall(overlayAncestor(frame) || frame);
        return;
      }
      if (!e.data || e.data.obertPromoFrame !== true || !nags) return;
      const frame = query(document, 'iframe').find(f => f.contentWindow === e.source);
      const box = frame && overlayAncestor(frame);
      if (!box || handled.has(box) || !covers(box, 0.2)) return;
      handled.add(box);
      const x = closeControl(box);
      if (x) { handled.add(x); x.click(); }
      done('offer-frame');
      setTimeout(() => { if (visible(box)) hide(box); hideBackdrops(); }, x ? 700 : 0);
    });
  }

  function isWall(el) {
    let sels = globalThis.PWR && PWR.WALL_SELECTORS;
    if (!sels) return false;
    if (Array.isArray(sels)) sels = sels.join(',');
    try { return !!(el.matches(sels) || el.querySelector(sels) || el.closest(sels)); } catch { return false; }
  }

  // textContent glues "gratis" and the next button together; keep words apart.
  function spacedText(n) {
    const out = [], walker = document.createTreeWalker(n, NodeFilter.SHOW_TEXT);
    while (walker.nextNode()) out.push(walker.currentNode.nodeValue);
    return out.join(' ').replace(/\s+/g, ' ').trim();
  }

  // The smallest box around a call-to-action that reads like an offer and nothing else.
  function promoBox(btn) {
    let n = btn.parentElement, depth = 0;
    while (n && n !== document.body && n !== document.documentElement && depth++ < 8) {
      if (n.closest('header, nav, [role="banner"], [role="navigation"], [role="menu"], footer [role="navigation"]')) return null;
      if ((n.textContent || '').length > 900) return null;
      const text = spacedText(n);
      if (OFFER.test(text)) {
        if (GATE.test(text) || isWall(n)) return null;
        if (n.querySelectorAll('a[href], button').length > 6) return null;
        const longParas = [...n.querySelectorAll('p')].filter(p => p.textContent.length > 220).length;
        if (longParas > 1 || n.querySelector('article, main, h1')) return null;
        return n;
      }
      n = n.parentElement;
    }
    return null;
  }

  // Offer boxes and banners, floating or inside the page, with or without a close button.
  function handlePromos() {
    // on the site's own subscription / account pages the offers are the content
    if (/suscri|subscri|abonn|abbona|premium|oferta|offer|checkout|pricing|planes|plans|cuenta|compte|account|login|registro|registre|signup/i.test(location.pathname)) return;
    for (const el of query(document, CLICKABLE)) {
      if (handled.has(el)) continue;
      const raw = el.tagName === 'INPUT' ? el.value : el.textContent;
      if (!raw || raw.length > 60 || !CTA.test(norm(raw))) continue;
      handled.add(el);
      if (!visible(el)) continue;
      const box = promoBox(el);
      if (!box || handled.has(box)) continue;
      handled.add(box);
      const floating = ['fixed', 'sticky'].includes(getComputedStyle(box).position) || !!overlayAncestor(box);
      box.style.setProperty('display', 'none', 'important');
      if (floating) unlockScroll();
      done('offer');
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
      if (inFrame) {
        handleFrame();
        if (nags && frameIsOffer()) { try { window.parent.postMessage({ obertPromoFrame: true }, '*'); } catch { /* ignore */ } }
        if (enabled && document.body && CONSENT_PAY.test(document.body.innerText || '') && covers(document.documentElement, 0.5)) {
          try { window.parent.postMessage({ obertConsentWall: true }, '*'); } catch { /* ignore */ }
        }
      } else {
        if (enabled) { handleKnown(); handleGeneric(); handleConsentWalls(); }
        if (nags) { handleNags(); handleInterstitials(); handlePromos(); }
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

  globalThis.__obertCookieTest = { REJECT, DISMISS, PROMO, CTA, OFFER, GATE, norm, labelOf, promoBox, tapped: () => { lastTouch = Date.now(); } };
})();
