import Foundation
import WebKit
import Combine

@MainActor
final class TabManager: ObservableObject {
    static let shared = TabManager()

    @Published private(set) var tabs: [BrowserTab] = []
    @Published private(set) var privateTabs: [BrowserTab] = []
    @Published var selectedID: UUID?

    var allTabs: [BrowserTab] { tabs + privateTabs }
    var selected: BrowserTab? { allTabs.first { $0.id == selectedID } }
    var isPrivateMode: Bool { selected?.isPrivate ?? false }

    private init() {
        restoreSession()
        if tabs.isEmpty { openTab(select: true) }
    }

    func tab(for webView: WKWebView) -> BrowserTab? { allTabs.first { $0.webView === webView } }

    @discardableResult
    func openTab(url: URL? = nil, configuration: WKWebViewConfiguration? = nil, isPrivate: Bool = false,
                 select: Bool = true, afterCurrent: Bool = true) -> BrowserTab {
        let tab = BrowserTab(configuration: configuration, isPrivate: isPrivate)
        tab.manager = self
        if isPrivate {
            privateTabs.append(tab)
        } else if afterCurrent, let cur = selected, !cur.isPrivate, let i = tabs.firstIndex(where: { $0.id == cur.id }) {
            tabs.insert(tab, at: i + 1)
        } else {
            tabs.append(tab)
        }
        if let url { tab.load(url) }
        if select { selectedID = tab.id }
        saveSession()
        return tab
    }

    func select(_ tab: BrowserTab) { selectedID = tab.id }

    func close(_ tab: BrowserTab) {
        tab.webView.stopLoading()
        let list = tab.isPrivate ? privateTabs : tabs
        guard let i = list.firstIndex(where: { $0.id == tab.id }) else { return }
        if tab.isPrivate { privateTabs.remove(at: i) } else { tabs.remove(at: i) }
        if selectedID == tab.id {
            let remaining = tab.isPrivate ? privateTabs : tabs
            if !remaining.isEmpty {
                selectedID = remaining[min(i, remaining.count - 1)].id
            } else if tab.isPrivate, let last = tabs.last {
                selectedID = last.id
            } else {
                openTab(isPrivate: tab.isPrivate)
            }
        }
        if tabs.isEmpty && !(selected?.isPrivate ?? false) { openTab() }
        saveSession()
    }

    func closeAll(isPrivate: Bool) {
        if isPrivate {
            privateTabs.removeAll()
            if selected == nil { selectedID = tabs.last?.id }
        } else {
            tabs.removeAll()
            openTab()
        }
        saveSession()
    }

    /// obert://open?url=https://…  ·  obert://https://…  ·  plain http(s) URLs
    func handleIncoming(_ url: URL) {
        var target: URL?
        if url.scheme == "obert" {
            if let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
               let q = c.queryItems?.first(where: { $0.name == "url" })?.value {
                target = URL(string: q)
            } else {
                let rest = url.absoluteString.replacingOccurrences(of: "obert://", with: "")
                target = URL(string: rest.hasPrefix("http") ? rest : "https://" + rest)
            }
        } else if url.scheme == "http" || url.scheme == "https" {
            target = url
        }
        guard let target else { return }
        if let cur = selected, cur.showsStartPage, cur.url == nil { cur.load(target) } else { openTab(url: target) }
    }

    // MARK: session restore (normal tabs only)
    func saveSession() {
        let urls = tabs.compactMap { $0.url?.absoluteString }
        let idx = tabs.firstIndex { $0.id == selectedID } ?? max(0, urls.count - 1)
        UserDefaults.standard.set(urls, forKey: "session.urls")
        UserDefaults.standard.set(idx, forKey: "session.index")
    }

    private func restoreSession() {
        guard AppSettings.shared.restoreTabs,
              let urls = UserDefaults.standard.stringArray(forKey: "session.urls"), !urls.isEmpty else { return }
        for s in urls.prefix(30) {
            guard let u = URL(string: s) else { continue }
            let tab = BrowserTab(isPrivate: false)
            tab.manager = self
            tab.load(u)
            tabs.append(tab)
        }
        let idx = UserDefaults.standard.integer(forKey: "session.index")
        selectedID = tabs.indices.contains(idx) ? tabs[idx].id : tabs.last?.id
    }
}
