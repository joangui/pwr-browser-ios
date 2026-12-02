import Foundation
import WebKit

/// Native side of the paywall engine. The page scripts (shim.js + Readability + unlock.js + detector.js)
/// run in an isolated content world and talk to this handler as if it were a Chrome extension background.
@MainActor
final class PaywallBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let shared = PaywallBridge()
    static let world = WKContentWorld.world(name: "ObertPaywall")
    static let handlerName = "obert"

    static let scriptSource: String = {
        ["shim", "Readability", "unlock", "detector", "picker", "logins"].compactMap { name -> String? in
            guard let url = Bundle.main.url(forResource: name, withExtension: "js", subdirectory: "JS")
                    ?? Bundle.main.url(forResource: name, withExtension: "js") else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }.joined(separator: "\n;\n")
    }()

    /// Cookie-consent banner handling runs in every frame (some consent dialogs live in iframes).
    static let cookieScriptSource: String = {
        guard let url = Bundle.main.url(forResource: "cookies", withExtension: "js", subdirectory: "JS")
                ?? Bundle.main.url(forResource: "cookies", withExtension: "js") else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }()

    static func install(on ucc: WKUserContentController) {
        ucc.addUserScript(WKUserScript(source: scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: world))
        if !cookieScriptSource.isEmpty {
            ucc.addUserScript(WKUserScript(source: cookieScriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: world))
        }
        ucc.addScriptMessageHandler(shared, contentWorld: world, name: handlerName)
    }

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        c.httpAdditionalHeaders = ["User-Agent": BrowserTab.safariUserAgent,
                                   "Accept-Language": Locale.preferredLanguages.prefix(3).joined(separator: ",")]
        return URLSession(configuration: c)
    }()

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return (nil, nil) }
        let tab = message.webView.flatMap { TabManager.shared.tab(for: $0) }
        let settings = AppSettings.shared

        switch type {
        case "GET_SETTINGS":
            return (["mode": settings.paywallMode.rawValue, "countdown": settings.countdown,
                     "cleanFetch": settings.cleanFetch, "cleanReload": settings.cleanReload,
                     "cookieBanners": settings.dismissCookieBanners, "reader": settings.readerPrefs,
                     "annoyances": settings.hideAnnoyances && !settings.isBlockingDisabled(tab?.url),
                     "hidden": settings.hiddenSelectors(for: tab?.url)], nil)

        case "LOGIN_FORM":
            tab?.hasLoginForm = (body["present"] as? Bool) ?? false
            return (["ok": true], nil)

        case "SAVE_HIDDEN":
            if let selector = body["selector"] as? String, !selector.isEmpty {
                settings.addHidden(selector, for: tab?.url)
                tab?.manager?.flash("Hidden on this site", systemImage: "eye.slash")
            }
            return (["ok": true], nil)

        case "SAVE_READER_PREFS":
            if let prefs = body["prefs"] as? [String: Any] { settings.updateReaderPrefs(prefs) }
            return (["ok": true], nil)

        case "LISTEN":
            tab?.listen()
            return (["ok": true], nil)

        case "READ_LATER":
            tab?.addToReadingList()
            return (["ok": true], nil)

        case "COOKIE_BANNER":
            return (["ok": true], nil)

        case "PAYWALL_DETECTED":
            tab?.paywall = .detected
            let excluded = settings.isExcluded(tab?.url)
            return (["mode": excluded ? "off" : settings.paywallMode.rawValue, "countdown": settings.countdown], nil)

        case "CLEAN_FETCH":
            guard let url = (body["url"] as? String).flatMap(URL.init(string:)) else { return (["ok": false], nil) }
            tab?.paywall = .working
            return (await cleanFetch(url), nil)

        case "FETCH_DATAURL":
            guard let url = (body["url"] as? String).flatMap(URL.init(string:)) else { return (["ok": false], nil) }
            return (await dataURL(url), nil)

        case "CLEAN_RELOAD":
            guard let tab, let url = (body["url"] as? String).flatMap(URL.init(string:)) else { return (["ok": false], nil) }
            tab.startCleanReload(url: url, prevLen: body["prevLen"] as? Int ?? 0)
            return (["ok": true], nil)

        case "GET_FLAGS":
            if let tab, let flag = tab.cleanFlag, flag.url.absoluteString == (body["url"] as? String),
               Date().timeIntervalSince(flag.at) < 60 {
                return (["cleanReload": true, "prevLen": flag.prevLen], nil)
            }
            return (["cleanReload": false], nil)

        case "CLEAN_DONE":
            tab?.finishCleanReload()
            return (["ok": true], nil)

        case "UNLOCK_RESULT":
            tab?.paywall = (body["ok"] as? Bool ?? false) ? .unlocked : .failed
            return (["ok": true], nil)

        default:
            return ([String: Any](), nil)
        }
    }

    private func cleanFetch(_ url: URL) async -> [String: Any] {
        var req = URLRequest(url: url)
        req.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await session.data(for: req)
            let mime = (resp as? HTTPURLResponse)?.mimeType ?? resp.mimeType ?? ""
            guard mime.contains("html") || mime.contains("xml") else { return ["ok": false] }
            let html = Self.decode(data, resp)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return ["ok": status < 400 || html.count > 2000, "status": status,
                    "url": resp.url?.absoluteString ?? url.absoluteString, "html": String(html.prefix(8_000_000))]
        } catch {
            return ["ok": false, "error": error.localizedDescription]
        }
    }

    private func dataURL(_ url: URL) async -> [String: Any] {
        guard let scheme = url.scheme, scheme.hasPrefix("http") else { return ["ok": false] }
        do {
            let (data, resp) = try await session.data(from: url)
            let type = resp.mimeType ?? "image/jpeg"
            guard type.hasPrefix("image/"), data.count < 4_000_000 else { return ["ok": false] }
            return ["ok": true, "dataUrl": "data:\(type);base64,\(data.base64EncodedString())"]
        } catch {
            return ["ok": false]
        }
    }

    static func decode(_ data: Data, _ resp: URLResponse) -> String {
        if let name = resp.textEncodingName {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId {
                let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
                if let s = String(data: data, encoding: enc) { return s }
            }
        }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
    }
}
