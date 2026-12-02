import Foundation
import WebKit

/// Compiles WebKit content rule lists: the ad/tracker blocker and the per-site
/// "clean reload" list used by the paywall engine (blocks paywall vendors + cookies).
@MainActor
final class ContentBlocker {
    static let shared = ContentBlocker()

    private var cleanLists: [String: WKContentRuleList] = [:]

    // MARK: ad / tracker / annoyance blocking
    // Rule lists are generated from EasyList, EasyList Spanish, EasyPrivacy and Fanboy's
    // newsletter / notifications / social lists by Tools/blocklists/build.py.

    enum Group: String, CaseIterable {
        case ads, privacy, annoyances
    }

    struct Entry: Decodable {
        let file: String
        let group: String
        let kind: String
        let rules: Int
        let hash: String
        var identifier: String { "obert-\(file)-\(hash)" }
    }

    private struct Manifest: Decodable {
        let generated: String
        let lists: [Entry]
    }

    private let manifest: Manifest?
    private var compiled: [String: WKContentRuleList] = [:]   // by file name
    private var isReady = false
    private var started = false
    private var waiting: [() -> Void] = []

    private init() {
        manifest = Self.loadManifest()
    }

    var listsDate: String { manifest?.generated ?? "" }
    var totalRules: Int { manifest?.lists.reduce(0) { $0 + $1.rules } ?? 0 }
    func rules(in group: Group) -> Int {
        manifest?.lists.filter { $0.group == group.rawValue }.reduce(0) { $0 + $1.rules } ?? 0
    }

    static func resourceURL(_ name: String) -> URL? {
        Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "Blocklists")
            ?? Bundle.main.url(forResource: name, withExtension: "json")
    }

    static var bundledEntries: [Entry] { loadManifest()?.lists ?? [] }

    private static func loadManifest() -> Manifest? {
        guard let url = resourceURL("manifest"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    /// Loads every rule list: from WebKit's cache when already compiled (fast), otherwise compiles it
    /// once from the bundle (first launch after an update takes a few seconds). Lists are attached to
    /// open tabs as soon as each one is available.
    func prepare(_ done: @escaping () -> Void) {
        if isReady { done(); return }
        waiting.append(done)
        guard !started else { return }
        started = true
        let entries = manifest?.lists ?? []
        removeStaleLists(keeping: Set(entries.map(\.identifier)))
        loadNext(entries[...])
    }

    /// Runs `work` once the lists are ready, or after `timeout` seconds, whichever comes first.
    func whenReady(timeout: TimeInterval, _ work: @escaping () -> Void) {
        if isReady { work(); return }
        let once = OnceBox(work)
        prepare { once.fire() }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { once.fire() }
    }

    private func loadNext(_ rest: ArraySlice<Entry>) {
        guard let entry = rest.first else {
            isReady = true
            let w = waiting
            waiting = []
            w.forEach { $0() }
            return
        }
        guard let store = WKContentRuleListStore.default() else { loadNext(rest.dropFirst()); return }
        store.lookUpContentRuleList(forIdentifier: entry.identifier) { [weak self] list, _ in
            guard let self else { return }
            if let list {
                self.loaded(list, entry, rest)
                return
            }
            guard let url = Self.resourceURL(entry.file), let json = try? String(contentsOf: url, encoding: .utf8) else {
                self.loadNext(rest.dropFirst())
                return
            }
            store.compileContentRuleList(forIdentifier: entry.identifier, encodedContentRuleList: json) { [weak self] list, error in
                if let error { print("Blocklist \(entry.file) failed to compile: \(error)") }
                guard let self else { return }
                if let list { self.loaded(list, entry, rest) } else { self.loadNext(rest.dropFirst()) }
            }
        }
    }

    private func loaded(_ list: WKContentRuleList, _ entry: Entry, _ rest: ArraySlice<Entry>) {
        compiled[entry.file] = list
        refreshAllTabs()   // callbacks arrive after TabManager.shared exists
        loadNext(rest.dropFirst())
    }

    /// Drops lists compiled by older versions of the app.
    private func removeStaleLists(keeping: Set<String>) {
        guard let store = WKContentRuleListStore.default() else { return }
        store.getAvailableContentRuleListIdentifiers { ids in
            for id in ids ?? [] where id.hasPrefix("obert-") && !id.hasPrefix("obert-clean-") && !keeping.contains(id) {
                store.removeContentRuleList(forIdentifier: id) { _ in }
            }
        }
    }

    private func wantedFiles(for url: URL?) -> Set<String> {
        let s = AppSettings.shared
        if s.isBlockingDisabled(url) { return [] }
        var groups = Set<String>()
        if s.blockAds { groups.insert(Group.ads.rawValue) }
        if s.blockTrackers { groups.insert(Group.privacy.rawValue) }
        if s.hideAnnoyances { groups.insert(Group.annoyances.rawValue) }
        return Set((manifest?.lists ?? []).filter { groups.contains($0.group) && compiled[$0.file] != nil }.map(\.file))
    }

    /// Attaches the right lists to a tab for the page it is about to load.
    func configure(_ tab: BrowserTab, for url: URL?) {
        let want = wantedFiles(for: url)
        guard want != tab.appliedBlockers else { return }
        let ucc = tab.webView.configuration.userContentController
        for file in tab.appliedBlockers.subtracting(want) {
            if let list = compiled[file] { ucc.remove(list) }
        }
        for file in want.subtracting(tab.appliedBlockers) {
            if let list = compiled[file] { ucc.remove(list); ucc.add(list) }
        }
        tab.appliedBlockers = want
    }

    func refreshAllTabs() {
        for tab in TabManager.shared.allTabs { configure(tab, for: tab.url) }
    }

    func settingsChanged() {
        prepare { [weak self] in self?.refreshAllTabs() }
    }

    /// Third-party paywall / metering vendors.
    static let paywallVendors = [
        "tinypass.com", "piano.io", "npttech.com", "cxense.com", "poool.fr", "poool.tech", "zephr.com",
        "laterpay.net", "evolok.net", "pelcro.com", "qiota.com", "wallkit.net", "fewcents.co", "paywall.cc"
    ]

    static func domainFilter(_ domain: String) -> String {
        "^[^:]+:(//)?([^/]+\\.)?" + domain.replacingOccurrences(of: ".", with: "\\.") + "[/:]"
    }

    /// Rules for a clean reload of `host`: block paywall vendor scripts, send no cookies to the site.
    func cleanList(for host: String, completion: @escaping (WKContentRuleList?) -> Void) {
        let key = host.lowercased()
        if let l = cleanLists[key] { completion(l); return }
        var rules: [[String: Any]] = Self.paywallVendors.map {
            ["trigger": ["url-filter": Self.domainFilter($0)], "action": ["type": "block"]]
        }
        let bare = key.hasPrefix("www.") ? String(key.dropFirst(4)) : key
        rules.append(["trigger": ["url-filter": Self.domainFilter(bare)], "action": ["type": "block-cookies"]])
        guard let data = try? JSONSerialization.data(withJSONObject: rules), let json = String(data: data, encoding: .utf8) else {
            completion(nil); return
        }
        let id = "obert-clean-" + bare.replacingOccurrences(of: ".", with: "_")
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { [weak self] list, error in
            if let error { print("Clean list compile error: \(error)") }
            if let list { self?.cleanLists[key] = list }
            completion(list)
        }
    }
}

/// Calls its closure at most once.
final class OnceBox {
    private var work: (() -> Void)?
    init(_ work: @escaping () -> Void) { self.work = work }
    func fire() {
        guard let w = work else { return }
        work = nil
        w()
    }
}
