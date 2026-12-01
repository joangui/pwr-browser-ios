// Obert — makes the Chrome-extension paywall engine (unlock.js / detector.js) run inside WKWebView.
// chrome.runtime.sendMessage → native WKScriptMessageHandlerWithReply ("obert"),
// chrome.runtime.onMessage    ← native calls __obertDispatch(msg) via callAsyncJavaScript.
(() => {
  if (globalThis.__obertShim) return;
  globalThis.__obertShim = true;
  const listeners = [];
  const handler = () => window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.obert;
  globalThis.chrome = {
    runtime: {
      sendMessage(msg) {
        const h = handler();
        if (!h) return Promise.resolve(null);
        return h.postMessage(JSON.parse(JSON.stringify(msg))).then(r => (r === undefined ? null : r));
      },
      onMessage: { addListener(fn) { listeners.push(fn); } }
    }
  };
  globalThis.__obertDispatch = msg => new Promise(resolve => {
    let done = false;
    const reply = v => { if (!done) { done = true; resolve(v === undefined ? null : v); } };
    for (const fn of listeners) { try { fn(msg, {}, reply); } catch (e) { /* ignore */ } }
    setTimeout(() => reply(null), 2500);
  });
})();
