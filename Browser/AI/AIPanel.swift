import SwiftUI
import WebKit

// MARK: - Panel (what the AI button opens)

struct AIPanel: View {
    @ObservedObject var config = AIConfig.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            Group {
                if !config.hasChosen {
                    AISetupView()
                } else if config.mode == .account {
                    AIWebPanel(provider: config.provider)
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
final class AIWebSessions: NSObject, WKUIDelegate, WKNavigationDelegate {
    static let shared = AIWebSessions()
    private var views: [AIProvider: WKWebView] = [:]

    func webView(for p: AIProvider) -> WKWebView {
        if let v = views[p] { return v }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .default()
        c.applicationNameForUserAgent = BrowserTab.safariAppName
        c.allowsInlineMediaPlayback = true
        let v = WKWebView(frame: .zero, configuration: c)
        v.customUserAgent = BrowserTab.safariUserAgent
        v.uiDelegate = self
        v.navigationDelegate = self
        v.allowsBackForwardNavigationGestures = true
        v.load(URLRequest(url: p.webURL))
        views[p] = v
        return v
    }

    func reset(_ p: AIProvider) {
        views[p]?.removeFromSuperview()
        views[p] = nil
    }

    // Sign-in pop-ups (Google, Apple…) open in the same view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    // Links the assistant gives open in a normal Obert tab.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame == true,
           let url = navigationAction.request.url, let host = url.host?.lowercased(),
           !AIProvider.allCases.flatMap(\.accountDomains).contains(where: { host == $0 || host.hasSuffix("." + $0) }),
           !host.contains("google.com"), !host.contains("apple.com"), !host.contains("microsoft") {
            TabManager.shared.openTab(url: url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    /// Puts text into the chat's message box (as if typed), or copies it if the box can't be found.
    func insert(_ text: String, into p: AIProvider) async -> Bool {
        let js = """
        const sels = ['div.ProseMirror[contenteditable="true"]', '#prompt-textarea', 'rich-textarea .ql-editor',
                      '.ql-editor[contenteditable="true"]', 'div[contenteditable="true"][role="textbox"]', 'div[contenteditable="true"]', 'textarea'];
        let el = null;
        for (const s of sels) { el = document.querySelector(s); if (el) break; }
        if (!el) return false;
        el.focus();
        if (el.tagName === 'TEXTAREA') {
          const setter = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;
          setter.call(el, (el.value ? el.value + '\\n\\n' : '') + t);
          el.dispatchEvent(new Event('input', { bubbles: true }));
          return true;
        }
        const sel = window.getSelection();
        sel.selectAllChildren(el); sel.collapseToEnd();
        if (!document.execCommand('insertText', false, t)) {
          el.textContent += t;
          el.dispatchEvent(new InputEvent('input', { bubbles: true }));
        }
        return true;
        """
        let v = webView(for: p)
        let ok: Bool = await withCheckedContinuation { cont in
            v.callAsyncJavaScript(js, arguments: ["t": text], in: nil, in: .page) { result in
                cont.resume(returning: (try? result.get()) as? Bool ?? false)
            }
        }
        if !ok {
            UIPasteboard.general.string = text
            ClipboardWatcher.shared.markHandled()
        }
        return ok
    }
}

struct AIWebView: UIViewRepresentable {
    let provider: AIProvider
    func makeUIView(context: Context) -> UIView {
        let host = UIView()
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

struct AIWebPanel: View {
    let provider: AIProvider
    @ObservedObject var tabs = TabManager.shared
    @State private var note: String?

    var body: some View {
        VStack(spacing: 0) {
            AIWebView(provider: provider)
            HStack(spacing: 10) {
                Button { Task { await addPage(prompt: nil) } } label: {
                    Label("Add This Page", systemImage: "doc.text").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).tint(.orange)
                Menu {
                    Button("Summarize this page") { Task { await addPage(prompt: "Summarize this article in a few bullet points:") } }
                    Button("Key points and what's missing") { Task { await addPage(prompt: "What are the key points of this article, and what context is missing?") } }
                    Button("Explain it simply") { Task { await addPage(prompt: "Explain this article simply:") } }
                    Button("Tradueix-ho al català") { Task { await addPage(prompt: "Tradueix aquest article al català:") } }
                } label: {
                    Label("Ask…", systemImage: "sparkles").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)
                Spacer()
                Button { AIWebSessions.shared.webView(for: provider).reload() } label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("Reload")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.bar)
            .disabled(tabs.selected?.showsStartPage ?? true)
        }
        .overlay(alignment: .top) {
            if let note {
                Text(note).font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut, value: note)
    }

    private func addPage(prompt: String?) async {
        guard let tab = tabs.selected, let ctx = await AITools.pageContext(tab, max: 15000) else { return }
        var text = prompt.map { $0 + "\n\n" } ?? ""
        text += "\(ctx["title"] as? String ?? tab.displayTitle)\n\(ctx["url"] as? String ?? "")\n"
        if let sel = ctx["selection"] as? String, !sel.isEmpty { text += "\nSelected: \"\(sel)\"\n" }
        if let body = ctx["text"] as? String, !body.isEmpty { text += "\n\(body)" }
        let inserted = await AIWebSessions.shared.insert(text, into: provider)
        note = inserted ? "Page added to the message — tap send" : "Copied — paste it into the message box"
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        note = nil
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
                        AIWebView(provider: config.provider)
                            .navigationTitle("Sign in to \(config.provider.name)")
                            .navigationBarTitleDisplayMode(.inline)
                            .ignoresSafeArea(edges: .bottom)
                    } label: {
                        Label("Sign In to \(config.provider.name)", systemImage: "person.crop.circle")
                    }
                    Button("Sign Out of \(config.provider.name)", role: .destructive) { confirmSignOut = true }
                } footer: {
                    Text("Your sign-in is kept in Obert like any website’s.")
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
