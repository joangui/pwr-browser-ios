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
    @Published var paywallMode: PaywallMode { didSet { d.set(paywallMode.rawValue, forKey: "paywallMode") } }
    @Published var countdown: Int { didSet { d.set(countdown, forKey: "countdown") } }
    @Published var cleanFetch: Bool { didSet { d.set(cleanFetch, forKey: "cleanFetch") } }
    @Published var cleanReload: Bool { didSet { d.set(cleanReload, forKey: "cleanReload") } }
    @Published var excludedSites: [String] { didSet { d.set(excludedSites, forKey: "excludedSites") } }

    private init() {
        searchEngine = SearchEngine(rawValue: d.string(forKey: "searchEngine") ?? "") ?? .google
        searchSuggestions = d.object(forKey: "searchSuggestions") as? Bool ?? true
        restoreTabs = d.object(forKey: "restoreTabs") as? Bool ?? true
        blockAds = d.object(forKey: "blockAds") as? Bool ?? true
        paywallMode = PaywallMode(rawValue: d.string(forKey: "paywallMode") ?? "") ?? .auto
        countdown = d.object(forKey: "countdown") as? Int ?? 2
        cleanFetch = d.object(forKey: "cleanFetch") as? Bool ?? true
        cleanReload = d.object(forKey: "cleanReload") as? Bool ?? true
        excludedSites = d.stringArray(forKey: "excludedSites") ?? []
    }

    func isExcluded(_ url: URL?) -> Bool {
        guard let host = URLInput.bareHost(url) else { return false }
        return excludedSites.contains { ex in host == ex || host.hasSuffix("." + ex) }
    }

    func toggleExcluded(_ url: URL?) {
        guard let host = URLInput.bareHost(url) else { return }
        if let i = excludedSites.firstIndex(of: host) { excludedSites.remove(at: i) } else { excludedSites.append(host) }
    }
}
