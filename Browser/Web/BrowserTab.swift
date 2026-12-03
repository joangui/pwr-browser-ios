import Foundation
import WebKit
import Combine
import UIKit

enum PaywallStatus: Equatable { case none, detected, working, unlocked, failed }

@MainActor
final class BrowserTab: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    let isPrivate: Bool
    let webView: WKWebView
    weak var manager: TabManager?

    @Published var title = ""
    @Published var url: URL?
    @Published var progress: Double = 0
    @Published var isLoading = false
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isSecure = false
    @Published var thumbnail: UIImage?
    @Published var paywall: PaywallStatus = .none
    @Published var desktopMode = false
    @Published var showsStartPage = true
    /// The page has a sign-in form (shows the password key button).
    @Published var hasLoginForm = false

    var cleanFlag: (url: URL, at: Date, prevLen: Int)?
    /// The article last asked for, to recognise a jump to the site's "Subscribe" page.
    private var requestedArticle: (url: URL, at: Date)?
    private var redirectRescues = 0
    private var activeCleanList: WKContentRuleList?
    /// Content-blocker files currently attached to this tab (see ContentBlocker.configure).
    var appliedBlockers: Set<String> = []
    /// A restored tab keeps its page here and loads it the first time it's shown (like Safari).
    private(set) var pendingRestore: URL?
    /// When the tab was last shown (for "Close Tabs Automatically").
    var lastActive = Date()
    private var bag = Set<AnyCancellable>()

    /// Safari's user agent: sites (and Google sign-in) treat the app like Safari, not an embedded web view.
    static let safariUserAgent: String = {
        let v = UIDevice.current.systemVersion.split(separator: ".")
        let major = v.first.map(String.init) ?? "18"
        let minor = v.count > 1 ? String(v[1]) : "0"
        return "Mozilla/5.0 (iPhone; CPU iPhone OS \(major)_\(minor) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(major).\(minor) Mobile/15E148 Safari/604.1"
    }()
    static var safariAppName: String {
        let v = UIDevice.current.systemVersion.split(separator: ".")
        return "Version/\(v.first ?? "18").\(v.count > 1 ? v[1] : "0") Mobile/15E148 Safari/604.1"
    }

    static func makeConfiguration(isPrivate: Bool) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = isPrivate ? .nonPersistent() : .default()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = .audio
        c.allowsPictureInPictureMediaPlayback = true
        c.applicationNameForUserAgent = safariAppName
        c.preferences.isFraudulentWebsiteWarningEnabled = AppSettings.shared.fraudWarning
        c.preferences.javaScriptCanOpenWindowsAutomatically = !AppSettings.shared.blockPopups
        c.defaultWebpagePreferences.allowsContentJavaScript = true
        c.dataDetectorTypes = [.phoneNumber, .address, .calendarEvent]
        let ucc = WKUserContentController()
        PaywallBridge.install(on: ucc)
        c.userContentController = ucc
        return c
    }

    init(configuration: WKWebViewConfiguration? = nil, isPrivate: Bool) {
        self.isPrivate = isPrivate
        let config = configuration ?? BrowserTab.makeConfiguration(isPrivate: isPrivate)
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()

        webView.navigationDelegate = self
        webView.uiDelegate = self
        ContentBlocker.shared.prepare { [weak self] in
            guard let self else { return }
            ContentBlocker.shared.configure(self, for: self.url)
        }
        desktopMode = AppSettings.shared.desktopByDefault
        webView.pageZoom = CGFloat(AppSettings.shared.defaultZoom)
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        webView.isFindInteractionEnabled = true
        webView.scrollView.keyboardDismissMode = .interactive
        webView.scrollView.contentInsetAdjustmentBehavior = .automatic
        if #available(iOS 16.4, *) { webView.isInspectable = true }

        let refresh = UIRefreshControl()
        refresh.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)
        webView.scrollView.refreshControl = refresh

        webView.publisher(for: \.title).receive(on: DispatchQueue.main)
            .sink { [weak self] t in self?.title = t ?? "" }.store(in: &bag)
        webView.publisher(for: \.url).receive(on: DispatchQueue.main)
            .sink { [weak self] u in
                guard let self else { return }
                self.url = u
                if u != nil { self.showsStartPage = false }
            }.store(in: &bag)
        webView.publisher(for: \.estimatedProgress).receive(on: DispatchQueue.main)
            .sink { [weak self] p in self?.progress = p }.store(in: &bag)
        webView.publisher(for: \.isLoading).receive(on: DispatchQueue.main)
            .sink { [weak self] l in self?.isLoading = l }.store(in: &bag)
        webView.publisher(for: \.canGoBack).receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.canGoBack = v }.store(in: &bag)
        webView.publisher(for: \.canGoForward).receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.canGoForward = v }.store(in: &bag)
        webView.publisher(for: \.hasOnlySecureContent).receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.isSecure = v }.store(in: &bag)
    }

    // MARK: navigation
    var displayTitle: String {
        if showsStartPage && url == nil { return isPrivate ? "Private Tab" : "Start Page" }
        return title.isEmpty ? URLInput.display(url) : title
    }

    func load(_ url: URL) {
        showsStartPage = false
        pendingRestore = nil
        if self.url == nil { self.url = url }
        if PaywallRedirect.isArticle(url) { requestedArticle = (url, Date()); redirectRescues = 0 }
        let request = URLRequest(url: url)
        // Don't start before the ad / tracker lists are attached (they load from cache in a moment
        // after launch), but never hold a page back for more than a couple of seconds.
        ContentBlocker.shared.whenReady(timeout: 2) { [weak self] in
            guard let self else { return }
            ContentBlocker.shared.configure(self, for: url)
            self.webView.load(request)
        }
    }

    /// Restored from the last session: shows as that page, but loads only when the tab is opened.
    func restore(_ url: URL) {
        pendingRestore = url
        self.url = url
        showsStartPage = false
    }

    func activateIfNeeded() {
        if let url = pendingRestore { load(url) }
    }

    func submit(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        load(URLInput.resolve(t, engine: AppSettings.shared.searchEngine))
    }

    func reload() {
        if pendingRestore != nil { activateIfNeeded(); return }
        if url == nil { webView.scrollView.refreshControl?.endRefreshing(); return }
        webView.reload()
    }
    func stop() { webView.stopLoading() }
    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func toggleDesktopMode() {
        desktopMode.toggle()
        if let url { webView.load(URLRequest(url: url)) }
    }

    func zoom(by delta: CGFloat) { webView.pageZoom = max(0.5, min(3.0, webView.pageZoom + delta)) }
    func resetZoom() { webView.pageZoom = 1 }

    func showFindInPage() { webView.findInteraction?.presentFindNavigator(showingReplace: false) }

    func translate() {
        guard let url else { return }
        let lang = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        let encoded = SearchEngine.encode(url.absoluteString)
        if let t = URL(string: "https://translate.google.com/translate?sl=auto&tl=\(lang)&u=\(encoded)") { load(t) }
    }

    func captureThumbnail(completion: (() -> Void)? = nil) {
        guard !showsStartPage, webView.bounds.width > 0 else { completion?(); return }
        let cfg = WKSnapshotConfiguration()
        cfg.snapshotWidth = 390
        webView.takeSnapshot(with: cfg) { [weak self] image, _ in
            if let image { self?.thumbnail = image }
            completion?()
        }
    }

    // MARK: paywall engine
    func dispatch(_ message: [String: Any]) {
        webView.callAsyncJavaScript("return typeof __obertDispatch === 'function' ? await __obertDispatch(msg) : null",
                                    arguments: ["msg": message], in: nil, in: PaywallBridge.world) { _ in }
    }
    func unlockPaywall() { paywall = .working; dispatch(["type": "UNLOCK_NOW"]) }
    func readerView() { dispatch(["type": "UNLOCK_NOW", "reader": true]) }

    /// Runs JavaScript in Obert's isolated world and returns the result (nil on error).
    func evaluate(_ js: String, _ args: [String: Any] = [:]) async -> Any? {
        await withCheckedContinuation { (cont: CheckedContinuation<Any?, Never>) in
            webView.callAsyncJavaScript(js, arguments: args, in: nil, in: PaywallBridge.world) { result in
                switch result {
                case .success(let v): cont.resume(returning: v is NSNull ? nil : v)
                case .failure: cont.resume(returning: nil)
                }
            }
        }
    }

    /// Waits (up to `timeout` seconds) until the page has finished loading.
    func waitUntilLoaded(timeout: Double = 15) async {
        let start = Date()
        try? await Task.sleep(nanoseconds: 600_000_000)
        while (webView.isLoading || pendingRestore != nil) && Date().timeIntervalSince(start) < timeout {
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    /// "Hide an Element…": the next tap on the page picks what to hide on this site.
    func startElementPicker() {
        webView.callAsyncJavaScript("globalThis.ObertPicker && ObertPicker.start()", arguments: [:], in: nil, in: PaywallBridge.world) { _ in }
    }

    // MARK: reading list
    /// Adds the page to the Reading List and stores a clean offline copy of the article
    /// (the unlocked reader text when available, images inlined).
    func addToReadingList() {
        guard let url, !showsStartPage, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        let item = ReadingListStore.shared.add(url: url, title: title)
        Haptics.success()
        manager?.flash("Added to Reading List", systemImage: "eyeglasses")
        webView.callAsyncJavaScript("return (globalThis.PWR && PWR.readLaterSnapshot) ? await PWR.readLaterSnapshot() : null",
                                    arguments: [:], in: nil, in: PaywallBridge.world) { result in
            guard case .success(let value) = result, let d = value as? [String: Any],
                  let html = d["html"] as? String, !html.isEmpty else { return }
            ReadingListStore.shared.attachSnapshot(to: item.id, html: html, title: d["title"] as? String,
                                                   excerpt: d["excerpt"] as? String,
                                                   words: (d["words"] as? NSNumber)?.intValue ?? 0)
        }
    }

    /// Opens a Reading List item: the saved (already unlocked) copy if there is one, otherwise the live page.
    func openReadingItem(_ item: ReadingItem, live: Bool = false) {
        ReadingListStore.shared.setRead(item.id, true)
        if !live, let html = ReadingListStore.shared.savedHTML(for: item) {
            showsStartPage = false
            paywall = .none
            webView.loadHTMLString(html, baseURL: item.url)
        } else {
            load(item.url)
        }
    }

    // MARK: listen
    /// Reads the article aloud (the reader text when available, otherwise the page's main text).
    func listen() {
        let fallbackTitle = displayTitle
        let site = URLInput.bareHost(url) ?? ""
        webView.callAsyncJavaScript("return (globalThis.PWR && PWR.listenText) ? PWR.listenText() : null",
                                    arguments: [:], in: nil, in: PaywallBridge.world) { [weak self] result in
            var paragraphs: [String] = []
            var title = fallbackTitle
            var lang: String?
            if case .success(let value) = result, let d = value as? [String: Any] {
                paragraphs = d["paragraphs"] as? [String] ?? []
                if let t = d["title"] as? String, !t.isEmpty { title = t }
                lang = d["lang"] as? String
            }
            if paragraphs.isEmpty {
                self?.manager?.flash("Nothing to read aloud on this page", systemImage: "speaker.slash")
                return
            }
            SpeechPlayer.shared.start(title: title, site: site, paragraphs: paragraphs, language: lang)
        }
    }

    func startCleanReload(url: URL, prevLen: Int) {
        guard let host = url.host else { return }
        paywall = .working
        ContentBlocker.shared.cleanList(for: host) { [weak self] list in
            guard let self, let list else { return }
            self.webView.configuration.userContentController.add(list)
            self.activeCleanList = list
            self.cleanFlag = (url, Date(), prevLen)
            self.webView.reloadFromOrigin()
        }
    }

    func finishCleanReload() {
        cleanFlag = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.removeCleanList() }
    }

    private func removeCleanList() {
        guard let list = activeCleanList else { return }
        webView.configuration.userContentController.remove(list)
        activeCleanList = nil
    }

    // MARK: error page
    fileprivate func showError(_ error: NSError, for url: URL?) {
        let message = NetscapeBookmarks.escape(error.localizedDescription)
        let target = NetscapeBookmarks.escape(url?.absoluteString ?? "")
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>body{font:17px -apple-system,system-ui;margin:0;display:flex;min-height:90vh;align-items:center;justify-content:center;
        color:#1d1d1f;background:#f5f5f7;text-align:center;padding:24px}@media(prefers-color-scheme:dark){body{background:#000;color:#f5f5f7}}
        h1{font-size:22px;margin:.4em 0}p{color:#86868b;word-break:break-word}a{display:inline-block;margin-top:16px;padding:10px 22px;
        border-radius:12px;background:#f08c00;color:#fff;text-decoration:none;font-weight:600}</style></head>
        <body><div><div style="font-size:48px">⚠︎</div><h1>Can’t open this page</h1><p>\(message)</p><p>\(target)</p>
        <a href="\(target)">Try again</a></div></body></html>
        """
        webView.loadHTMLString(html, baseURL: nil)
    }
}

// MARK: - WKNavigationDelegate
extension BrowserTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        preferences.preferredContentMode = desktopMode ? .desktop : .mobile
        preferences.allowsContentJavaScript = AppSettings.shared.javaScriptEnabled
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences); return
        }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow, preferences); return
        }
        if ["http", "https", "about", "data", "blob", "file", "javascript"].contains(scheme) {
            if navigationAction.targetFrame?.isMainFrame == true, scheme == "http" || scheme == "https",
               handlePaywallRedirect(to: url, type: navigationAction.navigationType) {
                decisionHandler(.cancel, preferences); return
            }
            if navigationAction.targetFrame?.isMainFrame == true, scheme == "http" || scheme == "https" {
                ContentBlocker.shared.configure(self, for: url)   // per-site "blocking off" switch
            }
            if navigationAction.targetFrame?.isMainFrame == true, activeCleanList != nil,
               let host = url.host, host != cleanFlag?.url.host, cleanFlag == nil {
                removeCleanList()
            }
            decisionHandler(.allow, preferences)
            return
        }
        // tel:, mailto:, maps:, app links …
        UIApplication.shared.open(url)
        decisionHandler(.cancel, preferences)
    }

    /// Keeps you on the article when the site jumps to its "Subscribe" page by itself.
    /// Returns true when the navigation should be cancelled.
    private func handlePaywallRedirect(to url: URL, type: WKNavigationType) -> Bool {
        if type != .other {
            if PaywallRedirect.isArticle(url) { requestedArticle = (url, Date()); redirectRescues = 0 }
            return false
        }
        let settings = AppSettings.shared
        guard PaywallRedirect.isSubscriptionPage(url), settings.paywallMode != .off, redirectRescues < 3 else { return false }

        // 1. The article is on screen and its scripts try to leave: stay and unlock it here.
        if let current = webView.url, PaywallRedirect.isArticle(current), PaywallRedirect.sameSite(current, url),
           !settings.isExcluded(current), !webView.isLoading || current == requestedArticle?.url {
            redirectRescues += 1
            unlockPaywall()
            return true
        }
        // 2. Asking for the article got redirected (by the server or before it showed):
        //    fetch it without the site's cookies and show that instead.
        if let asked = requestedArticle, Date().timeIntervalSince(asked.at) < 20,
           PaywallRedirect.sameSite(asked.url, url), !settings.isExcluded(asked.url) {
            redirectRescues += 1
            paywall = .working
            let article = asked.url
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let page = await PaywallRedirect.fetchClean(article) {
                    self.webView.loadHTMLString(page.html, baseURL: page.finalURL)
                } else {
                    self.paywall = .failed
                    self.requestedArticle = nil
                    self.webView.load(URLRequest(url: url))   // couldn't get it: show what the site sent
                }
            }
            return true
        }
        return false
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if let http = navigationResponse.response as? HTTPURLResponse,
           let cd = http.value(forHTTPHeaderField: "Content-Disposition"), cd.lowercased().hasPrefix("attachment") {
            decisionHandler(.download); return
        }
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        DownloadManager.shared.attach(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        DownloadManager.shared.attach(download)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if cleanFlag == nil { paywall = .none }
        hasLoginForm = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
        if !isPrivate, let u = webView.url { HistoryStore.shared.record(url: u, title: webView.title ?? "") }
        manager?.saveSession()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        let e = error as NSError
        // cancelled / interrupted by a download or policy change: not an error for the user
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }
        let failing = (e.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        showError(e, for: failing)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }
}

// MARK: - WKUIDelegate
extension BrowserTab: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let manager else { return nil }
        let tab = manager.openTab(url: nil, configuration: configuration, isPrivate: isPrivate, select: true)
        tab.showsStartPage = false
        // WebKit gives the new tab the opener's content controller: its lists are already attached
        tab.appliedBlockers = appliedBlockers
        return tab.webView
    }

    func webViewDidClose(_ webView: WKWebView) { manager?.close(self) }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(AppSettings.shared.mediaAccess == .deny ? .deny : .prompt)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        if !UIApplication.present(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        if !UIApplication.present(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: frame.request.url?.host, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { [weak a] _ in completionHandler(a?.textFields?.first?.text) })
        if !UIApplication.present(a) { completionHandler(nil) }
    }

    func webView(_ webView: WKWebView, contextMenuConfigurationFor elementInfo: WKContextMenuElementInfo,
                 completionHandler: @escaping (UIContextMenuConfiguration?) -> Void) {
        guard let link = elementInfo.linkURL else { completionHandler(nil); return }
        let config = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] suggested in
            guard let self else { return nil }
            let newTab = UIAction(title: "Open in New Tab", image: UIImage(systemName: "plus.square.on.square")) { _ in
                self.manager?.openTab(url: link, isPrivate: self.isPrivate, select: !AppSettings.shared.openLinksInBackground)
            }
            let privateTab = UIAction(title: "Open in Private Tab", image: UIImage(systemName: "hand.raised")) { _ in
                self.manager?.openTab(url: link, isPrivate: true, select: true)
            }
            let copy = UIAction(title: "Copy Link", image: UIImage(systemName: "doc.on.doc")) { _ in
                ClipboardWatcher.copy(link)
            }
            let share = UIAction(title: "Share…", image: UIImage(systemName: "square.and.arrow.up")) { _ in
                ShareSheet.present([link])
            }
            let download = UIAction(title: "Download Linked File", image: UIImage(systemName: "arrow.down.circle")) { _ in
                self.webView.startDownload(using: URLRequest(url: link)) { DownloadManager.shared.attach($0) }
            }
            let bookmark = UIAction(title: "Add to Bookmarks", image: UIImage(systemName: "book")) { _ in
                BookmarkStore.shared.addLink(title: link.host ?? link.absoluteString, url: link)
            }
            return UIMenu(title: link.absoluteString, children: [newTab, privateTab, copy, share, bookmark, download])
        }
        completionHandler(config)
    }
}
