import Foundation

/// Turns whatever the user typed in the address bar into a URL (website or search).
enum URLInput {
    static let knownSchemes: Set<String> = ["http", "https", "about", "data", "file", "blob"]

    static func resolve(_ text: String, engine: SearchEngine) -> URL {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let u = URL(string: t), let s = u.scheme?.lowercased(), knownSchemes.contains(s),
           u.host != nil || s == "about" || s == "data" {
            return u
        }
        if !t.contains(" "), looksLikeHost(t), let u = URL(string: (isLocal(t) ? "http://" : "https://") + t) {
            return u
        }
        return engine.searchURL(t)
    }

    static func looksLikeHost(_ t: String) -> Bool {
        let hostPort = t.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? t
        let host = hostPort.split(separator: ":").first.map(String.init)?.lowercased() ?? hostPort
        if host == "localhost" { return true }
        if host.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil { return true }
        let labels = host.split(separator: ".")
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2, tld.allSatisfy({ $0.isLetter }) else { return false }
        return host.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }
    }

    private static func isLocal(_ t: String) -> Bool {
        t.hasPrefix("localhost") || t.hasPrefix("127.") || t.hasPrefix("192.168.") || t.hasPrefix("10.")
    }

    /// "www.example.com" -> "example.com"
    static func bareHost(_ url: URL?) -> String? {
        guard let h = url?.host?.lowercased() else { return nil }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    /// The whole address without "https://" (Settings › Show Full Website Address).
    static func full(_ url: URL?) -> String {
        guard let s = url?.absoluteString else { return "" }
        for p in ["https://", "http://"] where s.hasPrefix(p) { return String(s.dropFirst(p.count)) }
        return s
    }

    /// What the address bar shows when not editing.
    static func display(_ url: URL?) -> String {
        guard let url else { return "" }
        if let h = bareHost(url) { return h }
        return url.absoluteString
    }

    /// If the URL is a search on a known engine, return the query (to show while editing).
    static func searchQuery(in url: URL?) -> String? {
        guard let url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = c.host, ["google.", "duckduckgo.com", "bing.com", "ecosia.org", "startpage.com"].contains(where: { host.contains($0) })
        else { return nil }
        return c.queryItems?.first(where: { $0.name == "q" || $0.name == "query" })?.value
    }
}
