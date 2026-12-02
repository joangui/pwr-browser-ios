import Foundation
import WebKit
import Combine

@MainActor
final class TabManager: ObservableObject {
    static let shared = TabManager()

    @Published private(set) var tabs: [BrowserTab] = []
    @Published private(set) var privateTabs: [BrowserTab] = []
    @Published var selectedID: UUID? {
        didSet {
            selected?.lastActive = Date()
            selected?.activateIfNeeded()
        }
    }
    /// Recently closed normal tabs, newest first (kept across launches).
    @Published private(set) var recentlyClosed: [ClosedTab] = []
    /// The last closed tab object, so "Undo" brings it back with its back/forward history.
    private var undoStash: (record: ClosedTab, tab: BrowserTab)?
    /// Short confirmation shown at the top of the browser ("Added to Reading List").
    @Published var flashMessage: FlashMessage?
    /// Lets any view open one of the browser's sheets (Settings, AI…).
    @Published var requestedSheet: BrowserSheet?

    func flash(_ text: String, systemImage: String) { flashMessage = FlashMessage(text: text, systemImage: systemImage) }

    var allTabs: [BrowserTab] { tabs + privateTabs }
    var selected: BrowserTab? { allTabs.first { $0.id == selectedID } }
    var isPrivateMode: Bool { selected?.isPrivate ?? false }

    private init() {
        recentlyClosed = JSONStore.load([ClosedTab].self, from: Self.closedFile) ?? []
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
        if let url {
            tab.load(url)
        } else if configuration == nil, !isPrivate, AppSettings.shared.newTabsOpenHomepage, let home = AppSettings.shared.homepageURL {
            tab.load(home)
        }
        if select { selectedID = tab.id }
        saveSession()
        return tab
    }

    func select(_ tab: BrowserTab) { selectedID = tab.id }

    @discardableResult
    func close(_ tab: BrowserTab) -> ClosedTab? {
        tab.webView.stopLoading()
        let list = tab.isPrivate ? privateTabs : tabs
        guard let i = list.firstIndex(where: { $0.id == tab.id }) else { return nil }
        let record = remember(tab, index: i)
        if let record { undoStash = (record, tab) }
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
        return record
    }

    /// Closes every tab in the same list (normal or private) except `keep`.
    func closeOthers(keeping keep: BrowserTab) {
        let others = (keep.isPrivate ? privateTabs : tabs).filter { $0.id != keep.id }
        guard !others.isEmpty else { return }
        for (i, t) in others.enumerated() { t.webView.stopLoading(); _ = remember(t, index: i) }
        if keep.isPrivate { privateTabs = [keep] } else { tabs = [keep] }
        selectedID = keep.id
        undoStash = nil
        saveSession()
    }

    func closeAll(isPrivate: Bool) {
        if isPrivate {
            privateTabs.removeAll()
            if selected == nil { selectedID = tabs.last?.id }
        } else {
            for (i, t) in tabs.enumerated() { _ = remember(t, index: i) }
            tabs.removeAll()
            openTab()
        }
        undoStash = nil
        saveSession()
    }

    // MARK: recently closed
    /// Re-opens a closed tab at its old position. The most recent one comes back with its full history.
    @discardableResult
    func reopen(_ record: ClosedTab? = nil, select: Bool = true) -> BrowserTab? {
        guard let record = record ?? recentlyClosed.first else { return nil }
        recentlyClosed.removeAll { $0.id == record.id }
        saveClosed()
        // Drop the empty start-page tab that was opened automatically when the last tab closed.
        if tabs.count == 1, let only = tabs.first, only.showsStartPage, only.url == nil { tabs.removeAll() }
        let tab: BrowserTab
        if let stash = undoStash, stash.record.id == record.id {
            tab = stash.tab
            undoStash = nil
        } else {
            tab = BrowserTab(isPrivate: false)
            tab.manager = self
            tab.load(record.url)
        }
        tabs.insert(tab, at: min(max(0, record.index), tabs.count))
        if select || selected == nil { selectedID = tab.id }
        saveSession()
        return tab
    }

    func clearRecentlyClosed() { recentlyClosed.removeAll(); undoStash = nil; saveClosed() }

    private static let closedFile = "recently-closed.json"

    private func remember(_ tab: BrowserTab, index: Int) -> ClosedTab? {
        guard !tab.isPrivate, let url = tab.url, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        let record = ClosedTab(url: url, title: tab.title.isEmpty ? URLInput.display(url) : tab.title, index: index, date: Date())
        recentlyClosed.removeAll { $0.url == url }
        recentlyClosed.insert(record, at: 0)
        if recentlyClosed.count > 25 { recentlyClosed.removeLast(recentlyClosed.count - 25) }
        saveClosed()
        return record
    }

    private func saveClosed() { JSONStore.save(recentlyClosed, to: Self.closedFile) }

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
        let kept = tabs.filter { $0.url != nil }
        let urls = kept.compactMap { $0.url?.absoluteString }
        UserDefaults.standard.set(kept.map { $0.lastActive.timeIntervalSince1970 }, forKey: "session.dates")
        let idx = tabs.firstIndex { $0.id == selectedID } ?? max(0, urls.count - 1)
        UserDefaults.standard.set(urls, forKey: "session.urls")
        UserDefaults.standard.set(idx, forKey: "session.index")
    }

    private func restoreSession() {
        guard AppSettings.shared.restoreTabs,
              let urls = UserDefaults.standard.stringArray(forKey: "session.urls"), !urls.isEmpty else { return }
        let dates = UserDefaults.standard.array(forKey: "session.dates") as? [Double] ?? []
        let maxAge = AppSettings.shared.autoCloseTabs.interval
        for (i, s) in urls.prefix(30).enumerated() {
            guard let u = URL(string: s) else { continue }
            let last = dates.indices.contains(i) ? Date(timeIntervalSince1970: dates[i]) : Date()
            if let maxAge, Date().timeIntervalSince(last) > maxAge {
                // closed automatically: still in Recently Closed
                recentlyClosed.insert(ClosedTab(url: u, title: URLInput.display(u), index: tabs.count, date: last), at: 0)
                continue
            }
            let tab = BrowserTab(isPrivate: false)
            tab.lastActive = last
            tab.manager = self
            tab.restore(u)      // loads when first shown, so launch stays fast
            tabs.append(tab)
        }
        if recentlyClosed.count > 25 { recentlyClosed.removeLast(recentlyClosed.count - 25) }
        saveClosed()
        let idx = UserDefaults.standard.integer(forKey: "session.index")
        selectedID = tabs.indices.contains(idx) ? tabs[idx].id : tabs.last?.id
    }
}

struct ClosedTab: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: URL
    var title: String
    var index: Int
    var date: Date
}

struct FlashMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let systemImage: String
}
