import XCTest
import WebKit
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
    /// Compiles every bundled rule list with WebKit itself, so a list WebKit would reject fails CI
    /// instead of silently leaving the app without ad blocking.
    @MainActor
    func testBlocklistsCompileInWebKit() throws {
        let entries = ContentBlocker.bundledEntries
        XCTAssertTrue(Set(["ads", "privacy", "annoyances"]).isSubset(of: Set(entries.map(\.group))))
        XCTAssertGreaterThan(entries.reduce(0) { $0 + $1.rules }, 50_000)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rules-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = try XCTUnwrap(WKContentRuleListStore(url: dir))
        for entry in entries {
            let url = try XCTUnwrap(ContentBlocker.resourceURL(entry.file), "\(entry.file).json missing")
            let json = try String(contentsOf: url, encoding: .utf8)
            let done = expectation(description: entry.file)
            let start = Date()
            store.compileContentRuleList(forIdentifier: entry.file, encodedContentRuleList: json) { list, error in
                XCTAssertNil(error, "\(entry.file): \(String(describing: error))")
                XCTAssertNotNil(list, entry.file)
                print("compiled \(entry.file) (\(entry.rules) rules) in \(String(format: "%.1f", Date().timeIntervalSince(start)))s")
                done.fulfill()
            }
            wait(for: [done], timeout: 300)
        }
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

final class UpdateCheckerTests: XCTestCase {
    func testParsesSideStoreSource() throws {
        let json = """
        {"name":"Obert","apps":[{"bundleIdentifier":"com.joanguisado.obert","versions":[
          {"version":"1.1.42","buildVersion":"42","localizedDescription":"Ad blocking",
           "downloadURL":"https://github.com/joangui/pwr-browser-ios/releases/download/latest/Obert.ipa","size":1}]}]}
        """
        let update = try XCTUnwrap(UpdateChecker.parse(Data(json.utf8)))
        XCTAssertEqual(update.build, 42)
        XCTAssertEqual(update.version, "1.1.42")
        XCTAssertEqual(update.notes, "Ad blocking")
    }
}

final class LinksAndAITests: XCTestCase {
    func testFindsLinkInSharedText() {
        XCTAssertEqual(ClipboardWatcher.firstURL(in: "Mira això 👀 https://www.ara.cat/politica/x.html?utm_source=wa")?.host, "www.ara.cat")
        XCTAssertEqual(ClipboardWatcher.firstURL(in: "lavanguardia.com")?.absoluteString, "https://lavanguardia.com")
        XCTAssertNil(ClipboardWatcher.firstURL(in: "just some words"))
    }

    func testModelFiltersAndDefaults() {
        let openai = ["gpt-6.1-sol", "gpt-6.1-terra", "gpt-6-luna", "gpt-5.5", "gpt-realtime", "gpt-image-1", "text-embedding-3", "o4-mini"]
            .filter(AIProvider.chatgpt.isChatModel)
        XCTAssertFalse(openai.contains("gpt-realtime"))
        XCTAssertFalse(openai.contains("text-embedding-3"))
        XCTAssertEqual(AIProvider.chatgpt.defaultModel(from: openai), "gpt-6.1-terra")
        XCTAssertEqual(AIProvider.claude.defaultModel(from: ["claude-opus-5-5", "claude-sonnet-5-5", "claude-sonnet-4-5", "claude-haiku-5-5"]), "claude-sonnet-5-5")
        let gem = ["gemini-3.8-flash", "gemini-3.6-flash", "gemini-3.5-flash-lite", "gemini-3.1-pro-preview", "gemini-3-pro-image-preview"]
            .filter(AIProvider.gemini.isChatModel)
        XCTAssertFalse(gem.contains("gemini-3-pro-image-preview"))
        XCTAssertEqual(AIProvider.gemini.defaultModel(from: gem), "gemini-3.8-flash")
    }

    @MainActor
    func testParsesSearchResultsAndText() {
        let html = """
        <div class="result"><h2><a rel="nofollow" class="result__a" href="//duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.ara.cat%2Fa.html&amp;rut=x">Títol <b>un</b></a></h2>
        <a class="result__snippet" href="x">El Govern &amp; el Parlament</a></div>
        """
        let r = WebReader.parseResults(html)
        XCTAssertEqual(r.first?["url"], "https://www.ara.cat/a.html")
        XCTAssertEqual(r.first?["title"], "Títol un")
        XCTAssertEqual(r.first?["snippet"], "El Govern & el Parlament")
        XCTAssertEqual(WebReader.text(fromHTML: "<p>Hola<script>x()</script> m&#243;n</p><p>Adéu</p>"), "Hola món\nAdéu")
    }
}

final class SettingsHelpersTests: XCTestCase {
    func testFullAddress() {
        XCTAssertEqual(URLInput.full(URL(string: "https://www.ara.cat/politica/x.html?a=1")), "www.ara.cat/politica/x.html?a=1")
        XCTAssertEqual(URLInput.full(nil), "")
    }

    func testAutoCloseIntervals() {
        XCTAssertNil(AutoCloseTabs.never.interval)
        XCTAssertEqual(AutoCloseTabs.week.interval, 7 * 86_400)
    }
}

final class PaywallRedirectTests: XCTestCase {
    private func u(_ s: String) -> URL { URL(string: s)! }

    func testSubscriptionPages() {
        XCTAssertTrue(PaywallRedirect.isSubscriptionPage(u("https://www.mundodeportivo.com/suscripcion?origin=muro")))
        XCTAssertTrue(PaywallRedirect.isSubscriptionPage(u("https://suscripciones.lavanguardia.com/")))
        XCTAssertTrue(PaywallRedirect.isSubscriptionPage(u("https://www.nytimes.com/subscription/all-access")))
        XCTAssertFalse(PaywallRedirect.isSubscriptionPage(u("https://www.mundodeportivo.com/futbol/fc-barcelona/20261203/1002345678/flick-rotaciones-partido.html")))
    }

    func testArticles() {
        XCTAssertTrue(PaywallRedirect.isArticle(u("https://www.mundodeportivo.com/futbol/fc-barcelona/20261203/1002345678/flick-rotaciones-partido.html")))
        XCTAssertTrue(PaywallRedirect.isArticle(u("https://www.ara.cat/societat/el-govern-aprova-un-nou-pla-d-habitatge_1_5012345.html")))
        XCTAssertFalse(PaywallRedirect.isArticle(u("https://www.mundodeportivo.com/")))
        XCTAssertFalse(PaywallRedirect.isArticle(u("https://www.mundodeportivo.com/futbol")))
    }

    func testSameSite() {
        XCTAssertTrue(PaywallRedirect.sameSite(u("https://www.mundodeportivo.com/a"), u("https://suscripciones.mundodeportivo.com/b")))
        XCTAssertTrue(PaywallRedirect.sameSite(u("https://www.bbc.co.uk/a"), u("https://account.bbc.co.uk/b")))
        XCTAssertFalse(PaywallRedirect.sameSite(u("https://www.mundodeportivo.com/a"), u("https://www.lavanguardia.com/b")))
    }
}
