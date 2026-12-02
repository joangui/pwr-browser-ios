import Foundation
import WebKit

/// What the assistant can do in the browser. Read-only except opening pages, highlighting and saving
/// to the Reading List: it never fills in forms, signs in or buys anything.
@MainActor
enum AITools {
    struct Tool {
        let name: String
        let description: String
        let properties: [String: [String: String]]
        let required: [String]
    }

    static let all: [Tool] = [
        Tool(name: "get_current_page",
             description: "Returns the page the user is looking at right now: title, URL, any text they selected, and the full article text.",
             properties: [:], required: []),
        Tool(name: "list_tabs",
             description: "Lists the user's open tabs with their number, title and URL.",
             properties: [:], required: []),
        Tool(name: "read_tab",
             description: "Returns the title, URL and text of one of the user's open tabs.",
             properties: ["index": ["type": "integer", "description": "Tab number from list_tabs"]], required: ["index"]),
        Tool(name: "open_url",
             description: "Opens a web page in the browser for the user to see, in a new tab unless replace_current is true. Waits until it loads and returns its title. Use it when the user asks to go somewhere or open a result.",
             properties: ["url": ["type": "string", "description": "Full http(s) address"],
                          "replace_current": ["type": "boolean", "description": "Load it in the current tab instead of a new one"]],
             required: ["url"]),
        Tool(name: "web_search",
             description: "Searches the web and returns titles, links and snippets. Use it for related coverage, background, fact-checking or anything beyond the open page.",
             properties: ["query": ["type": "string", "description": "Search terms"]], required: ["query"]),
        Tool(name: "fetch_page",
             description: "Downloads a web page in the background, without cookies (which also gets past most metered paywalls), and returns its readable text. The user doesn't see it; use open_url to show a page.",
             properties: ["url": ["type": "string", "description": "Full http(s) address"]], required: ["url"]),
        Tool(name: "highlight_text",
             description: "Scrolls the current page to a passage and highlights it, to show the user where something is said. Pass a short exact quote copied from the page text.",
             properties: ["text": ["type": "string", "description": "Exact words from the page (one sentence or less)"]], required: ["text"]),
        Tool(name: "add_to_reading_list",
             description: "Saves the current page to the user's Reading List, with an offline copy.",
             properties: [:], required: [])
    ]

    // MARK: schemas per provider
    private static func schema(_ t: Tool) -> [String: Any] {
        ["type": "object", "properties": t.properties, "required": t.required]
    }
    static var anthropic: [[String: Any]] {
        all.map { ["name": $0.name, "description": $0.description, "input_schema": schema($0)] }
    }
    static var openAI: [[String: Any]] {
        all.map { ["type": "function", "name": $0.name, "description": $0.description, "parameters": schema($0), "strict": false] }
    }
    static var gemini: [[String: Any]] {
        all.map { t in
            var d: [String: Any] = ["name": t.name, "description": t.description]
            if !t.properties.isEmpty { d["parameters"] = schema(t) }   // Gemini rejects empty object schemas
            return d
        }
    }

    // MARK: status line shown in the chat while a tool runs
    static func status(_ name: String, _ args: [String: Any]) -> String {
        let s = { (k: String) in (args[k] as? String) ?? "" }
        switch name {
        case "get_current_page": return "Reading the page"
        case "list_tabs": return "Looking at your tabs"
        case "read_tab": return "Reading tab \((args["index"] as? NSNumber)?.intValue ?? 0)"
        case "open_url": return "Opening \(URLInput.display(URL(string: s("url"))))"
        case "web_search": return "Searching “\(s("query"))”"
        case "fetch_page": return "Reading \(URLInput.display(URL(string: s("url"))))"
        case "highlight_text": return "Highlighting on the page"
        case "add_to_reading_list": return "Saving to Reading List"
        default: return name
        }
    }

    // MARK: running a tool
    static func run(_ name: String, _ args: [String: Any]) async -> String {
        let tabs = TabManager.shared
        switch name {
        case "get_current_page":
            guard let tab = tabs.selected else { return "No tab is open." }
            return json(await pageContext(tab, max: 40000) ?? ["note": "The user is on the start page; no web page is open."])

        case "list_tabs":
            let list = tabs.allTabs.enumerated().map { i, t -> [String: Any] in
                ["index": i + 1, "title": t.displayTitle, "url": t.url?.absoluteString ?? "", "current": t.id == tabs.selectedID, "private": t.isPrivate]
            }
            return json(["tabs": list])

        case "read_tab":
            let i = ((args["index"] as? NSNumber)?.intValue ?? 0) - 1
            guard tabs.allTabs.indices.contains(i) else { return "There is no tab \(i + 1)." }
            let tab = tabs.allTabs[i]
            if tab.pendingRestore != nil { tab.activateIfNeeded(); await tab.waitUntilLoaded() }
            return json(await pageContext(tab, max: 30000) ?? ["note": "That tab has no page open."])

        case "open_url":
            guard let url = webURL(args["url"]) else { return "That isn't a web address." }
            let tab: BrowserTab
            if (args["replace_current"] as? Bool) == true, let cur = tabs.selected {
                tab = cur
                tab.load(url)
            } else {
                tab = tabs.openTab(url: url, isPrivate: tabs.selected?.isPrivate ?? false, select: true)
            }
            await tab.waitUntilLoaded()
            return json(["opened": tab.url?.absoluteString ?? url.absoluteString, "title": tab.displayTitle])

        case "web_search":
            let q = (args["query"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { return "Empty query." }
            return await WebReader.search(q)

        case "fetch_page":
            guard let url = webURL(args["url"]) else { return "That isn't a web address." }
            return await WebReader.read(url)

        case "highlight_text":
            guard let tab = tabs.selected, let text = args["text"] as? String else { return "No page open." }
            let found = await tab.evaluate("return (globalThis.PWR && PWR.highlightText) ? PWR.highlightText(q) : false", ["q": text]) as? Bool ?? false
            return found ? "Highlighted and scrolled to it." : "Couldn't find those exact words on the page."

        case "add_to_reading_list":
            guard let tab = tabs.selected, !tab.showsStartPage else { return "No page open." }
            tab.addToReadingList()
            return "Saved “\(tab.displayTitle)” to the Reading List."

        default:
            return "Unknown tool \(name)."
        }
    }

    /// Title, URL, selection and article text of a tab (from the paywall engine's text extraction).
    static func pageContext(_ tab: BrowserTab, max: Int) async -> [String: Any]? {
        guard !tab.showsStartPage, let url = tab.url else { return nil }
        if let d = await tab.evaluate("return (globalThis.PWR && PWR.aiContext) ? PWR.aiContext(max) : null", ["max": max]) as? [String: Any] {
            return d
        }
        return ["title": tab.displayTitle, "url": url.absoluteString, "note": "The page's text couldn't be read."]
    }

    private static func webURL(_ v: Any?) -> URL? {
        guard let s = v as? String, let url = ClipboardWatcher.firstURL(in: s) else { return nil }
        return url
    }

    static func json(_ v: Any) -> String {
        guard JSONSerialization.isValidJSONObject(v),
              let d = try? JSONSerialization.data(withJSONObject: v, options: [.withoutEscapingSlashes]) else { return "\(v)" }
        return String(data: d, encoding: .utf8) ?? ""
    }
}

/// Web search and background page reading for the assistant.
@MainActor
enum WebReader {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": BrowserTab.safariUserAgent,
                                   "Accept-Language": Locale.preferredLanguages.prefix(3).joined(separator: ",")]
        return URLSession(configuration: c)
    }()

    /// DuckDuckGo's HTML results: title, link and snippet of the top results.
    static func search(_ query: String) async -> String {
        var c = URLComponents(string: "https://html.duckduckgo.com/html/")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        guard let url = c.url, let (data, _) = try? await session.data(from: url),
              let html = String(data: data, encoding: .utf8) else { return "Search isn't available right now." }
        let results = parseResults(html)
        if results.isEmpty { return "No results (or the search engine refused the request). Try fetch_page on a site's own search page." }
        return AITools.json(["query": query, "results": Array(results.prefix(8))])
    }

    static func parseResults(_ html: String) -> [[String: String]] {
        var out: [[String: String]] = []
        let anchor = try! NSRegularExpression(pattern: "<a([^>]*)>(.*?)</a>", options: [.dotMatchesLineSeparators, .caseInsensitive])
        let ns = html as NSString
        for m in anchor.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let attrs = ns.substring(with: m.range(at: 1))
            let inner = text(fromHTML: ns.substring(with: m.range(at: 2)))
            if attrs.contains("result__a"), let href = attribute("href", in: attrs) {
                out.append(["title": inner, "url": resolveDuckLink(href)])
            } else if attrs.contains("result__snippet"), !out.isEmpty, out[out.count - 1]["snippet"] == nil {
                out[out.count - 1]["snippet"] = inner
            }
        }
        return out.filter { !($0["url"] ?? "").isEmpty && !($0["url"] ?? "").contains("duckduckgo.com/y.js") }
    }

    private static func attribute(_ name: String, in attrs: String) -> String? {
        guard let r = attrs.range(of: "\(name)=\"([^\"]*)\"", options: .regularExpression) else { return nil }
        return String(attrs[r].dropFirst(name.count + 2).dropLast()).replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func resolveDuckLink(_ href: String) -> String {
        let full = href.hasPrefix("//") ? "https:" + href : href
        if let c = URLComponents(string: full), let u = c.queryItems?.first(where: { $0.name == "uddg" })?.value { return u }
        return full
    }

    /// Readable text of a page fetched without cookies (prefers the article body from structured data).
    static func read(_ url: URL) async -> String {
        guard let (data, response) = try? await session.data(from: url) else { return "Couldn't download \(url.absoluteString)." }
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 { return "The site answered with error \(http.statusCode)." }
        let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        let title = firstMatch("<title[^>]*>(.*?)</title>", in: html).map(text(fromHTML:)) ?? ""
        var body = articleBodyFromJSONLD(html) ?? ""
        let visible = text(fromHTML: mainHTML(html))
        if visible.count > body.count { body = visible }
        let limit = 30000
        return AITools.json(["url": (response.url ?? url).absoluteString, "title": title,
                             "text": String(body.prefix(limit)), "truncated": body.count > limit])
    }

    private static func mainHTML(_ html: String) -> String {
        if let s = html.range(of: "<article", options: .caseInsensitive),
           let e = html.range(of: "</article>", options: [.caseInsensitive, .backwards]), s.lowerBound < e.upperBound {
            return String(html[s.lowerBound..<e.upperBound])
        }
        if let s = html.range(of: "<body", options: .caseInsensitive) { return String(html[s.lowerBound...]) }
        return html
    }

    private static func articleBodyFromJSONLD(_ html: String) -> String? {
        let re = try! NSRegularExpression(pattern: "<script[^>]*application/ld\\+json[^>]*>(.*?)</script>",
                                          options: [.dotMatchesLineSeparators, .caseInsensitive])
        let ns = html as NSString
        var best: String?
        func walk(_ o: Any) {
            if let d = o as? [String: Any] {
                if let b = d["articleBody"] as? String, b.count > (best?.count ?? 0) { best = b }
                d.values.forEach(walk)
            } else if let a = o as? [Any] { a.forEach(walk) }
        }
        for m in re.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let raw = ns.substring(with: m.range(at: 1))
            if let d = raw.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) { walk(o) }
        }
        return best.map(text(fromHTML:))
    }

    private static func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]),
              let m = re.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) else { return nil }
        return (s as NSString).substring(with: m.range(at: 1))
    }

    /// Very small HTML → text: drops scripts/styles, keeps paragraph breaks, decodes common entities.
    static func text(fromHTML html: String) -> String {
        var s = html
        for (pattern, repl) in [("<(script|style|noscript|svg|template|iframe)[^>]*>.*?</\\1>", " "),
                                ("<!--.*?-->", " "),
                                ("<(br|/p|/div|/h[1-6]|/li|/tr|/blockquote|/section|/article)[^>]*>", "\n"),
                                ("<[^>]+>", " ")] {
            if let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators, .caseInsensitive]) {
                s = re.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: (s as NSString).length), withTemplate: repl)
            }
        }
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'",
                        "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…"]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            let ns = s as NSString
            var out = ""
            var last = 0
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = ns.substring(with: m.range(at: 1)) == "x"
                let num = UInt32(ns.substring(with: m.range(at: 2)), radix: hex ? 16 : 10) ?? 32
                out += String(UnicodeScalar(num).map(Character.init) ?? " ")
                last = m.range.location + m.range.length
            }
            out += ns.substring(from: last)
            s = out
        }
        let lines = s.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "[ \\t\\r]+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }
}
