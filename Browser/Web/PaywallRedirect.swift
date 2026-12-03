import Foundation

/// Some news sites (e.g. Mundo Deportivo) don't cover the article: they send you to their
/// "Subscribe" page instead, either from the article's scripts or with a server redirect.
/// These helpers recognise that jump so the tab can stay on (or go back to) the article.
enum PaywallRedirect {
    private static let subscriptionWords = ["suscri", "subscri", "abonne", "abbona", "paywall", "/offer", "/ofertas",
                                            "/oferta", "/planes", "/plans", "/pricing", "/premium", "/club", "/registro-muro",
                                            "/landing-suscri", "/hazte-", "/join"]

    static func isSubscriptionPage(_ url: URL) -> Bool {
        let s = ((url.host ?? "") + url.path).lowercased()
        return subscriptionWords.contains { s.contains($0) }
    }

    /// Looks like a single story rather than a home or section page.
    static func isArticle(_ url: URL) -> Bool {
        guard url.scheme?.hasPrefix("http") == true, !isSubscriptionPage(url) else { return false }
        let path = url.path.lowercased()
        if path.hasSuffix(".html") || path.hasSuffix(".htm") || path.hasSuffix(".shtml") { return true }
        let last = url.lastPathComponent
        if last.count >= 25 && last.filter({ $0 == "-" }).count >= 3 { return true }
        return path.range(of: #"\d{5,}"#, options: .regularExpression) != nil && url.pathComponents.count >= 3
    }

    /// Same site, ignoring "www." / "m." and subdomains such as "suscripciones.".
    static func sameSite(_ a: URL, _ b: URL) -> Bool {
        guard let x = base(a.host), let y = base(b.host) else { return false }
        return x == y
    }

    private static func base(_ host: String?) -> String? {
        guard let parts = host?.lowercased().split(separator: "."), parts.count >= 2 else { return nil }
        let twoPart = ["co.uk", "com.ar", "com.mx", "com.br", "com.au", "co.jp", "com.co"]
        let lastTwo = parts.suffix(2).joined(separator: ".")
        return (twoPart.contains(lastTwo) && parts.count >= 3) ? parts.suffix(3).joined(separator: ".") : lastTwo
    }

    /// The article fetched without the site's cookies or scripts (the meter starts from zero).
    static func fetchClean(_ url: URL) async -> (html: String, finalURL: URL)? {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["Accept": "text/html,application/xhtml+xml;q=0.9,*/*;q=0.8",
                                   "Accept-Language": Locale.preferredLanguages.prefix(3).joined(separator: ",")]
        let session = URLSession(configuration: c)
        var req = URLRequest(url: url)
        req.setValue(await BrowserTab.safariUserAgent, forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let final = resp.url, !isSubscriptionPage(final),
              (resp as? HTTPURLResponse)?.statusCode ?? 0 < 400 else { return nil }
        let html = await PaywallBridge.decode(data, resp)
        return html.count > 2000 ? (html, final) : nil
    }
}
