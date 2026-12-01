import Foundation
import WebKit

/// Compiles WebKit content rule lists: the ad/tracker blocker and the per-site
/// "clean reload" list used by the paywall engine (blocks paywall vendors + cookies).
@MainActor
final class ContentBlocker {
    static let shared = ContentBlocker()

    private(set) var adList: WKContentRuleList?
    private var waiting: [(WKContentRuleList?) -> Void] = []
    private var compiling = false
    private var cleanLists: [String: WKContentRuleList] = [:]

    /// Third-party paywall / metering vendors.
    static let paywallVendors = [
        "tinypass.com", "piano.io", "npttech.com", "cxense.com", "poool.fr", "poool.tech", "zephr.com",
        "laterpay.net", "evolok.net", "pelcro.com", "qiota.com", "wallkit.net", "fewcents.co", "paywall.cc"
    ]

    func loadAdList(_ completion: @escaping (WKContentRuleList?) -> Void) {
        if let adList { completion(adList); return }
        waiting.append(completion)
        guard !compiling else { return }
        compiling = true
        guard let url = Bundle.main.url(forResource: "blocklist", withExtension: "json"),
              let json = try? String(contentsOf: url, encoding: .utf8) else {
            finish(nil); return
        }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "obert-ads-v1", encodedContentRuleList: json) { [weak self] list, error in
            if let error { print("Blocklist compile error: \(error)") }
            self?.finish(list)
        }
    }

    private func finish(_ list: WKContentRuleList?) {
        adList = list
        compiling = false
        let w = waiting
        waiting = []
        w.forEach { $0(list) }
    }

    func apply(to ucc: WKUserContentController) {
        guard AppSettings.shared.blockAds else { return }
        loadAdList { list in if let list { ucc.add(list) } }
    }

    func settingsChanged() {
        let on = AppSettings.shared.blockAds
        loadAdList { list in
            guard let list else { return }
            for tab in TabManager.shared.allTabs {
                let ucc = tab.webView.configuration.userContentController
                ucc.remove(list)
                if on { ucc.add(list) }
            }
        }
    }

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
