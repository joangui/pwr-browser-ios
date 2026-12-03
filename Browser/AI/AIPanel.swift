import SwiftUI
import WebKit
import Combine

// MARK: - Panel (what the AI button opens)

struct AIPanel: View {
    @ObservedObject var config = AIConfig.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false
    @State private var detent: PresentationDetent = .medium

    var body: some View {
        NavigationStack {
            Group {
                if !config.hasChosen {
                    AISetupView()
                } else if config.mode == .account {
                    AIWebPanel(provider: config.provider, detent: $detent)
                } else if !config.hasKey(for: config.provider) {
                    AIKeyForm(provider: config.provider, compact: true)
                } else {
                    AIChatView()
                }
            }
            .navigationTitle(config.hasChosen ? config.provider.name : "AI Assistant")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if config.hasChosen { providerMenu }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("Close")
                }
            }
            .sheet(isPresented: $showSettings) {
                NavigationStack { AISettingsView() }
            }
        }
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
        .onAppear { detent = (config.hasChosen && config.mode == .account) ? .large : .medium }
        .onChange(of: config.mode) { _, m in if m == .account { detent = .large } }
    }

    private var providerMenu: some View {
        Menu {
            if config.mode == .apiKey {
                Button { AIEngine.shared.newChat() } label: { Label("New Chat", systemImage: "square.and.pencil") }
            }
            Picker("Assistant", selection: $config.provider) {
                ForEach(AIProvider.allCases) { Text($0.name).tag($0) }
            }
            Picker("Connect with", selection: Binding(get: { config.mode }, set: { config.setMode($0, for: config.provider) })) {
                ForEach(AIMode.allCases) { Text($0.label).tag($0) }
            }
            Button { showSettings = true } label: { Label("AI Settings", systemImage: "gearshape") }
        } label: {
            Image(systemName: "sparkles").font(.system(size: 17, weight: .semibold))
        }
        .accessibilityLabel("AI options")
    }
}

// MARK: - First run: choose the assistant and how to connect

struct AISetupView: View {
    @ObservedObject var config = AIConfig.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 34, weight: .semibold)).foregroundStyle(.orange)
                    Text("Your AI, next to every page").font(.title2.bold())
                    Text("Ask about what you’re reading, get summaries and translations, compare coverage, or let the assistant open and read pages for you.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Choose your assistant").font(.headline)
                ForEach(AIProvider.allCases) { p in
                    Button { config.provider = p } label: {
                        HStack(spacing: 12) {
                            Image(systemName: config.provider == p ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(config.provider == p ? .orange : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.body.weight(.semibold))
                                Text(p.company).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                Text("Connect with").font(.headline).padding(.top, 4)
                modeCard(.account, title: "My \(config.provider.name) account",
                         detail: "Sign in with your usual account (free or paid plan). Obert puts the page you’re reading into the chat for you.")
                modeCard(.apiKey, title: "API key",
                         detail: "Works inside Obert: the assistant reads the page by itself and can search, open pages, read your tabs and highlight passages. Usage is billed by \(config.provider.company).")
                Button {
                    config.hasChosen = true
                } label: {
                    Text("Continue").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent).tint(.orange)
                .padding(.top, 6)
            }
            .padding(20)
        }
    }

    private func modeCard(_ m: AIMode, title: String, detail: String) -> some View {
        Button { config.setMode(m, for: config.provider) } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: config.mode == m ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(config.mode == m ? .orange : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - API key form (setup and settings)

struct AIKeyForm: View {
    let provider: AIProvider
    var compact = false
    @ObservedObject var config = AIConfig.shared
    @State private var key = ""
    @State private var working = false
    @State private var message: String?
    @State private var ok = false

    var body: some View {
        Form {
            Section {
                SecureField(provider.keyPlaceholder, text: $key)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text(config.hasKey(for: provider) && key.isEmpty ? "Check Connection" : "Save and Connect")
                        if working { Spacer(); ProgressView() }
                    }
                }
                .disabled(working || (key.isEmpty && !config.hasKey(for: provider)))
                if let message {
                    Label(message, systemImage: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(ok ? .green : .orange)
                }
            } header: {
                Text("\(provider.name) API key")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Stored only on this iPhone, in the Keychain. Requests go straight from Obert to \(provider.company).")
                    Button("Get a key from \(provider.company) →") {
                        TabManager.shared.openTab(url: provider.keyURL)
                        UIApplication.shared.dismissAllSheets()
                    }
                    .font(.footnote.weight(.semibold))
                }
            }
            if config.hasKey(for: provider) {
                Section("Model") {
                    let models = config.availableModels[provider] ?? []
                    if models.isEmpty {
                        LabeledContent("Using", value: config.model(for: provider))
                    } else {
                        Picker("Model", selection: Binding(get: { config.model(for: provider) },
                                                           set: { config.setModel($0, for: provider) })) {
                            ForEach(models, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                if !compact {
                    Section {
                        Button("Remove Key", role: .destructive) {
                            config.setKey(nil, for: provider); key = ""; message = nil
                        }
                    }
                }
            }
        }
        .task {
            if config.hasKey(for: provider), config.availableModels[provider] == nil { try? await config.connect(provider) }
        }
    }

    private func save() async {
        working = true
        defer { working = false }
        if !key.isEmpty { config.setKey(key, for: provider) }
        do {
            try await config.connect(provider)
            ok = true
            message = "Connected · using \(config.model(for: provider))"
            key = ""
        } catch {
            ok = false
            message = error.localizedDescription
        }
    }
}

// MARK: - Chat (API key mode)

struct AIChatView: View {
    @ObservedObject var engine = AIEngine.shared
    @ObservedObject var tabs = TabManager.shared
    @State private var input = ""
    @FocusState private var focused: Bool

    private let suggestions = [
        ("text.alignleft", "Summarize this page"),
        ("list.bullet", "What are the key points?"),
        ("questionmark.bubble", "Explain it simply"),
        ("character.book.closed", "Tradueix-ho al català"),
        ("magnifyingglass", "Find other coverage of this story"),
        ("checkmark.seal", "Is this source reliable?")
    ]

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if engine.items.isEmpty { emptyState }
                        ForEach(engine.items) { item in
                            AIBubble(item: item).id(item.id)
                        }
                        if engine.isWorking {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("Thinking…").font(.footnote).foregroundStyle(.secondary)
                            }
                            .padding(.leading, 4).id("working")
                        }
                    }
                    .padding(14)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: engine.items.count) { _, _ in
                    withAnimation {
                        if engine.isWorking { proxy.scrollTo("working", anchor: .bottom) }
                        else if let last = engine.items.last?.id { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            composer
        }
        .environment(\.openURL, OpenURLAction { url in
            TabManager.shared.openTab(url: url)
            return .handled
        })
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask about this page, or anything else. The assistant can also search, open pages and read your tabs.")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(suggestions, id: \.1) { s in
                Button { engine.send(s.1) } label: {
                    Label(s.1, systemImage: s.0)
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var composer: some View {
        VStack(spacing: 6) {
            if let tab = tabs.selected, !tab.showsStartPage {
                HStack(spacing: 6) {
                    Favicon(url: tab.url, size: 14)
                    Text(tab.displayTitle).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.caption).foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask about this page…", text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .submitLabel(.send)
                    .onSubmit(send)
                if engine.isWorking {
                    Button { engine.stop() } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 32)).foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Stop")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                            .foregroundStyle(input.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.orange)
                    }
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityLabel("Send")
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 10)
        .background(.bar)
    }

    private func send() {
        let t = input
        input = ""
        engine.send(t)
    }
}

struct AIBubble: View {
    let item: AIEngine.Item

    var body: some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(item.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .textSelection(.enabled)
            }
        case .assistant:
            Text(Self.markdown(item.text))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .tool:
            Label(item.text, systemImage: "wand.and.stars")
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
        case .error:
            Label(item.text, systemImage: "exclamationmark.triangle.fill")
                .font(.footnote).foregroundStyle(.orange)
        }
    }

    static func markdown(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
    }
}

// MARK: - Account mode: the provider's own website, signed in

/// One web view per provider, kept alive so the conversation survives closing the panel.
@MainActor
final class AIWebSessions: NSObject, ObservableObject, WKUIDelegate, WKNavigationDelegate {
    static let shared = AIWebSessions()

    struct LoadState: Equatable {
        var progress: Double = 0
        var loading = false
        var error: String?
    }

    @Published private(set) var state: [AIProvider: LoadState] = [:]
    private var views: [AIProvider: WKWebView] = [:]
    private var bag = Set<AnyCancellable>()

    func webView(for p: AIProvider) -> WKWebView {
        if let v = views[p] { return v }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()            // same sign-ins as Obert's tabs
        c.applicationNameForUserAgent = BrowserTab.safariAppName
        c.allowsInlineMediaPlayback = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = true
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 600), configuration: c)
        v.customUserAgent = BrowserTab.safariUserAgent
        v.uiDelegate = self
        v.navigationDelegate = self
        v.allowsBackForwardNavigationGestures = true
        if #available(iOS 16.4, *) { v.isInspectable = true }
        v.publisher(for: \.estimatedProgress).receive(on: DispatchQueue.main)
            .sink { [weak self] p2 in self?.update(p) { $0.progress = p2 } }.store(in: &bag)
        v.publisher(for: \.isLoading).receive(on: DispatchQueue.main)
            .sink { [weak self] l in self?.update(p) { $0.loading = l } }.store(in: &bag)
        views[p] = v
        v.load(URLRequest(url: p.webURL))
        return v
    }

    private func update(_ p: AIProvider, _ change: (inout LoadState) -> Void) {
        var s = state[p] ?? LoadState()
        change(&s)
        state[p] = s
    }

    private func provider(of webView: WKWebView) -> AIProvider? { views.first { $0.value === webView }?.key }

    /// Runs in its own script world: sites with strict security policies (Gemini) can't block it.
    private let world = WKContentWorld.world(name: "obert-ai")

    func reload(_ p: AIProvider) {
        update(p) { $0.error = nil }
        let v = webView(for: p)
        if v.url == nil { v.load(URLRequest(url: p.webURL)) } else { v.reload() }
    }

    func reset(_ p: AIProvider) {
        views[p]?.removeFromSuperview()
        views[p] = nil
        state[p] = nil
    }

    // Sign-in pop-ups (Google, Apple…) get a real window on top, so they can hand the sign-in
    // back to the page that opened them (loading them in place breaks that: "error logging you in").
    private var popups: [WKWebView] = []

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let popup = WKWebView(frame: UIScreen.main.bounds, configuration: configuration)
        popup.customUserAgent = BrowserTab.safariUserAgent
        popup.uiDelegate = self
        popup.navigationDelegate = self
        popups.append(popup)
        let vc = AIPopupController(webView: popup) { [weak self] in self?.closePopup(popup) }
        if !UIApplication.present(vc) { popups.removeAll { $0 === popup }; return nil }
        return popup
    }

    func webViewDidClose(_ webView: WKWebView) { closePopup(webView) }

    private func closePopup(_ webView: WKWebView) {
        guard popups.contains(where: { $0 === webView }) else { return }
        popups.removeAll { $0 === webView }
        var vc = UIApplication.topViewController
        while let c = vc, !(c is AIPopupController) { vc = c.presentingViewController }
        (vc as? AIPopupController)?.dismiss(animated: true)
    }

    // Links in answers open in a normal Obert tab; everything else (sign-in included) stays here.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url, let host = url.host?.lowercased(),
           !AIProvider.allCases.flatMap(\.accountDomains).contains(where: { host == $0 || host.hasSuffix("." + $0) }),
           !["google.com", "apple.com", "microsoft", "live.com", "auth0", "openai", "anthropic", "cloudflare"].contains(where: { host.contains($0) }) {
            TabManager.shared.openTab(url: url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let p = provider(of: webView) {
            update(p) { $0.error = nil }
            if let on = compact[p] { setCompact(on, for: p) }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(webView, error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(webView, error)
    }

    private func fail(_ webView: WKWebView, _ error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
        if e.domain == "WebKitErrorDomain" && (e.code == 102 || e.code == 204) { return }
        if let p = provider(of: webView) { update(p) { $0.error = e.localizedDescription } }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { webView.reload() }

    /// Puts text into the chat's message box and, if `send`, presses its send button
    /// (only ever because you tapped Send in Obert). Returns false if the box wasn't found.
    enum InsertResult { case sent, filled, signIn, noBox }

    // MARK: One conversation per page

    /// Which page (tab + address) each assistant's chat currently belongs to.
    private var currentPage: [AIProvider: String] = [:]
    /// The conversation started for a page, to come back to it.
    private var chats: [String: URL] = [:]

    private func isConversation(_ url: URL, _ p: AIProvider) -> Bool {
        guard url.host == p.webURL.host else { return false }
        let path = url.path
        switch p {
        case .claude: return path.hasPrefix("/chat/")
        case .chatgpt: return path.hasPrefix("/c/") || path.contains("/c/")
        case .gemini: return path.hasPrefix("/app/") && path.count > 6
        }
    }

    /// Opens the conversation that belongs to this page, or a fresh one for a page not asked about yet.
    func showChat(forPage page: String, provider p: AIProvider) {
        guard currentPage[p] != page else { return }
        let v = webView(for: p)
        if let old = currentPage[p], let u = v.url, isConversation(u, p) { chats["\(p.rawValue)|\(old)"] = u }
        currentPage[p] = page
        let target = chats["\(p.rawValue)|\(page)"] ?? p.webURL
        guard v.url != target else { return }
        if v.url == nil && v.isLoading && target == p.webURL { return }   // already opening a new chat
        v.load(URLRequest(url: target))
    }

    /// "New Chat" from the ⋯ menu: forget this page's conversation.
    func newChat(_ p: AIProvider) {
        if let page = currentPage[p] { chats["\(p.rawValue)|\(page)"] = nil }
        webView(for: p).load(URLRequest(url: p.webURL))
    }

    // MARK: Half-height view

    private var compact: [AIProvider: Bool] = [:]

    /// In the half-height panel, hides the site's own top bar and message box (Obert's box is right
    /// below) so the conversation gets the room, and keeps the newest message in view.
    func setCompact(_ on: Bool, for p: AIProvider) {
        compact[p] = on
        guard let v = views[p] else { return }
        v.callAsyncJavaScript(Self.compactJS, arguments: ["c": on, "b": false], in: nil, in: world, completionHandler: nil)
    }

    /// Obert's box is the one to type in (it adds the page). The site's own box is pushed below the
    /// visible area (see `boxHeight`), whatever its page looks like. "Use Claude's Own Box" in ⋯
    /// brings it back (attachments, voice…).
    @Published var useSiteBox = UserDefaults.standard.bool(forKey: "aiUseSiteBox") {
        didSet {
            UserDefaults.standard.set(useSiteBox, forKey: "aiUseSiteBox")
            for (p, on) in compact { setCompact(on, for: p) }
        }
    }

    /// Shown again for a moment when the text is in the site's box but Obert couldn't press send.
    @Published var revealSiteBox = false

    /// How tall the site's message box is, measured from the bottom of its page: the panel makes
    /// the web view that much taller and clips it, so the box sits just out of sight.
    func boxHeight(_ p: AIProvider) async -> CGFloat {
        guard let v = views[p], !v.isLoading || v.url != nil else { return 0 }
        let r: Any? = await withCheckedContinuation { cont in
            v.callAsyncJavaScript(Self.measureJS, arguments: [:], in: nil, in: world) { cont.resume(returning: try? $0.get()) }
        }
        return CGFloat((r as? NSNumber)?.doubleValue ?? 0)
    }

    private static let measureJS = """
    if (/login|signin|sign-in|auth|accounts\\./i.test(location.href)) return 0;
    const MSG = '[data-testid="user-message"], .font-claude-response, [data-message-author-role], user-query, model-response, [data-testid*="conversation-turn"]';
    const isMsg = e => !!(e.closest(MSG) || e.querySelector(MSG));
    const sels = ['div.ProseMirror[contenteditable="true"]', '#prompt-textarea', 'rich-textarea', '.ql-editor[contenteditable="true"]',
                  'div[contenteditable="true"][role="textbox"]', 'div[contenteditable="true"]', 'textarea'];
    let box = null;
    for (const s of sels) {
      box = [...document.querySelectorAll(s)].find(e => !isMsg(e) && e.getBoundingClientRect().height > 0);
      if (box) break;
    }
    if (!box) return 0;
    const H = innerHeight;
    let top = box.getBoundingClientRect().top;
    // Everything around the box that is pinned to the bottom (tool and model buttons, disclaimers).
    for (let e = box; e && e !== document.body && e !== document.documentElement; e = e.parentElement) {
      const r = e.getBoundingClientRect();
      if (r.height > H * 0.6 || isMsg(e)) break;
      if (r.bottom >= H - 120 && r.width >= innerWidth * 0.7) top = Math.min(top, r.top);
    }
    const cut = H - top + 8;
    return cut > 40 && cut < H * 0.85 ? Math.round(cut) : 0;
    """

    private static let compactJS = """
    const W = window;
    W.__obertCompact = c;
    W.__obertHideBox = b;
    if (!W.__obertHide) {
      const mark = (el, hide) => {
        if (hide) {
          if (!el.hasAttribute('data-obert-hid')) {
            el.setAttribute('data-obert-hid', el.style.getPropertyValue('display') || '');
            el.style.setProperty('display', 'none', 'important');
          }
        } else if (el.hasAttribute('data-obert-hid')) {
          const d = el.getAttribute('data-obert-hid');
          el.style.removeProperty('display');
          if (d) el.style.setProperty('display', d);
          el.removeAttribute('data-obert-hid');
        }
      };
      const MSG = '[data-testid="user-message"], .font-claude-response, [data-message-author-role], user-query, model-response, [data-testid*="conversation-turn"]';
      const isMsg = e => !!(e.closest(MSG) || e.querySelector(MSG));
      // The biggest box around `start` that still fits the limits.
      const grow = (start, maxH) => {
        let best = null;
        for (let e = start; e && e !== document.body; e = e.parentElement) {
          const r = e.getBoundingClientRect();
          if (r.height > maxH || isMsg(e)) break;
          if (r.width >= innerWidth * 0.7) best = e;
        }
        return best;
      };
      const targets = () => {
        const out = [];
        if (!W.__obertCompact) return out.concat(boxTargets());
        out.push(...[...document.querySelectorAll('header, [data-testid="page-header"], top-bar-actions')]
          .filter(e => e.hasAttribute('data-obert-hid') || (e.getBoundingClientRect().top < 120 && !isMsg(e))));
        // The site's own top bar: whatever sits at the very top, if it is a short bar of buttons.
        const top = document.elementFromPoint(innerWidth / 2, 6);
        const bar = top && grow(top, 130);
        if (bar && bar.getBoundingClientRect().top <= 6 && bar.querySelector('button, a')
            && (bar.innerText || '').length < 160) out.push(bar);
        return out.concat(boxTargets());
      };
      // The site's message box with its model / tool buttons.
      const boxTargets = () => {
        if (!W.__obertHideBox) return [];
        // Same search as when typing into it, so it's found on every page (new chat included).
        const sels = ['div.ProseMirror[contenteditable="true"]', '#prompt-textarea', 'rich-textarea', '.ql-editor[contenteditable="true"]',
                      'div[contenteditable="true"][role="textbox"]', 'div[contenteditable="true"]', 'textarea'];
        const out = [];
        for (const s of sels) {
          for (const box of document.querySelectorAll(s)) {
            if (isMsg(box)) continue;
            const hidden = box.closest('[data-obert-hid]');
            const form = hidden || grow(box, 340) || box.closest('fieldset, form, input-container, .input-area-container') || box.parentElement;
            if (form && !isMsg(form) && !out.includes(form)) out.push(form);
          }
          if (out.length) break;
        }
        return out;
      };
      W.__obertHide = () => {
        const auth = /login|signin|sign-in|auth|accounts\\./i.test(location.href);
        const want = (W.__obertPause || auth) ? [] : targets();
        document.querySelectorAll('[data-obert-hid]').forEach(e => { if (!want.includes(e)) mark(e, false); });
        want.forEach(e => mark(e, true));
      };
      W.__obertLatest = () => {
        const m = document.querySelectorAll('[data-testid="user-message"], .font-claude-response, [data-message-author-role], user-query, model-response');
        const last = m[m.length - 1];
        if (last) last.scrollIntoView({ block: 'end' });
      };
      // Throttled, not debounced: while an answer streams in the page never goes quiet,
      // and the site may put its box back meanwhile.
      let t = null;
      new MutationObserver(() => { if (!t) t = setTimeout(() => { t = null; W.__obertHide(); }, 150); })
        .observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['style', 'class', 'hidden'] });
      setInterval(() => W.__obertHide(), 1500);
      document.addEventListener('touchstart', () => { W.__obertFollowUntil = 0; }, { passive: true, capture: true });
      // Follow the answer while it is being written; stop once it stops growing (or on a touch).
      let lastLen = -1, still = 0;
      setInterval(() => {
        if (!W.__obertCompact || Date.now() > (W.__obertFollowUntil || 0)) return;
        const len = (document.body.innerText || '').length;
        still = len === lastLen ? still + 1 : 0;
        lastLen = len;
        if (still >= 4) { W.__obertFollowUntil = 0; return; }
        if (still === 0) W.__obertLatest();
      }, 800);
    }
    W.__obertHide();
    setTimeout(W.__obertLatest, 300);
    return true;
    """

    /// Finds the site's message box (not a message being edited, not something invisible).
    private static let findBoxJS = """
    const MSG = '[data-testid="user-message"], .font-claude-response, [data-message-author-role], user-query, model-response, [data-testid*="conversation-turn"]';
    const findBox = () => {
      const sels = ['div.ProseMirror[contenteditable="true"]', '#prompt-textarea', 'rich-textarea .ql-editor',
                    '.ql-editor[contenteditable="true"]', 'div[contenteditable="true"][role="textbox"]', 'div[contenteditable="true"]', 'textarea'];
      for (const s of sels) {
        const el = [...document.querySelectorAll(s)].find(e => !e.closest(MSG) && e.getBoundingClientRect().height > 0);
        if (el) return el;
      }
      return null;
    };
    const boxText = el => ((el && (el.tagName === 'TEXTAREA' ? el.value : el.innerText)) || '').trim();
    const sleep = ms => new Promise(r => setTimeout(r, ms));
    """

    /// Puts the text in the site's box. Returns 'typed', 'signin' or 'nobox'.
    private static let typeJS = findBoxJS + """
    window.__obertPause = true;
    if (/login|signin|sign-in|auth|accounts\\./i.test(location.href)) return 'signin';
    const el = findBox();
    if (!el) return 'nobox';
    el.focus();
    // One line: in these chat boxes a line break counts as Enter and would send only the question.
    const flat = t.replace(/[ \\t]*\\r?\\n(\\s*\\n)+[ \\t]*/g, ' ¶ ').replace(/[ \\t]*\\r?\\n[ \\t]*/g, ' / ');
    if (el.tagName === 'TEXTAREA') {
      const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
      setter.call(el, t);
      el.dispatchEvent(new Event('input', { bubbles: true }));
    } else {
      window.getSelection().selectAllChildren(el);
      let ok = false;
      try { ok = document.execCommand('insertText', false, flat); } catch (e) { /* fall through */ }
      if (!ok || !boxText(el)) {
        el.textContent = flat;
        el.dispatchEvent(new InputEvent('input', { bubbles: true }));
      }
    }
    return boxText(el) ? 'typed' : 'nobox';
    """

    /// Presses the site's send button once it's enabled (long texts take a moment), Enter as a last
    /// resort. Returns 'sent', 'stuck' (text still there) or 'empty' (nothing to send).
    private static let pressJS = findBoxJS + """
    const W = window;
    const finish = r => {
      W.__obertPause = (r === 'stuck');       // leave the site's box usable when the user has to tap send
      if (r === 'sent') W.__obertFollowUntil = Date.now() + 120000;
      if (W.__obertHide) setTimeout(W.__obertHide, 600);
      return r;
    };
    const el = findBox();
    if (!boxText(el)) return finish('empty');
    const buttons = ['#composer-submit-button', 'button[data-testid="send-button"]', 'button[aria-label="Send message"]',
                     'button[aria-label="Send Message"]', 'button.send-button', 'button[aria-label*="Send" i]',
                     'button[aria-label*="Enviar" i]', 'button[type="submit"]'];
    const usable = x => !x.disabled && x.getAttribute('aria-disabled') !== 'true' && x.getBoundingClientRect().width > 0;
    for (let i = 0; i < 25; i++) {
      for (const b of buttons) {
        const btn = [...document.querySelectorAll(b)].find(usable);
        if (btn) {
          btn.click();
          for (let j = 0; j < 10 && boxText(findBox()); j++) await sleep(150);
          return finish('sent');
        }
      }
      await sleep(200);
    }
    el.focus();
    el.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }));
    await sleep(500);
    return finish(boxText(findBox()) ? 'stuck' : 'sent');
    """

    private func run(_ js: String, _ args: [String: Any], in v: WKWebView) async -> String? {
        await withCheckedContinuation { cont in
            v.callAsyncJavaScript(js, arguments: args, in: nil, in: world) { r in
                cont.resume(returning: (try? r.get()) as? String)
            }
        }
    }

    func insert(_ text: String, into p: AIProvider, send: Bool) async -> InsertResult {
        let v = webView(for: p)
        // Typing and sending are separate steps, so a hiccup in one (the page re-drawing, a slow
        // send button) doesn't leave you pressing send twice.
        let typed = await run(Self.typeJS, ["t": text], in: v)
        var r: InsertResult
        if typed == "signin" {
            r = .signIn
        } else if !send {
            r = typed == "typed" ? .filled : .noBox
        } else {
            try? await Task.sleep(nanoseconds: 300_000_000)
            switch await run(Self.pressJS, [:], in: v) {
            case "sent": r = .sent
            case "stuck": r = .filled
            default: r = typed == "typed" ? .filled : .noBox
            }
        }
        if r == .noBox || r == .signIn {
            UIPasteboard.general.string = text
            ClipboardWatcher.shared.markHandled()
        }
        return r
    }
}

struct AIWebView: UIViewRepresentable {
    let provider: AIProvider
    func makeUIView(context: Context) -> UIView {
        let host = UIView()
        host.backgroundColor = .systemBackground
        attach(to: host)
        return host
    }
    func updateUIView(_ host: UIView, context: Context) {
        if host.subviews.first !== AIWebSessions.shared.webView(for: provider) { attach(to: host) }
    }
    private func attach(to host: UIView) {
        host.subviews.forEach { $0.removeFromSuperview() }
        let v = AIWebSessions.shared.webView(for: provider)
        v.removeFromSuperview()
        v.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(v)
        NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                                     v.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                                     v.topAnchor.constraint(equalTo: host.topAnchor),
                                     v.bottomAnchor.constraint(equalTo: host.bottomAnchor)])
    }
}

/// Account mode: the assistant's own chat site above, Obert's box below. Type anything — Obert adds
/// the page you're reading (unless you switch it off) and sends it to the chat.
struct AIWebPanel: View {
    let provider: AIProvider
    @Binding var detent: PresentationDetent
    @ObservedObject var tabs = TabManager.shared
    @ObservedObject var sessions = AIWebSessions.shared
    @ObservedObject var config = AIConfig.shared
    @State private var input = ""
    @State private var includePage = true
    @State private var note: String?
    @State private var attachToken = UUID()
    @State private var boxHeight: CGFloat = 0
    private var hiddenBox: CGFloat { sessions.useSiteBox || sessions.revealSiteBox ? 0 : boxHeight }
    @FocusState private var focused: Bool

    private var hasPage: Bool { !(tabs.selected?.showsStartPage ?? true) }
    private var load: AIWebSessions.LoadState { sessions.state[provider] ?? .init() }

    private let suggestions = ["Summarize this page", "What are the key points?", "Explain it simply",
                               "Tradueix-ho al català", "Is this source reliable?", "What's missing from this story?"]

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                GeometryReader { g in
                    AIWebView(provider: provider)
                        .id(attachToken)          // the same web view is also used by Settings › Sign In
                        .frame(width: g.size.width, height: g.size.height + hiddenBox, alignment: .top)
                }
                .clipped()
                if load.loading && load.progress < 1 {
                    ProgressView(value: load.progress).tint(.orange)
                }
                if let error = load.error { errorCard(error) }
            }
            composer
        }
        .overlay(alignment: .top) {
            if let note {
                Text(note).font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 10)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut, value: note)
        .animation(.easeInOut(duration: 0.2), value: compact)
        .onAppear {
            attachToken = UUID()
            sessions.setCompact(compact, for: provider)
        }
        .onChange(of: detent) { _, _ in sessions.setCompact(compact, for: provider) }
        .task(id: provider) {
            // Keep the site's box measured (it grows with long text, changes on a new chat…).
            // Resizing the web view makes the site lay itself out again, which can change the next
            // reading: only act on a height seen three times in a row, or the page bounces.
            var candidate: CGFloat = -1, seen = 0
            while !Task.isCancelled {
                let h = await sessions.boxHeight(provider)
                if abs(h - candidate) <= 6 { seen += 1 } else { candidate = h; seen = 1 }
                let change = candidate - boxHeight
                let worth = change > 6 || change < -40 || (candidate == 0 && boxHeight > 0)
                if seen >= 3 && worth {
                    var t = Transaction(); t.disablesAnimations = true
                    withTransaction(t) { boxHeight = candidate }
                }
                try? await Task.sleep(nanoseconds: 800_000_000)
            }
        }
        .task(id: tabs.selectedID) {
            // A new conversation for each page (and each tab); going back to a page brings its chat back.
            guard let tab = tabs.selected else { return }
            for await url in tab.$url.values {
                var key = tab.id.uuidString + "|"
                if tab.showsStartPage || url == nil { key += "start" }
                else if var c = url.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) {
                    c.fragment = nil
                    key += c.string ?? ""
                }
                sessions.showChat(forPage: key, provider: provider)
            }
        }
    }

    /// Half-height panel: no room for the site's own top bar or the suggestion chips.
    private var compact: Bool { detent != .large }

    private func errorCard(_ error: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 30)).foregroundStyle(.orange)
            Text("\(provider.name) didn’t load").font(.headline)
            Text(error).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack {
                Button("Try Again") { sessions.reload(provider) }.buttonStyle(.borderedProminent).tint(.orange)
                Button("Open in a Tab") { openInTab() }.buttonStyle(.bordered)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .background(Color(.systemBackground))
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if !compact { chips }
            HStack(alignment: .bottom, spacing: 8) {
                Button { includePage.toggle() } label: {
                    Image(systemName: includePage && hasPage ? "doc.text.fill" : "doc.text")
                        .font(.system(size: 18))
                        .foregroundStyle(includePage && hasPage ? Color.orange : Color.secondary)
                        .frame(width: 34, height: 38)
                }
                .disabled(!hasPage)
                .accessibilityLabel(includePage ? "Page included" : "Page not included")
                TextField(hasPage && includePage ? "Ask anything about this page…" : "Message \(provider.name)…",
                          text: $input, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Button { let t = input; input = ""; Task { await send(t) } } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                        .foregroundStyle(input.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondary : Color.orange)
                }
                .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
                .accessibilityLabel("Send")
                Menu {
                    Button { sessions.newChat(provider) } label: { Label("New Chat", systemImage: "square.and.pencil") }
                    Toggle(isOn: $sessions.useSiteBox) { Label("Use \(provider.name)’s Own Box", systemImage: "character.cursor.ibeam") }
                    Button { sessions.reload(provider) } label: { Label("Reload \(provider.name)", systemImage: "arrow.clockwise") }
                    Button { openInTab() } label: { Label("Open \(provider.name) in a Tab", systemImage: "safari") }
                    Button { Task { await askInApp() } } label: { Label("Ask in the \(provider.name) App", systemImage: "arrow.up.forward.app") }
                    Button { config.setMode(.apiKey, for: provider) } label: { Label("Use an API Key Instead", systemImage: "key") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 22)).foregroundStyle(.secondary).frame(width: 30, height: 38)
                }
            }
            .padding(.horizontal, 10)
        }
        .padding(.top, 8).padding(.bottom, 10)
        .background(.bar)
    }

    private var chips: some View {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(suggestions, id: \.self) { s in
                        Button { Task { await send(s) } } label: {
                            Text(s).font(.footnote.weight(.medium))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Color(.secondarySystemBackground), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(!hasPage)
                    }
                }
                .padding(.horizontal, 12)
            }
    }

    /// Sends the question (and the page) to the provider's own app, or its site in a tab.
    private func askInApp() async {
        var q = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { q = "Summarize this page" }
        if includePage, let tab = tabs.selected, !tab.showsStartPage, let url = tab.url {
            q += "\n\n\(tab.displayTitle)\n\(url.absoluteString)"
            if let ctx = await AITools.pageContext(tab, max: 3000), let body = ctx["text"] as? String, !body.isEmpty { q += "\n\n\(body)" }
        }
        UIPasteboard.general.string = q
        ClipboardWatcher.shared.markHandled()
        var c: URLComponents
        switch provider {
        case .claude: c = URLComponents(string: "https://claude.ai/new")!; c.queryItems = [URLQueryItem(name: "q", value: q)]
        case .chatgpt: c = URLComponents(string: "https://chatgpt.com/")!; c.queryItems = [URLQueryItem(name: "q", value: q)]
        case .gemini: c = URLComponents(string: "https://gemini.google.com/app")!
        }
        guard let url = c.url else { return }
        let opened = await UIApplication.shared.open(url, options: [.universalLinksOnly: true])
        if !opened { TabManager.shared.openTab(url: url); UIApplication.shared.dismissAllSheets() }
    }

    private func openInTab() {
        TabManager.shared.openTab(url: provider.webURL)
        UIApplication.shared.dismissAllSheets()
    }

    private func send(_ request: String) async {
        let ask = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ask.isEmpty else { return }
        focused = false
        var text = ask
        if includePage, let tab = tabs.selected, let ctx = await AITools.pageContext(tab, max: 15000) {
            text += "\n\n--- About the page I'm viewing right now (answer using it) ---\nPage: \(ctx["title"] as? String ?? tab.displayTitle)\n\(ctx["url"] as? String ?? "")\n"
            if let sel = ctx["selection"] as? String, !sel.isEmpty { text += "\nSelected text: \"\(sel)\"\n" }
            if let body = ctx["text"] as? String, !body.isEmpty { text += "\n\(body)" }
        }
        sessions.revealSiteBox = false
        switch await AIWebSessions.shared.insert(text, into: provider, send: true) {
        case .sent: note = nil
        case .filled:
            sessions.revealSiteBox = true
            note = "Added to the message — tap send in \(provider.name)"
        case .signIn: note = "Sign in to \(provider.name) above first (your question is copied)"
        case .noBox: note = "\(provider.name) isn’t ready yet — question copied, paste it in its box"
        }
        if note != nil {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            note = nil
        }
    }
}

// MARK: - Settings › AI Assistant

struct AISettingsView: View {
    @ObservedObject var config = AIConfig.shared
    @State private var confirmSignOut = false

    var body: some View {
        Form {
            Section {
                Picker("Assistant", selection: $config.provider) {
                    ForEach(AIProvider.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                Picker("Connect with", selection: Binding(get: { config.mode }, set: { config.setMode($0, for: config.provider); config.hasChosen = true })) {
                    ForEach(AIMode.allCases) { Text($0.label).tag($0) }
                }
            } footer: {
                Text(config.mode == .account
                     ? "Uses \(config.provider.name)’s website with your own account. “Add This Page” puts the article into your message."
                     : "Chat inside Obert: the assistant reads the current page and can search the web, open pages, read your tabs and highlight passages.")
            }
            if config.mode == .account {
                Section {
                    NavigationLink {
                        AISignInView(provider: config.provider)
                            .navigationTitle("Sign in to \(config.provider.name)")
                            .navigationBarTitleDisplayMode(.inline)
                            .ignoresSafeArea(edges: .bottom)
                            .onDisappear { AIWebSessions.shared.reload(config.provider) }
                    } label: {
                        Label("Sign In to \(config.provider.name)", systemImage: "person.crop.circle")
                    }
                    Button("Sign Out of \(config.provider.name)", role: .destructive) { confirmSignOut = true }
                } footer: {
                    Text("Your sign-in is kept in Obert like any website’s. If Google sign-in fails, use “Continue with email” (you get a code by email).")
                }
            } else {
                Section {
                    NavigationLink {
                        AIKeyForm(provider: config.provider)
                            .navigationTitle("\(config.provider.name) API Key")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        LabeledContent("API Key", value: config.hasKey(for: config.provider) ? "Added" : "Not set")
                    }
                    if config.hasKey(for: config.provider) {
                        LabeledContent("Model", value: config.model(for: config.provider))
                    }
                }
            }
        }
        .navigationTitle("AI Assistant")
        .navigationBarTitleDisplayMode(.inline)
        .id(config.keyVersion)
        .confirmationDialog("Sign out of \(config.provider.name)?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) { Task { await config.signOutOfWebsite(config.provider) } }
        }
    }
}

// MARK: - Settings › Open Links from Other Apps

struct OpenLinksHelpView: View {
    var body: some View {
        List {
            Section {
                Label("Copy a link anywhere (WhatsApp, X, Mail…), open Obert, and tap **Paste** on the “Link you copied” card.", systemImage: "link")
            } header: {
                Text("Quickest")
            }
            Section {
                Text("1. Open the **Shortcuts** app › **+**.")
                Text("2. Add the action **Open in Obert** (search “Obert”).")
                Text("3. Tap ⓘ (or the shortcut’s name) › turn on **Show in Share Sheet**, and set it to receive **URLs** and **Text**.")
                Text("4. In the action, set **Link** to **Shortcut Input**.")
                Text("5. Name it “Obert”. Now **Share › Obert** in any app opens the link here.")
                Button {
                    if let u = URL(string: "shortcuts://") { UIApplication.shared.open(u) }
                } label: {
                    Label("Open Shortcuts", systemImage: "arrow.up.forward.app")
                }
            } header: {
                Text("From any app’s Share button (1 minute, once)")
            } footer: {
                Text("Obert can’t be your default browser with a free Apple ID, so this is the fastest way to send links to it. Siri works too: “Open a link in Obert”.")
            }
            Section {
                Text("obert://open?url=https://…").font(.footnote.monospaced())
            } header: {
                Text("For automations")
            }
        }
        .navigationTitle("Open Links from Other Apps")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension UIApplication {
    /// Closes every sheet (used after opening a page from inside settings).
    func dismissAllSheets() {
        let root = connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.first
        root?.dismiss(animated: true)
    }
}

/// Window for sign-in pop-ups opened by the assistant's website.
final class AIPopupController: UIViewController {
    private let webView: WKWebView
    private let onDone: () -> Void

    init(webView: WKWebView, onDone: @escaping () -> Void) {
        self.webView = webView
        self.onDone = onDone
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let bar = UINavigationBar()
        bar.translatesAutoresizingMaskIntoConstraints = false
        let item = UINavigationItem(title: "Sign In")
        item.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true) { self?.onDone() }
        })
        bar.items = [item]
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.topAnchor.constraint(equalTo: bar.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
}

/// Sign-in page in its own web view (same cookies as the panel), so it never takes the panel's view away.
struct AISignInView: UIViewRepresentable {
    let provider: AIProvider
    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.applicationNameForUserAgent = BrowserTab.safariAppName
        c.preferences.javaScriptCanOpenWindowsAutomatically = true
        let v = WKWebView(frame: .zero, configuration: c)
        v.customUserAgent = BrowserTab.safariUserAgent
        v.uiDelegate = AIWebSessions.shared          // sign-in pop-ups
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: provider.webURL))
        return v
    }
    func updateUIView(_ v: WKWebView, context: Context) {}
}
