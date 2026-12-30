import Foundation
import Combine

enum SearchEngine: String, CaseIterable, Identifiable, Codable {
    case google, duckduckgo, bing, ecosia, startpage
    var id: String { rawValue }

    var name: String {
        switch self {
        case .google: return "Google"
        case .duckduckgo: return "DuckDuckGo"
        case .bing: return "Bing"
        case .ecosia: return "Ecosia"
        case .startpage: return "Startpage"
        }
    }

    private var base: (String, String) {
        switch self {
        case .google: return ("https://www.google.com/search", "q")
        case .duckduckgo: return ("https://duckduckgo.com/", "q")
        case .bing: return ("https://www.bing.com/search", "q")
        case .ecosia: return ("https://www.ecosia.org/search", "q")
        case .startpage: return ("https://www.startpage.com/do/search", "q")
        }
    }

    func searchURL(_ query: String) -> URL {
        var c = URLComponents(string: base.0)!
        c.queryItems = [URLQueryItem(name: base.1, value: query)]
        // URLComponents leaves "+" and "&"-like characters partially unescaped; encode strictly.
        c.percentEncodedQuery = "\(base.1)=" + Self.encode(query)
        return c.url!
    }

    /// Endpoints returning the OpenSearch suggestion format: ["query", ["s1", "s2", ...]]
    func suggestionsURL(_ query: String) -> URL? {
        let q = Self.encode(query)
        switch self {
        case .google: return URL(string: "https://suggestqueries.google.com/complete/search?client=firefox&q=\(q)")
        case .bing: return URL(string: "https://api.bing.com/osjson.aspx?query=\(q)")
        case .duckduckgo, .ecosia, .startpage: return URL(string: "https://duckduckgo.com/ac/?type=list&q=\(q)")
        }
    }

    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

enum PaywallMode: String, CaseIterable, Identifiable {
    case auto, ask, off
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Unlock automatically"
        case .ask: return "Ask me first"
        case .off: return "Off"
        }
    }
}

enum ReaderTheme: String, CaseIterable, Identifiable {
    case auto, light, sepia, dark, black
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Match System"
        case .light: return "Light"
        case .sepia: return "Sepia"
        case .dark: return "Dark"
        case .black: return "Black"
        }
    }
}

enum ReaderFont: String, CaseIterable, Identifiable {
    case serif, sans, rounded
    var id: String { rawValue }
    var label: String {
        switch self {
        case .serif: return "Serif"
        case .sans: return "Sans Serif"
        case .rounded: return "Rounded"
        }
    }
}

enum ReaderWidth: String, CaseIterable, Identifiable {
    case narrow, normal, wide
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

enum AddressBarPosition: String, CaseIterable, Identifiable {
    case bottom, top
    var id: String { rawValue }
    var label: String { self == .bottom ? "Bottom" : "Top" }
}

enum AutoCloseTabs: String, CaseIterable, Identifiable {
    case never, day, week, month
    var id: String { rawValue }
    var label: String {
        switch self {
        case .never: return "Manually"
        case .day: return "After One Day"
        case .week: return "After One Week"
        case .month: return "After One Month"
        }
    }
    var interval: TimeInterval? {
        switch self {
        case .never: return nil
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        }
    }
}

enum MediaAccess: String, CaseIterable, Identifiable {
    case ask, deny
    var id: String { rawValue }
    var label: String { self == .ask ? "Ask" : "Deny" }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var searchEngine: SearchEngine { didSet { d.set(searchEngine.rawValue, forKey: "searchEngine") } }
    @Published var searchSuggestions: Bool { didSet { d.set(searchSuggestions, forKey: "searchSuggestions") } }
    @Published var restoreTabs: Bool { didSet { d.set(restoreTabs, forKey: "restoreTabs") } }
    @Published var blockAds: Bool {
        didSet { d.set(blockAds, forKey: "blockAds"); ContentBlocker.shared.settingsChanged() }
    }
    @Published var blockTrackers: Bool {
        didSet { d.set(blockTrackers, forKey: "blockTrackers"); ContentBlocker.shared.settingsChanged() }
    }
    @Published var hideAnnoyances: Bool {
        didSet { d.set(hideAnnoyances, forKey: "hideAnnoyances"); ContentBlocker.shared.settingsChanged() }
    }
    /// Sites where nothing is blocked (when a site breaks with blocking on).
    /// Elements hidden with "Hide an Element…": site -> CSS selectors.
    @Published var hiddenElements: [String: [String]] {
        didSet { d.set(hiddenElements, forKey: "hiddenElements") }
    }
    @Published var blockingDisabledSites: [String] {
        didSet { d.set(blockingDisabledSites, forKey: "blockingDisabledSites"); ContentBlocker.shared.settingsChanged() }
    }
    @Published var paywallMode: PaywallMode { didSet { d.set(paywallMode.rawValue, forKey: "paywallMode") } }
    @Published var countdown: Int { didSet { d.set(countdown, forKey: "countdown") } }
    @Published var cleanFetch: Bool { didSet { d.set(cleanFetch, forKey: "cleanFetch") } }
    @Published var cleanReload: Bool { didSet { d.set(cleanReload, forKey: "cleanReload") } }
    @Published var excludedSites: [String] { didSet { d.set(excludedSites, forKey: "excludedSites") } }
    @Published var dismissCookieBanners: Bool { didSet { d.set(dismissCookieBanners, forKey: "dismissCookieBanners") } }
    // Reader view appearance (shared by the reader and saved Reading List copies)
    @Published var readerTheme: ReaderTheme { didSet { d.set(readerTheme.rawValue, forKey: "readerTheme") } }
    @Published var readerFont: ReaderFont { didSet { d.set(readerFont.rawValue, forKey: "readerFont") } }
    @Published var readerSize: Int { didSet { d.set(readerSize, forKey: "readerSize") } }
    @Published var readerWidth: ReaderWidth { didSet { d.set(readerWidth.rawValue, forKey: "readerWidth") } }
    @Published var speechRate: Double { didSet { d.set(speechRate, forKey: "speechRate") } }
    // General browser settings
    @Published var homepage: String { didSet { d.set(homepage, forKey: "homepage") } }
    @Published var newTabsOpenHomepage: Bool { didSet { d.set(newTabsOpenHomepage, forKey: "newTabsOpenHomepage") } }
    @Published var defaultZoom: Double {
        didSet {
            d.set(defaultZoom, forKey: "defaultZoom")
            TabManager.shared.allTabs.forEach { $0.webView.pageZoom = CGFloat(defaultZoom) }
        }
    }
    @Published var desktopByDefault: Bool { didSet { d.set(desktopByDefault, forKey: "desktopByDefault") } }
    @Published var blockPopups: Bool { didSet { d.set(blockPopups, forKey: "blockPopups") } }
    @Published var javaScriptEnabled: Bool { didSet { d.set(javaScriptEnabled, forKey: "javaScriptEnabled") } }
    @Published var fraudWarning: Bool { didSet { d.set(fraudWarning, forKey: "fraudWarning") } }
    @Published var showFullAddress: Bool { didSet { d.set(showFullAddress, forKey: "showFullAddress") } }
    @Published var openLinksInBackground: Bool { didSet { d.set(openLinksInBackground, forKey: "openLinksInBackground") } }
    @Published var autoCloseTabs: AutoCloseTabs { didSet { d.set(autoCloseTabs.rawValue, forKey: "autoCloseTabs") } }
    @Published var mediaAccess: MediaAccess { didSet { d.set(mediaAccess.rawValue, forKey: "mediaAccess") } }
    @Published var showPasswordButton: Bool { didSet { d.set(showPasswordButton, forKey: "showPasswordButton") } }
    @Published var addressBar: AddressBarPosition { didSet { d.set(addressBar.rawValue, forKey: "addressBar") } }

    // Discover feed on the start page (off until the user turns it on)
    @Published var discoverEnabled: Bool { didSet { d.set(discoverEnabled, forKey: "discoverEnabled") } }
    @Published var discoverOfferDismissed: Bool { didSet { d.set(discoverOfferDismissed, forKey: "discoverOfferDismissed") } }
    @Published var discoverLanguages: [DiscoverLanguage] { didSet { d.set(discoverLanguages.map(\.rawValue), forKey: "discoverLanguages") } }

    /// The homepage as a URL, if one is set.
    var homepageURL: URL? {
        let t = homepage.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return URLInput.resolve(t, engine: searchEngine)
    }

    private init() {
        searchEngine = SearchEngine(rawValue: d.string(forKey: "searchEngine") ?? "") ?? .google
        searchSuggestions = d.object(forKey: "searchSuggestions") as? Bool ?? true
        restoreTabs = d.object(forKey: "restoreTabs") as? Bool ?? true
        blockAds = d.object(forKey: "blockAds") as? Bool ?? true
        blockTrackers = d.object(forKey: "blockTrackers") as? Bool ?? true
        hideAnnoyances = d.object(forKey: "hideAnnoyances") as? Bool ?? true
        blockingDisabledSites = d.stringArray(forKey: "blockingDisabledSites") ?? []
        hiddenElements = d.dictionary(forKey: "hiddenElements") as? [String: [String]] ?? [:]
        paywallMode = PaywallMode(rawValue: d.string(forKey: "paywallMode") ?? "") ?? .auto
        countdown = d.object(forKey: "countdown") as? Int ?? 2
        cleanFetch = d.object(forKey: "cleanFetch") as? Bool ?? true
        cleanReload = d.object(forKey: "cleanReload") as? Bool ?? true
        excludedSites = d.stringArray(forKey: "excludedSites") ?? []
        dismissCookieBanners = d.object(forKey: "dismissCookieBanners") as? Bool ?? true
        readerTheme = ReaderTheme(rawValue: d.string(forKey: "readerTheme") ?? "") ?? .auto
        readerFont = ReaderFont(rawValue: d.string(forKey: "readerFont") ?? "") ?? .serif
        readerSize = d.object(forKey: "readerSize") as? Int ?? 19
        readerWidth = ReaderWidth(rawValue: d.string(forKey: "readerWidth") ?? "") ?? .normal
        speechRate = d.object(forKey: "speechRate") as? Double ?? 1.0
        homepage = d.string(forKey: "homepage") ?? ""
        newTabsOpenHomepage = d.bool(forKey: "newTabsOpenHomepage")
        defaultZoom = d.object(forKey: "defaultZoom") as? Double ?? 1.0
        desktopByDefault = d.bool(forKey: "desktopByDefault")
        blockPopups = d.object(forKey: "blockPopups") as? Bool ?? true
        javaScriptEnabled = d.object(forKey: "javaScriptEnabled") as? Bool ?? true
        fraudWarning = d.object(forKey: "fraudWarning") as? Bool ?? true
        showFullAddress = d.bool(forKey: "showFullAddress")
        openLinksInBackground = d.object(forKey: "openLinksInBackground") as? Bool ?? true
        autoCloseTabs = AutoCloseTabs(rawValue: d.string(forKey: "autoCloseTabs") ?? "") ?? .never
        mediaAccess = MediaAccess(rawValue: d.string(forKey: "mediaAccess") ?? "") ?? .ask
        showPasswordButton = d.object(forKey: "showPasswordButton") as? Bool ?? true
        addressBar = AddressBarPosition(rawValue: d.string(forKey: "addressBar") ?? "") ?? .bottom
        discoverEnabled = d.bool(forKey: "discoverEnabled")
        discoverOfferDismissed = d.bool(forKey: "discoverOfferDismissed")
        let feedLanguages = (d.stringArray(forKey: "discoverLanguages") ?? []).compactMap(DiscoverLanguage.init(rawValue:))
        discoverLanguages = feedLanguages.isEmpty ? DiscoverLanguage.preferred() : feedLanguages
    }

    var readerPrefs: [String: Any] {
        ["theme": readerTheme.rawValue, "font": readerFont.rawValue, "size": readerSize, "width": readerWidth.rawValue]
    }

    func updateReaderPrefs(_ p: [String: Any]) {
        if let t = (p["theme"] as? String).flatMap(ReaderTheme.init(rawValue:)), t != readerTheme { readerTheme = t }
        if let f = (p["font"] as? String).flatMap(ReaderFont.init(rawValue:)), f != readerFont { readerFont = f }
        if let w = (p["width"] as? String).flatMap(ReaderWidth.init(rawValue:)), w != readerWidth { readerWidth = w }
        if let n = (p["size"] as? NSNumber)?.intValue, n != readerSize { readerSize = min(32, max(13, n)) }
    }

    func isExcluded(_ url: URL?) -> Bool {
        guard let host = URLInput.bareHost(url) else { return false }
        return excludedSites.contains { ex in host == ex || host.hasSuffix("." + ex) }
    }

    func isBlockingDisabled(_ url: URL?) -> Bool {
        guard let host = URLInput.bareHost(url) else { return false }
        return blockingDisabledSites.contains { ex in host == ex || host.hasSuffix("." + ex) }
    }

    func hiddenSelectors(for url: URL?) -> [String] {
        guard let host = URLInput.bareHost(url) else { return [] }
        return hiddenElements.filter { host == $0.key || host.hasSuffix("." + $0.key) }.flatMap { $0.value }
    }

    func addHidden(_ selector: String, for url: URL?) {
        guard let host = URLInput.bareHost(url) else { return }
        var list = hiddenElements[host] ?? []
        if !list.contains(selector) { list.append(selector) }
        hiddenElements[host] = list
    }

    func clearHidden(for url: URL?) {
        guard let host = URLInput.bareHost(url) else { return }
        for key in hiddenElements.keys where host == key || host.hasSuffix("." + key) { hiddenElements[key] = nil }
    }

    func toggleBlocking(_ url: URL?) {
        guard let host = URLInput.bareHost(url) else { return }
        if let i = blockingDisabledSites.firstIndex(where: { host == $0 || host.hasSuffix("." + $0) }) {
            blockingDisabledSites.remove(at: i)
        } else {
            blockingDisabledSites.append(host)
        }
    }

    func toggleExcluded(_ url: URL?) {
        guard let host = URLInput.bareHost(url) else { return }
        if let i = excludedSites.firstIndex(of: host) { excludedSites.remove(at: i) } else { excludedSites.append(host) }
    }
}
