import Foundation
import UIKit

/// "Link you copied": notices (without reading it, so iOS shows no paste prompt) that the clipboard
/// holds a web link copied in another app, so the start page can offer to open it.
@MainActor
final class ClipboardWatcher: ObservableObject {
    static let shared = ClipboardWatcher()

    @Published private(set) var hasLink = false
    /// Clipboard contents already offered (or copied by Obert itself) aren't offered again.
    private var handledChange: Int {
        get { UserDefaults.standard.integer(forKey: "clipboardHandledChange") }
        set { UserDefaults.standard.set(newValue, forKey: "clipboardHandledChange") }
    }

    func check() {
        let pb = UIPasteboard.general
        let change = pb.changeCount
        guard change != handledChange, pb.hasStrings || pb.hasURLs else { hasLink = false; return }
        pb.detectPatterns(for: [.probableWebURL]) { result in
            let found = (try? result.get())?.contains(.probableWebURL) ?? false
            Task { @MainActor in
                ClipboardWatcher.shared.hasLink = found && UIPasteboard.general.changeCount == change
            }
        }
    }

    func markHandled() {
        handledChange = UIPasteboard.general.changeCount
        hasLink = false
    }

    /// Copies a link from inside Obert without then offering it back.
    static func copy(_ url: URL) {
        UIPasteboard.general.url = url
        shared.markHandled()
    }

    /// The first web link in shared or pasted text ("Look at this https://… 👀").
    nonisolated static func firstURL(in text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue),
           let match = detector.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
           let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            // "lavanguardia.com" without a scheme: iOS assumes http, but sites are https
            if let r = Range(match.range, in: t), !t[r].lowercased().hasPrefix("http"),
               let secure = URL(string: "https://" + t[r]) { return secure }
            return url
        }
        if !t.isEmpty, !t.contains(" "), URLInput.looksLikeHost(t) { return URL(string: "https://" + t) }
        return nil
    }
}
