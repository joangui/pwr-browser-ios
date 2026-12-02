import XCTest
import AVFoundation
@testable import Obert

final class URLInputTests: XCTestCase {
    func testDomainsBecomeHTTPS() {
        XCTAssertEqual(URLInput.resolve("example.com", engine: .google).absoluteString, "https://example.com")
        XCTAssertEqual(URLInput.resolve("uoc.edu/estudis", engine: .google).absoluteString, "https://uoc.edu/estudis")
        XCTAssertEqual(URLInput.resolve("  www.ara.cat  ", engine: .google).absoluteString, "https://www.ara.cat")
    }

    func testFullURLsAreKept() {
        XCTAssertEqual(URLInput.resolve("http://example.com/a?b=1", engine: .google).absoluteString, "http://example.com/a?b=1")
    }

    func testLocalAddresses() {
        XCTAssertEqual(URLInput.resolve("localhost:8080", engine: .google).absoluteString, "http://localhost:8080")
        XCTAssertEqual(URLInput.resolve("192.168.1.1", engine: .google).absoluteString, "http://192.168.1.1")
    }

    func testSearches() {
        XCTAssertEqual(URLInput.resolve("hello world", engine: .google).absoluteString, "https://www.google.com/search?q=hello%20world")
        XCTAssertEqual(URLInput.resolve("a&b=c", engine: .duckduckgo).absoluteString, "https://duckduckgo.com/?q=a%26b%3Dc")
        XCTAssertEqual(URLInput.resolve("swift", engine: .bing).host, "www.bing.com")
        XCTAssertEqual(URLInput.searchQuery(in: URL(string: "https://www.google.com/search?q=caf%C3%A8")), "cafè")
    }

    func testBareHost() {
        XCTAssertEqual(URLInput.bareHost(URL(string: "https://www.lavanguardia.com/x")), "lavanguardia.com")
    }
}

final class NetscapeBookmarksTests: XCTestCase {
    let chromeExport = """
    <!DOCTYPE NETSCAPE-Bookmark-file-1>
    <!-- This is an automatically generated file. -->
    <META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">
    <TITLE>Bookmarks</TITLE>
    <H1>Bookmarks</H1>
    <DL><p>
        <DT><H3 ADD_DATE="1700000000" LAST_MODIFIED="1700000001" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3>
        <DL><p>
            <DT><A HREF="https://www.uoc.edu/" ADD_DATE="1700000002" ICON="data:image/png;base64,AAA">UOC</A>
            <DT><H3 ADD_DATE="1700000003">News &amp; Press</H3>
            <DL><p>
                <DT><A HREF="https://www.ara.cat/?a=1&amp;b=2" ADD_DATE="1700000004">Ara &#8211; Diari</A>
            </DL><p>
        </DL><p>
        <DT><H3 ADD_DATE="1700000005">Other bookmarks</H3>
        <DL><p>
            <DT><A HREF="https://github.com/" ADD_DATE="1700000006">GitHub</A>
        </DL><p>
    </DL><p>
    """

    func testParseChromeExport() {
        let root = NetscapeBookmarks.parse(chromeExport)
        XCTAssertEqual(root.title, "Imported from Chrome")
        XCTAssertEqual(root.children?.count, 2)
        let bar = root.children![0]
        XCTAssertEqual(bar.title, "Bookmarks bar")
        XCTAssertEqual(bar.role, "toolbar")
        XCTAssertEqual(bar.children?.first?.url?.absoluteString, "https://www.uoc.edu/")
        let news = bar.children![1]
        XCTAssertEqual(news.title, "News & Press")
        XCTAssertEqual(news.children?.first?.title, "Ara – Diari")
        XCTAssertEqual(news.children?.first?.url?.absoluteString, "https://www.ara.cat/?a=1&b=2")
        XCTAssertEqual(root.allLinks.count, 3)
    }

    func testExportRoundTrip() {
        let root = NetscapeBookmarks.parse(chromeExport)
        let wrapper = Bookmark.folder("Bookmarks", children: [root])
        let html = NetscapeBookmarks.export(wrapper)
        XCTAssertTrue(html.hasPrefix("<!DOCTYPE NETSCAPE-Bookmark-file-1>"))
        let again = NetscapeBookmarks.parse(html)
        XCTAssertEqual(again.allLinks.map { $0.url?.absoluteString }, root.allLinks.map { $0.url?.absoluteString })
        XCTAssertEqual(again.allLinks.map(\.title), root.allLinks.map(\.title))
    }
}

final class ContentBlockerTests: XCTestCase {
    func testBlocklistIsValidJSON() throws {
        // Unit tests run hosted inside the app, so Bundle.main is the app bundle.
        let url = try XCTUnwrap(Bundle.main.url(forResource: "blocklist", withExtension: "json"))
        let rules = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]]
        XCTAssertGreaterThan(rules?.count ?? 0, 50)
    }

    func testPaywallScriptsAreBundled() {
        for name in ["shim", "Readability", "unlock", "detector"] {
            XCTAssertNotNil(Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "JS"), "\(name).js missing")
        }
    }
}

final class ReadingListTests: XCTestCase {
    func testSameArticleKey() {
        let a = URL(string: "https://www.ara.cat/societat/article.html?utm_source=x&id=3#comments")!
        let b = URL(string: "https://ara.cat/societat/article.html?id=3")!
        XCTAssertEqual(ReadingListStore.key(a), ReadingListStore.key(b))
        XCTAssertNotEqual(ReadingListStore.key(b), ReadingListStore.key(URL(string: "https://ara.cat/societat/article.html?id=4")!))
    }

    func testReadingTime() {
        var item = ReadingItem(url: URL(string: "https://example.com")!, title: "t", site: "example.com")
        XCTAssertEqual(item.minutes, 0)
        item.words = 1100
        XCTAssertEqual(item.minutes, 5)
    }
}

@MainActor
final class SpeechRateTests: XCTestCase {
    func testRatesStayInRangeAndGrow() {
        let rates = SpeechPlayer.rates.map { SpeechPlayer.utteranceRate(for: $0) }
        XCTAssertEqual(rates, rates.sorted())
        XCTAssertEqual(SpeechPlayer.utteranceRate(for: 1), AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertTrue(rates.allSatisfy { $0 >= AVSpeechUtteranceMinimumSpeechRate && $0 <= AVSpeechUtteranceMaximumSpeechRate })
    }
}
