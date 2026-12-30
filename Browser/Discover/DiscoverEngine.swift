import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A story in the Discover feed.
struct DiscoverArticle: Codable, Identifiable, Hashable {
    var url: URL
    var title: String
    var source: String
    var excerpt: String = ""
    var image: URL?
    var date: Date
    /// The interest this story was fetched for ("topic:barça", "site:ara.cat"), nil for general news.
    var interestID: String?

    var id: String { ReadingListStore.key(url) }
    var host: String { URLInput.bareHost(url) ?? "" }
}

/// Something the feed looks for: a topic (a name, a subject) or a site.
struct DiscoverInterest: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case topic, site }
    var kind: Kind
    var value: String
    /// 0…1, relative to the strongest interest.
    var weight: Double = 1
    var language: DiscoverLanguage?
    var isFollowed = false

    var id: String { Self.id(kind, value) }
    static func id(_ kind: Kind, _ value: String) -> String { "\(kind.rawValue):\(DiscoverEngine.fold(value))" }
}

/// Languages the feed can be fetched in.
enum DiscoverLanguage: String, Codable, CaseIterable, Identifiable {
    case ca, es, en, fr, de, it, pt
    var id: String { rawValue }

    var name: String {
        switch self {
        case .ca: return "Català"
        case .es: return "Español"
        case .en: return "English"
        case .fr: return "Français"
        case .de: return "Deutsch"
        case .it: return "Italiano"
        case .pt: return "Português"
        }
    }

    var market: String {
        switch self {
        case .ca: return "ca-ES"
        case .es: return "es-ES"
        case .en: return "en-GB"
        case .fr: return "fr-FR"
        case .de: return "de-DE"
        case .it: return "it-IT"
        case .pt: return "pt-PT"
        }
    }

    /// General-interest searches, used until there is enough history and for variety afterwards.
    var generalTopics: [String] {
        switch self {
        case .ca: return ["Catalunya", "tecnologia", "cultura", "ciència", "esports", "economia"]
        case .es: return ["España", "tecnología", "cultura", "ciencia", "deportes", "economía"]
        case .en: return ["world news", "technology", "culture", "science", "sport", "business"]
        case .fr: return ["France", "technologie", "culture", "science", "sport", "économie"]
        case .de: return ["Deutschland", "Technik", "Kultur", "Wissenschaft", "Sport", "Wirtschaft"]
        case .it: return ["Italia", "tecnologia", "cultura", "scienza", "sport", "economia"]
        case .pt: return ["Portugal", "tecnologia", "cultura", "ciência", "desporto", "economia"]
        }
    }

    private static let hints: [DiscoverLanguage: Set<String>] = [
        .ca: ["amb", "els", "les", "dels", "als", "pel", "pels", "per", "és", "i", "més", "seva", "seu", "aquest", "aquesta", "què", "l", "d", "una", "del", "al", "en", "que", "la", "el", "de", "ha", "això"],
        .es: ["y", "los", "las", "con", "por", "para", "más", "su", "sus", "este", "esta", "qué", "una", "del", "al", "en", "que", "la", "el", "de", "se", "ha", "es", "un", "lo"],
        .en: ["the", "of", "and", "to", "in", "for", "on", "is", "with", "how", "why", "at", "from", "after", "as", "a", "are", "says"],
        .fr: ["le", "la", "les", "des", "et", "du", "un", "une", "pour", "dans", "sur", "avec", "est", "au", "aux", "l", "d", "de", "en", "qui"],
        .de: ["der", "die", "das", "und", "ist", "mit", "für", "auf", "ein", "eine", "den", "im", "von", "zu", "nicht", "wie"],
        .it: ["il", "di", "che", "per", "con", "gli", "della", "del", "è", "nel", "una", "un", "la", "e", "le", "da", "dei", "alla"],
        .pt: ["o", "os", "as", "com", "para", "não", "uma", "um", "do", "da", "dos", "das", "em", "é", "e", "que", "de", "ao", "mais"]
    ]

    /// Best guess from common short words. nil when the text gives no clear answer.
    static func detect(_ text: String) -> DiscoverLanguage? {
        let words = DiscoverEngine.words(text.lowercased())
        let scores = allCases.map { l in (l, words.filter { hints[l]!.contains($0) }.count) }.sorted { $0.1 > $1.1 }
        guard scores[0].1 >= 2, scores[0].1 > scores[1].1 else { return nil }
        return scores[0].0
    }

    /// The phone's languages, in order (English if none is supported).
    static func preferred(_ codes: [String] = Locale.preferredLanguages) -> [DiscoverLanguage] {
        var out: [DiscoverLanguage] = []
        for c in codes { if let l = DiscoverLanguage(rawValue: String(c.prefix(2))), !out.contains(l) { out.append(l) } }
        return out.isEmpty ? [.en] : out
    }
}

/// How Discover works, without the screen or the network: finds interests in the browsing history,
/// builds the requests, reads the results and orders them. Nothing here keeps state.
enum DiscoverEngine {
    struct Visit { var url: URL; var title: String; var date: Date }

    /// What the feed has learned from taps and from the ⋮ menu.
    struct Feedback: Codable, Equatable {
        var opened: Set<String> = []        // article ids
        var dismissed: Set<String> = []     // article ids
        var views: [String: Int] = [:]      // article id -> times shown without a tap
        var affinity: [String: Double] = [:] // interest id -> multiplier
        var hiddenSites: [String] = []
        var hiddenInterests: [String] = []  // interest ids
    }

    static let maxAge: TimeInterval = 7 * 86_400

    // MARK: interests

    /// Topics and sites that come up repeatedly in recently read articles and searches.
    /// Only article pages count, so webmail, banking and similar pages are never used.
    static func interests(from visits: [Visit], now: Date = Date(), limit: Int = 24) -> [DiscoverInterest] {
        struct Tally { var score = 0.0; var pages = Set<String>(); var forms: [String: Int] = [:]; var languages: [DiscoverLanguage: Double] = [:] }
        var topics: [String: Tally] = [:]
        var sites: [String: Tally] = [:]
        var weakTerms: [(term: String, page: String, decay: Double, language: DiscoverLanguage?)] = []
        var seen = Set<String>()

        func count(_ term: String, page: String, _ points: Double, _ language: DiscoverLanguage?, in table: inout [String: Tally]) {
            let k = fold(term)
            guard k.count >= 3 else { return }
            var t = table[k] ?? Tally()
            t.score += points
            t.pages.insert(page)
            t.forms[term, default: 0] += 1
            if let language { t.languages[language, default: 0] += points }
            table[k] = t
        }

        for v in visits {
            let age = max(0, now.timeIntervalSince(v.date))
            guard age < 30 * 86_400 else { continue }
            let decay = pow(0.5, age / (7 * 86_400))
            if let q = URLInput.searchQuery(in: v.url)?.replacingOccurrences(of: "+", with: " ") {
                // The same search on another day counts again; reloading it doesn't.
                let page = "q:\(fold(q)):\(Int(v.date.timeIntervalSince1970 / 86_400))"
                let n = words(q).count
                if (1...4).contains(n), !q.contains(":"), !q.contains("."), seen.insert(page).inserted {
                    count(q.trimmingCharacters(in: .whitespaces), page: page, decay * 1.5, DiscoverLanguage.detect(q), in: &topics)
                }
                continue
            }
            guard let host = URLInput.bareHost(v.url), !isIgnored(host), PaywallRedirect.isArticle(v.url) else { continue }
            let page = ReadingListStore.key(v.url)
            guard seen.insert(page).inserted else { continue }
            let title = headline(v.title)
            guard words(title).count >= 4 else { continue }
            let language = DiscoverLanguage.detect(title)
            count(host, page: page, decay, language, in: &sites)
            let siteWord = fold(host).filter { $0.isLetter || $0.isNumber }
            let found = names(in: title)
            for t in Set(found.strong) where !siteWord.contains(fold(t).filter { $0.isLetter || $0.isNumber }) {
                count(t, page: page, decay, language, in: &topics)
            }
            for t in Set(found.weak) { weakTerms.append((t, page, decay, language)) }
        }
        // A capital at the start of a headline proves nothing alone, but counts if the word is a name elsewhere.
        for w in weakTerms where topics[fold(w.term)] != nil {
            count(w.term, page: w.page, w.decay, w.language, in: &topics)
        }

        var kept = topics.filter { $0.value.pages.count >= 2 }
        // "Sánchez" says nothing new next to "Pedro Sánchez".
        for (long, t) in kept where long.contains(" ") {
            for part in long.split(separator: " ").map(String.init) {
                if let s = kept[part], t.score >= s.score * 0.5 { kept[part] = nil }
            }
        }

        func build(_ kind: DiscoverInterest.Kind, _ table: [String: Tally]) -> [DiscoverInterest] {
            let top = table.values.map(\.score).max() ?? 1
            return table.map { key, t in
                let form = t.forms.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? key
                let language = t.languages.max { ($0.value, $1.key.rawValue) < ($1.value, $0.key.rawValue) }?.key
                return DiscoverInterest(kind: kind, value: form, weight: max(0.15, t.score / top), language: language)
            }.sorted { ($0.weight, $1.id) > ($1.weight, $0.id) }
        }
        let topicList = build(.topic, kept).prefix(limit * 2 / 3)
        let siteList = build(.site, sites.filter { $0.value.pages.count >= 3 }).prefix(limit / 3)
        return (topicList + siteList).sorted { ($0.weight, $1.id) > ($1.weight, $0.id) }
    }

    /// Followed interests first, then the inferred ones, without what the user hid.
    static func merge(followed: [DiscoverInterest], inferred: [DiscoverInterest], feedback: Feedback) -> [DiscoverInterest] {
        var seen = Set<String>()
        return (followed + inferred).filter { i in
            !feedback.hiddenInterests.contains(i.id)
                && !(i.kind == .site && isHidden(i.value, feedback.hiddenSites))
                && seen.insert(i.id).inserted
        }
    }

    private static let ignoredHosts = ["google.", "bing.com", "duckduckgo.com", "ecosia.org", "startpage.com", "youtube.com", "facebook.com",
                                       "instagram.com", "x.com", "twitter.com", "linkedin.com", "whatsapp.com", "t.me", "reddit.com", "wikipedia.org",
                                       "github.com", "amazon.", "apple.com", "archive.", "localhost", "127.0.0.1"]
    static func isIgnored(_ host: String) -> Bool {
        ignoredHosts.contains { p in
            p.hasSuffix(".") ? (host.hasPrefix(p) || host.contains("." + p)) : (host == p || host.hasSuffix("." + p))
        }
    }

    // MARK: text

    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func words(_ s: String) -> [String] {
        s.split { !($0.isLetter || $0.isNumber || $0 == "·" || $0 == "-") }.map(String.init)
            .filter { $0.contains { $0.isLetter || $0.isNumber } }
    }

    /// "Headline | Site name" -> "Headline"
    static func headline(_ title: String) -> String {
        var parts = [title]
        for sep in [" | ", " - ", " – ", " — ", " · "] { parts = parts.flatMap { $0.components(separatedBy: sep) } }
        return (parts.max { $0.count < $1.count } ?? title).trimmingCharacters(in: .whitespaces)
    }

    private static let connectors: Set<String> = ["de", "del", "dels", "la", "las", "les", "los", "el", "els", "of", "the", "van", "von", "da", "do", "di", "du"]
    private static let notTopics: Set<String> = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "video", "live", "opinion", "news", "directo", "directe",
        "nadal", "navidad", "christmas", "the", "this", "what", "how", "why"]

    /// Names written with capitals inside a headline. `weak` holds single words that open a sentence.
    static func names(in title: String) -> (strong: [String], weak: [String]) {
        // Split into runs of plain words; punctuation (except apostrophes and hyphens inside words) ends a name.
        var sentences: [[(word: String, opens: Bool)]] = [[]]
        var current = "", opens = true
        func endWord() {
            guard !current.isEmpty else { return }
            sentences[sentences.count - 1].append((current, opens))
            current = ""; opens = false
        }
        for ch in title {
            if ch.isLetter || ch.isNumber || ch == "·" || (ch == "-" && !current.isEmpty) { current.append(ch); continue }
            endWord()
            if ch == "'" || ch == "’" {
                // l'Ajuntament, d’Esquerra: the article isn't part of the name.
                if let last = sentences[sentences.count - 1].last, last.word.count <= 2 {
                    sentences[sentences.count - 1].removeLast()
                    opens = last.opens && last.word.first?.isUppercase == true
                }
                sentences.append([])
            } else if ch != " " && ch != "\u{00A0}" {
                sentences.append([])
                opens = true
            }
        }
        endWord()

        let all = sentences.flatMap { $0 }
        let long = all.filter { $0.word.count >= 4 && !$0.opens && $0.word.first?.isLetter == true }
        let capitalised = long.filter { $0.word.first?.isUppercase == true }.count
        // Title Case (or ALL CAPS) headlines: capitals mean nothing there.
        if long.count >= 3 && Double(capitalised) / Double(long.count) > 0.8 { return ([], []) }

        var strong: [String] = [], weak: [String] = []
        for s in sentences {
            var i = 0
            while i < s.count {
                guard s[i].word.first?.isUppercase == true else { i += 1; continue }
                var end = i, j = i + 1
                while j < s.count {
                    if s[j].word.first?.isUppercase == true { end = j; j += 1 }
                    else if connectors.contains(s[j].word), j - end <= 2 { j += 1 }
                    else { break }
                }
                var start = i
                // "El Govern", "La Generalitat": drop the leading article.
                while start < end, connectors.contains(s[start].word.lowercased()) { start += 1 }
                let run = s[start...end].map(\.word)
                let name = run.joined(separator: " ")
                let first = s[start]
                let acronym = first.word.count >= 2 && first.word == first.word.uppercased() && first.word.contains { $0.isLetter }
                if first.opens, !acronym, run.count > 2, connectors.contains(run[1]) {
                    // "Derrota del Barça" or "Ajuntament de Barcelona"? Only the second half is surely a name.
                    let rest = run.dropFirst().drop { connectors.contains($0) }.joined(separator: " ")
                    if rest.count >= 3, !notTopics.contains(fold(rest)) { strong.append(rest) }
                    weak += [name, first.word]
                } else if run.count <= 5, name.count >= 3, !notTopics.contains(fold(name)), !connectors.contains(name.lowercased()) {
                    if first.opens && run.count == 1 && !acronym { weak.append(name) } else { strong.append(name) }
                }
                i = end + 1
            }
        }
        return (strong, weak)
    }

    // MARK: fetching

    struct Request: Hashable { var url: URL; var interestID: String? }

    static func feedURL(query: String, language: DiscoverLanguage) -> URL? {
        URL(string: "https://www.bing.com/news/search?q=\(SearchEngine.encode(query))&format=rss&setmkt=\(language.market)&setlang=\(language.rawValue)")
    }

    /// One request per interest (strongest first), plus general news for variety.
    static func requests(for interests: [DiscoverInterest], languages: [DiscoverLanguage], limit: Int = 12, rotation: Int = 0) -> [Request] {
        let languages = languages.isEmpty ? [.en] : languages
        var out: [Request] = []
        func add(_ query: String, _ language: DiscoverLanguage, _ id: String?) {
            guard let u = feedURL(query: query, language: language) else { return }
            let r = Request(url: u, interestID: id)
            if !out.contains(r) { out.append(r) }
        }
        let generalCount = interests.count >= 4 ? 2 : 6
        for i in interests {
            guard out.count < limit - generalCount else { break }
            let query = i.kind == .site ? "site:\(i.value)" : (words(i.value).count > 1 ? "\"\(i.value)\"" : i.value)
            // A followed topic has no known language: look in each of the user's.
            let editions = i.language.map { [$0] } ?? (i.kind == .site ? [languages[0]] : Array(languages.prefix(2)))
            for l in editions { add(query, l, i.id) }
        }
        for n in 0..<generalCount {
            let l = languages[n % languages.count]
            let topics = l.generalTopics
            add(topics[(n / languages.count + (interests.count >= 4 ? rotation : 0)) % topics.count], l, nil)
        }
        return out
    }

    /// Reads one RSS answer.
    static func parse(_ data: Data, interestID: String?) -> [DiscoverArticle] {
        let reader = RSSReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        parser.parse()
        return reader.items.compactMap { item in
            guard let raw = item["link"], let link = URL(string: raw), let url = target(of: link),
                  let title = item["title"].map(clean), !title.isEmpty,
                  let date = item["pubDate"].flatMap(date(from:)) else { return nil }
            let source = item["News:Source"].map(clean) ?? ""
            return DiscoverArticle(url: url, title: title, source: source.isEmpty ? (URLInput.bareHost(url) ?? "") : source,
                                   excerpt: clean(item["description"] ?? ""), image: item["News:Image"].flatMap(imageURL), date: date,
                                   interestID: interestID)
        }
    }

    /// Bing wraps some links in a click counter; go straight to the article instead.
    static func target(of link: URL) -> URL? {
        var url = link
        if let host = link.host?.lowercased(), host.hasSuffix("bing.com"), link.path.contains("apiclick") {
            guard let s = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "url" })?.value,
                  let u = URL(string: s) else { return nil }
            url = u
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http", url.host != nil else { return nil }
        return url
    }

    static func imageURL(_ s: String) -> URL? {
        guard let u = URL(string: s, relativeTo: URL(string: "https://www.bing.com")),
              var c = URLComponents(url: u.absoluteURL, resolvingAgainstBaseURL: false) else { return nil }
        c.scheme = "https"
        if c.host == "www.bing.com" { c.queryItems = (c.queryItems ?? []) + [("w", "720"), ("h", "405"), ("c", "14")].map { URLQueryItem(name: $0.0, value: $0.1) } }
        return c.url
    }

    private static func date(from s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z"] {
            f.dateFormat = format
            if let d = f.date(from: s.trimmingCharacters(in: .whitespacesAndNewlines)) { return d }
        }
        return nil
    }

    private static func clean(_ s: String) -> String {
        var t = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        for (e, c) in [("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "), ("&amp;", "&")] {
            t = t.replacingOccurrences(of: e, with: c)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    // MARK: ordering

    static func isHidden(_ host: String, _ hidden: [String]) -> Bool {
        hidden.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Scores every candidate, drops repeats and what was already read or dismissed, then mixes
    /// subjects and sources so that one interest doesn't fill the screen.
    static func rank(_ candidates: [DiscoverArticle], interests: [DiscoverInterest], feedback: Feedback,
                     read: Set<String> = [], now: Date = Date(), limit: Int = 60) -> [DiscoverArticle] {
        let byID = Dictionary(interests.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let topics = interests.filter { $0.kind == .topic }.map { (id: $0.id, words: " " + words(fold($0.value)).joined(separator: " ") + " ") }
        let hiddenTopics = feedback.hiddenInterests.filter { $0.hasPrefix("topic:") }
            .map { " " + words(String($0.dropFirst(6))).joined(separator: " ") + " " }

        func score(_ a: DiscoverArticle) -> Double? {
            let age = max(0, now.timeIntervalSince(a.date))
            guard age <= maxAge, !feedback.opened.contains(a.id), !feedback.dismissed.contains(a.id), !read.contains(a.id),
                  !isHidden(a.host, feedback.hiddenSites) else { return nil }
            let text = " " + words(fold(a.title)).joined(separator: " ") + " "
            guard !hiddenTopics.contains(where: { text.contains($0) }) else { return nil }
            var s = 0.25
            if let id = a.interestID {
                guard let i = byID[id] else { return nil }   // no longer an interest
                s = (i.isFollowed ? 1 : 0.35 + 0.65 * i.weight) * (feedback.affinity[id] ?? 1)
            }
            // Matches other interests too: more likely to matter.
            s *= 1 + 0.25 * Double(min(3, topics.filter { $0.id != a.interestID && text.contains($0.words) }.count))
            s *= pow(0.5, age / 86_400)                                       // half as relevant each day
            s *= pow(0.6, Double(min(6, feedback.views[a.id] ?? 0)))          // shown before, never tapped
            if a.image == nil { s *= 0.6 }
            return s
        }

        var pool: [(article: DiscoverArticle, score: Double)] = candidates.compactMap { a in score(a).map { (a, $0) } }
        pool.sort { ($0.score, $1.article.id) > ($1.score, $0.article.id) }

        // The same story: same address, or nearly the same headline in another paper.
        var ids = Set<String>(), headlines: [Set<String>] = []
        pool = pool.filter { p in
            guard ids.insert(p.article.id).inserted else { return false }
            let w = Set(words(fold(p.article.title)).filter { $0.count >= 4 })
            if w.count >= 3, headlines.contains(where: { Double($0.intersection(w).count) / Double($0.union(w).count) >= 0.6 }) { return false }
            headlines.append(w)
            return true
        }

        var out: [DiscoverArticle] = []
        while !pool.isEmpty && out.count < limit {
            let recent = out.suffix(5)
            var best = 0, bestScore = -1.0
            for (i, p) in pool.enumerated() {
                if p.score <= bestScore { break }   // sorted: nothing further down can win
                let sameSubject = recent.filter { $0.interestID == p.article.interestID }.count
                let sameSource = recent.filter { $0.host == p.article.host }.count
                let s = p.score * pow(0.5, Double(sameSubject)) * pow(0.4, Double(sameSource))
                if s > bestScore { best = i; bestScore = s }
            }
            out.append(pool.remove(at: best).article)
        }
        return out
    }
}

/// Collects the child elements of every <item>.
private final class RSSReader: NSObject, XMLParserDelegate {
    var items: [[String: String]] = []
    private var item: [String: String]?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        if name == "item" { item = [:] }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(data: block, encoding: .utf8) ?? "" }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if name == "item", let done = item { items.append(done); item = nil } else if item != nil { item![name] = text }
        text = ""
    }
}
