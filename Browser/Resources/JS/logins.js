// Obert — login forms: tells the app when a page has one (to show the key button), and fills the
// username / password that Bitwarden (or another password manager) hands back.
// Runs in Obert's isolated world, main frame only. Passwords never leave the device: they go from
// the password manager to this page and nowhere else.
(() => {
  if (globalThis.ObertLogins) return;

  const visible = el => {
    if (!el || !el.isConnected || el.disabled || el.readOnly) return false;
    const r = el.getBoundingClientRect();
    const cs = getComputedStyle(el);
    return r.width > 0 && r.height > 0 && cs.visibility !== 'hidden' && cs.display !== 'none' && parseFloat(cs.opacity || '1') > 0.05;
  };
  const TEXTY = 'input:not([type]), input[type="text"], input[type="email"], input[type="tel"]';
  const USERISH = /user|login|email|e-mail|mail|correo|usuari|identifier|account|cuenta|compte|nif|dni/i;

  const passwordFields = () => [...document.querySelectorAll('input[type="password"]')].filter(visible);

  function usernameField(pw) {
    const scope = (pw && pw.form) || document;
    const cands = [...scope.querySelectorAll(TEXTY)].filter(visible);
    const tagged = cands.find(i => /username|email/i.test(i.autocomplete || '') ||
      USERISH.test(`${i.name || ''} ${i.id || ''} ${i.placeholder || ''} ${i.getAttribute('aria-label') || ''}`));
    if (tagged && (!pw || tagged.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING)) return tagged;
    if (pw) {
      const before = cands.filter(i => i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING);
      return before[before.length - 1] || tagged || null;
    }
    return tagged || null;
  }

  function setValue(el, value) {
    const proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    const setter = Object.getOwnPropertyDescriptor(proto, 'value').set;
    el.focus();
    setter.call(el, value);
    el.dispatchEvent(new Event('input', { bubbles: true }));
    el.dispatchEvent(new Event('change', { bubbles: true }));
  }

  // Is there something to sign in to? (password box, or the email step of a two-step sign-in)
  function hasLoginForm() {
    if (passwordFields().length) return true;
    const u = usernameField(null);
    return !!(u && /username|email/i.test(u.autocomplete || '') && u.form);
  }

  function fill(username, password) {
    const pws = passwordFields();
    const pw = pws[0] || null;
    const user = usernameField(pw);
    let filled = 0;
    if (user && username) { setValue(user, username); filled++; }
    if (pw && password) {
      setValue(pw, password); filled++;
      // sign-up / change forms: "repeat password" right after the first one
      const second = pws[1];
      if (second && /confirm|repeat|again|repet|new/i.test(`${second.name} ${second.id} ${second.autocomplete} ${second.placeholder}`)) {
        setValue(second, password);
      }
    }
    if (pw) pw.focus(); else if (user) user.focus();
    return filled;
  }

  function current() {
    const pw = passwordFields()[0];
    const user = usernameField(pw || null);
    return { username: user ? user.value : '', password: pw ? pw.value : '', title: document.title };
  }

  // Report login forms to the app (also when they appear later, e.g. in a sign-in pop-up).
  let last = null, timer = null;
  function report() {
    const present = hasLoginForm();
    if (present === last) return;
    last = present;
    try { window.webkit.messageHandlers.obert.postMessage({ type: 'LOGIN_FORM', present }); } catch { /* ignore */ }
  }
  const schedule = () => { clearTimeout(timer); timer = setTimeout(report, 500); };
  report();
  const mo = new MutationObserver(schedule);
  mo.observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['type', 'style', 'class', 'hidden'] });
  setTimeout(() => mo.disconnect(), 60000);
  document.addEventListener('focusin', e => { if (e.target && e.target.tagName === 'INPUT') schedule(); }, true);

  globalThis.ObertLogins = { fill, current, hasLoginForm };
})();
