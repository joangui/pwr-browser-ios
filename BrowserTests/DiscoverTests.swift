import XCTest
@testable import Obert

final class DiscoverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_798_675_200)   // 2026-12-31 00:00 UTC
    private func u(_ s: String) -> URL { URL(string: s)! }
    private func visit(_ url: String, _ title: String, daysAgo: Double = 1) -> DiscoverEngine.Visit {
        .init(url: u(url), title: title, date: now.addingTimeInterval(-daysAgo * 86_400))
    }
    private func article(_ n: Int, _ title: String, host: String = "a.cat", interest: String? = nil, hoursAgo: Double = 1) -> DiscoverArticle {
        DiscoverArticle(url: u("https://\(host)/story-\(n)"), title: title, source: host, image: u("https://img.test/\(n).jpg"),
                        date: now.addingTimeInterval(-hoursAgo * 3600), interestID: interest)
    }

    func testNamesInHeadlines() {
        let a = DiscoverEngine.names(in: "La gigafactoria de Móra la Nova competirà amb Alemanya")
        XCTAssertEqual(a.strong, ["Móra la Nova", "Alemanya"])
        let b = DiscoverEngine.names(in: "Pedro Sánchez anuncia más ayudas para l'Ajuntament de Barcelona")
        XCTAssertEqual(b.strong, ["Pedro Sánchez", "Ajuntament de Barcelona"])
        let c = DiscoverEngine.names(in: "Vaga de trens a Rodalies")
        XCTAssertEqual(c.strong, ["Rodalies"])
        XCTAssertEqual(c.weak, ["Vaga"])
        let d = DiscoverEngine.names(in: "Derrota del Barça amb els suplents de Lamine Yamal")
        XCTAssertEqual(d.strong, ["Barça", "Lamine Yamal"])
        XCTAssertTrue(DiscoverEngine.names(in: "How Google Plans to Change Its Search Engine Forever").strong.isEmpty)
        XCTAssertEqual(DiscoverEngine.headline("Una història de submarins | VilaWeb"), "Una història de submarins")
    }

    func testLanguages() {
        XCTAssertEqual(DiscoverLanguage.detect("El Govern aprova un pla amb els sindicats per als trens"), .ca)
        XCTAssertEqual(DiscoverLanguage.detect("El Gobierno aprueba un plan con los sindicatos para los trenes"), .es)
        XCTAssertEqual(DiscoverLanguage.detect("The plan for the trains and what is next"), .en)
        XCTAssertEqual(DiscoverLanguage.preferred(["en-ES", "ca-ES", "es-ES", "ja"]), [.en, .ca, .es])
        XCTAssertEqual(DiscoverLanguage.preferred(["ja"]), [.en])
    }

    func testInterestsComeFromRepeatedReading() {
        let v = [
            visit("https://www.ara.cat/esports/barca-guanya_1_500001.html", "El Barça guanya amb gols de Lamine Yamal | Ara"),
            visit("https://www.ara.cat/esports/barca-perd_1_500002.html", "Derrota del Barça amb els suplents de Lamine Yamal | Ara", daysAgo: 2),
            visit("https://www.ara.cat/politica/pla_1_500003.html", "El Govern aprova el pla dels trens amb Renfe | Ara"),
            visit("https://www.google.com/search?q=placa+solar", "placa solar - Google Search", daysAgo: 1),
            visit("https://www.google.com/search?q=placa+solar", "placa solar - Google Search", daysAgo: 3),
            visit("https://www.google.com/search?q=only+once", "only once - Google Search"),
            visit("https://mail.example.com/inbox", "Inbox (3) Missatge de Maria Puig sobre el Barça"),
            visit("https://www.ara.cat/vell_1_400000.html", "Tot sobre el vell Tramvia Blau amb els veïns", daysAgo: 60)
        ]
        let found = DiscoverEngine.interests(from: v, now: now)
        let ids = found.map(\.id)
        XCTAssertTrue(ids.contains("topic:barca"))
        XCTAssertTrue(ids.contains("topic:lamine yamal"))
        XCTAssertTrue(ids.contains("topic:placa solar"))
        XCTAssertTrue(ids.contains("site:ara.cat"))
        XCTAssertFalse(ids.contains("topic:renfe"), "read about once only")
        XCTAssertFalse(ids.contains("topic:only once"))
        XCTAssertFalse(ids.contains("topic:maria puig"), "not an article page")
        XCTAssertFalse(ids.contains { $0.contains("tramvia") }, "older than a month")
        XCTAssertEqual(found.first { $0.id == "topic:barca" }?.value, "Barça")
        XCTAssertEqual(found.first { $0.id == "topic:barca" }?.language, .ca)
    }

    func testParsesFeed() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8" ?><rss version="2.0" xmlns:News="https://www.bing.com/news/search?q=x&amp;format=rss"><channel><title>x</title>
        <item><title>L&#39;Espanyol &amp;amp; el derbi</title><link>http://www.bing.com/news/apiclick.aspx?ref=FexRss&amp;aid=&amp;tid=1&amp;url=https%3a%2f%2fokdiario.com%2fderbi-1.html%3fa%3d1&amp;c=2&amp;mkt=es-es</link>
        <description>Text</description><pubDate>Tue, 29 Dec 2026 11:19:00 GMT</pubDate><News:Source>Okdiario</News:Source>
        <News:Image>http://www.bing.com/th?id=ONUT.abc&amp;pid=News</News:Image></item>
        <item><title>Dos</title><link>https://www.goal.com/es/noticias/x/blt1</link><description/><pubDate>Wed, 30 Dec 2026 09:03:00 GMT</pubDate>
        <News:Image>/th?id=ONUT.def&amp;pid=News</News:Image></item>
        <item><title>Bad</title><link>javascript:alert(1)</link><pubDate>Wed, 30 Dec 2026 09:03:00 GMT</pubDate></item>
        </channel></rss>
        """
        let items = DiscoverEngine.parse(Data(xml.utf8), interestID: "topic:x")
        XCTAssertEqual(items.count, 2)
        let first = try XCTUnwrap(items.first)
        XCTAssertEqual(first.url.absoluteString, "https://okdiario.com/derbi-1.html?a=1")
        XCTAssertEqual(first.title, "L'Espanyol & el derbi")
        XCTAssertEqual(first.source, "Okdiario")
        XCTAssertEqual(first.image?.absoluteString, "https://www.bing.com/th?id=ONUT.abc&pid=News&w=720&h=405&c=14")
        XCTAssertEqual(first.date, Date(timeIntervalSince1970: 1_798_543_140))
        XCTAssertEqual(items[1].source, "goal.com")
        XCTAssertEqual(items[1].image?.host, "www.bing.com")
        XCTAssertTrue(DiscoverEngine.parse(Data("<html>no".utf8), interestID: nil).isEmpty)
    }

    func testRequests() {
        let i = [DiscoverInterest(kind: .topic, value: "Móra la Nova", language: .ca), DiscoverInterest(kind: .site, value: "ara.cat", language: .ca),
                 DiscoverInterest(kind: .topic, value: "energia", isFollowed: true)]
        let r = DiscoverEngine.requests(for: i, languages: [.ca, .es])
        XCTAssertTrue(r[0].url.absoluteString.contains("q=%22M%C3%B3ra%20la%20Nova%22&format=rss&setmkt=ca-ES"))
        XCTAssertTrue(r[1].url.absoluteString.contains("q=site%3Aara.cat"))
        XCTAssertEqual(r.filter { $0.interestID == "topic:energia" }.count, 2)
        XCTAssertEqual(r.filter { $0.interestID == nil }.count, 6)
        let many = (0..<30).map { DiscoverInterest(kind: .topic, value: "tema \($0)", language: .ca) }
        XCTAssertLessThanOrEqual(DiscoverEngine.requests(for: many, languages: [.ca]).count, 12)
    }

    func testRankingFiltersAndMixes() {
        let interests = [DiscoverInterest(kind: .topic, value: "Barça", weight: 1), DiscoverInterest(kind: .topic, value: "Rodalies", weight: 0.4)]
        var f = DiscoverEngine.Feedback()
        let subjects = ["porter lesionat", "fitxatge davanter", "estadi obres", "entrenador renova", "cantera debuta", "socis assemblea"]
        var c = subjects.enumerated().map { article($0.offset, "Barça \($0.element)", host: "s\($0.offset).cat", interest: "topic:barca") }
        c.append(article(20, "Retards avui a la línia nord", host: "r.cat", interest: "topic:rodalies"))
        c.append(article(21, "Una notícia general qualsevol", host: "g.cat"))
        c.append(article(22, "Barça antiga crònica", interest: "topic:barca", hoursAgo: 24 * 9))
        c.append(article(23, "Notícia d'un interès oblidat", interest: "topic:gone"))
        var out = DiscoverEngine.rank(c, interests: interests, feedback: f, now: now)
        XCTAssertEqual(out.count, 8)
        XCTAssertEqual(out[0].interestID, "topic:barca")
        XCTAssertTrue(out.prefix(4).contains { $0.interestID == "topic:rodalies" }, "a weaker interest still shows up early")

        f.dismissed = [c[0].id]; f.opened = [c[1].id]; f.hiddenSites = ["s2.cat"]; f.hiddenInterests = ["topic:rodalies"]
        out = DiscoverEngine.rank(c, interests: DiscoverEngine.merge(followed: [], inferred: interests, feedback: f), feedback: f, read: [c[3].id], now: now)
        XCTAssertEqual(Set(out.map(\.id)), [c[4].id, c[5].id, c[7].id])
    }

    func testRankingDropsRepeatedStories() {
        let c = [article(1, "Vaga de trens aquest divendres a Rodalies", host: "a.cat"), article(2, "Vaga de trens aquest divendres a Rodalies de Catalunya", host: "b.cat"),
                 article(1, "Vaga de trens", host: "a.cat")]
        XCTAssertEqual(DiscoverEngine.rank(c, interests: [], feedback: .init(), now: now).count, 1)
    }

    func testShownWithoutTapSinks() {
        let c = [article(1, "Primera cosa important", host: "a.cat"), article(2, "Segona història diferent", host: "b.cat", hoursAgo: 3)]
        var f = DiscoverEngine.Feedback()
        XCTAssertEqual(DiscoverEngine.rank(c, interests: [], feedback: f, now: now).first?.id, c[0].id)
        f.views = [c[0].id: 3]
        XCTAssertEqual(DiscoverEngine.rank(c, interests: [], feedback: f, now: now).first?.id, c[1].id)
    }
}
