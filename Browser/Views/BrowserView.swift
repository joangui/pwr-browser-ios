import SwiftUI
import WebKit

enum BrowserSheet: String, Identifiable {
    case bookmarks, readingList, history, downloads, settings, addBookmark, ai, discover
    var id: String { rawValue }
}

struct BrowserView: View {
    @EnvironmentObject var tabs: TabManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var speech: SpeechPlayer
    @State private var editing = false
    @State private var showTabs = false
    @State private var sheet: BrowserSheet?
    @State private var didHandleLaunchArgs = false

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            if let tab = tabs.selected {
                VStack(spacing: 0) {
                    if settings.addressBar == .top {
                        TopAddressBar(tab: tab, editing: $editing)
                    }
                    TabContentView(tab: tab)
                        .id(tab.id)
                        .overlay(alignment: .bottom) {
                            if speech.isActive {
                                ListenBar().transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                        }
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: speech.isActive)
                    BottomBar(tab: tab, editing: $editing, showTabs: $showTabs, sheet: $sheet)
                }
                if editing {
                    AddressEditor(tab: tab, isPresented: $editing)
                        .transition(.opacity)
                        .zIndex(2)
                }
            }
            if showTabs {
                TabSwitcher(isPresented: $showTabs)
                    .transition(.asymmetric(insertion: .scale(scale: 1.08).combined(with: .opacity), removal: .opacity))
                    .zIndex(3)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: editing)
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: showTabs)
        .sheet(item: $sheet) { s in
            switch s {
            case .bookmarks: LibraryView(initial: .bookmarks, onOpen: open)
            case .readingList: LibraryView(initial: .readingList, onOpen: open)
            case .history: LibraryView(initial: .history, onOpen: open)
            case .downloads: LibraryView(initial: .downloads, onOpen: open)
            case .settings: SettingsView()
            case .addBookmark: AddBookmarkView(title: tabs.selected?.title ?? "", url: tabs.selected?.url)
            case .ai:
                AIPanel()
            case .discover:
                NavigationStack {
                    DiscoverSettingsView()
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { sheet = nil } } }
                }
            }
        }
        .overlay(alignment: .top) {
            if let item = downloads.lastFinished {
                DownloadToast(item: item) { downloads.lastFinished = nil; sheet = .downloads }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(nanoseconds: 4_000_000_000)
                        downloads.lastFinished = nil
                    }
            }
        }
        .animation(.easeInOut, value: downloads.lastFinished?.id)
        .overlay(alignment: .top) {
            if let flash = tabs.flashMessage {
                FlashToast(message: flash)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: flash.id) {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        if tabs.flashMessage?.id == flash.id { tabs.flashMessage = nil }
                    }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: tabs.flashMessage?.id)
        .onAppear(perform: handleLaunchArguments)
        .onChange(of: tabs.requestedSheet) { _, wanted in
            guard let wanted else { return }
            sheet = wanted
            tabs.requestedSheet = nil
        }
    }

    private func open(_ url: URL, newTab: Bool) {
        sheet = nil
        if newTab { tabs.openTab(url: url, isPrivate: tabs.isPrivateMode) } else { tabs.selected?.load(url) }
    }

    /// Launch arguments used by the automated screenshot run (and handy for testing).
    private func handleLaunchArguments() {
        guard !didHandleLaunchArgs else { return }
        didHandleLaunchArgs = true
        let args = ProcessInfo.processInfo.arguments
        func value(_ key: String) -> String? {
            guard let i = args.firstIndex(of: key), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let extra = value("-extraTabs") {
            for s in extra.split(separator: ",") { if let u = URL(string: String(s)) { tabs.openTab(url: u, select: false) } }
        }
        if let s = value("-openURL"), let u = URL(string: s) { tabs.selected?.load(u) }
        if args.contains("-showTabs") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) {
                tabs.selected?.captureThumbnail { showTabs = true }
            }
        }
        if args.contains("-showSettings") { sheet = .settings }
        if args.contains("-showBookmarks") { sheet = .bookmarks }
        if let i = args.firstIndex(of: "-aiAccount"), i + 1 < args.count, let p = AIProvider(rawValue: args[i + 1]) {
            AIConfig.shared.provider = p
            AIConfig.shared.setMode(.account, for: p)
            AIConfig.shared.hasChosen = true
        }
        if args.contains("-showAI") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { sheet = .ai } }
        if args.contains("-demoReadingList") {
            let demo = [("http://127.0.0.1:8080/jsonld", "The quiet return of the night train"),
                        ("https://en.wikipedia.org/wiki/Barcelona", "Barcelona"),
                        ("https://en.wikipedia.org/wiki/Catalan_language", "Catalan language")]
            for (u, t) in demo.reversed() { if let url = URL(string: u) { ReadingListStore.shared.add(url: url, title: t) } }
        }
        if args.contains("-demoDiscover") {
            DiscoverStore.shared.follow("Barcelona")
            settings.discoverEnabled = true
            tabs.openTab()
        }
        if args.contains("-showDiscoverSettings") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sheet = .discover } }
        if args.contains("-showReadingList") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { sheet = .readingList } }
        if args.contains("-listen") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { tabs.selected?.listen() }
        }
        if args.contains("-editAddress") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { editing = true } }
    }
}

struct TabContentView: View {
    @ObservedObject var tab: BrowserTab
    var body: some View {
        ZStack {
            WebViewContainer(webView: tab.webView)
                .opacity(tab.showsStartPage ? 0 : 1)
            if tab.showsStartPage {
                StartPage(tab: tab)
            }
        }
    }
}

struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .systemBackground
        attach(to: v)
        return v
    }

    func updateUIView(_ v: UIView, context: Context) {
        if webView.superview !== v { attach(to: v) }
    }

    private func attach(to v: UIView) {
        webView.removeFromSuperview()
        webView.translatesAutoresizingMaskIntoConstraints = false
        v.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: v.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            webView.topAnchor.constraint(equalTo: v.topAnchor),
            webView.bottomAnchor.constraint(equalTo: v.bottomAnchor)
        ])
    }
}

struct FlashToast: View {
    let message: FlashMessage
    var body: some View {
        Label(message.text, systemImage: message.systemImage)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .padding(.top, 6)
    }
}

struct DownloadToast: View {
    @ObservedObject var item: DownloadItem
    let onTap: () -> Void
    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.title3).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Download complete").font(.subheadline.weight(.semibold))
                    Text(item.filename).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .padding(.horizontal, 16).padding(.top, 6)
        }
        .buttonStyle(.plain)
    }
}
