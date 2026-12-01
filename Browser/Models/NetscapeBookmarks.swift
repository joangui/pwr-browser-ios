import Foundation

/// Reads and writes the "Netscape bookmark file" format that Chrome uses for
/// Bookmarks → Export bookmarks / Import bookmarks and settings.
enum NetscapeBookmarks {

    // MARK: import
    private final class Node {
        var title: String
        var url: URL?
        var kids: [Node]?
        var role: String?
        var added: Date?
        init(title: String, url: URL? = nil, folder: Bool, role: String? = nil, added: Date? = nil) {
            self.title = title; self.url = url; self.kids = folder ? [] : nil; self.role = role; self.added = added
        }
        func toBookmark() -> Bookmark {
            Bookmark(title: title, url: url, children: kids?.map { $0.toBookmark() }, added: added ?? Date(), role: role)
        }
    }

    /// Parses an exported bookmarks file into a single folder named `folderTitle`.
    static func parse(_ html: String, folderTitle: String = "Imported from Chrome") -> Bookmark {
        let root = Node(title: folderTitle, folder: true)
        var stack: [Node] = []
        var pendingFolder: Node?
        let ns = html as NSString
        guard let tagRE = try? NSRegularExpression(pattern: #"<(/?)(dl|h3|a)\b([^>]*)>"#, options: [.caseInsensitive]) else {
            return root.toBookmark()
        }

        for m in tagRE.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let closing = m.range(at: 1).length > 0
            let tag = ns.substring(with: m.range(at: 2)).lowercased()
            let attrs = ns.substring(with: m.range(at: 3))
            let afterTag = m.range.location + m.range.length

            switch (tag, closing) {
            case ("dl", false):
                if let f = pendingFolder { stack.append(f); pendingFolder = nil }
                else { stack.append(stack.last ?? root) }
            case ("dl", true):
                if !stack.isEmpty { stack.removeLast() }
            case ("h3", false):
                let name = text(in: ns, from: afterTag, until: "</h3>")
                let toolbar = attribute("PERSONAL_TOOLBAR_FOLDER", in: attrs)?.lowercased() == "true"
                let f = Node(title: name, folder: true, role: toolbar ? "toolbar" : nil, added: date(attribute("ADD_DATE", in: attrs)))
                (stack.last ?? root).kids?.append(f)
                pendingFolder = f
            case ("a", false):
                guard let href = attribute("HREF", in: attrs).map(decodeEntities), let url = URL(string: href) else { continue }
                let title = text(in: ns, from: afterTag, until: "</a>")
                let link = Node(title: title.isEmpty ? href : title, url: url, folder: false, added: date(attribute("ADD_DATE", in: attrs)))
                (stack.last ?? root).kids?.append(link)
            default:
                break
            }
        }
        return root.toBookmark()
    }

    private static func text(in ns: NSString, from location: Int, until closing: String) -> String {
        let r = ns.range(of: closing, options: .caseInsensitive, range: NSRange(location: location, length: ns.length - location))
        let end = r.location == NSNotFound ? min(location + 500, ns.length) : r.location
        let raw = ns.substring(with: NSRange(location: location, length: end - location))
        return decodeEntities(raw.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func attribute(_ name: String, in attrs: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: name + #"\s*=\s*"([^"]*)""#, options: .caseInsensitive) else { return nil }
        let ns = attrs as NSString
        guard let m = re.firstMatch(in: attrs, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    private static func date(_ s: String?) -> Date? {
        guard let s, let secs = TimeInterval(s) else { return nil }
        return Date(timeIntervalSince1970: secs)
    }

    static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s
        if let re = try? NSRegularExpression(pattern: #"&#(x?)([0-9a-fA-F]+);"#) {
            let ns = out as NSString
            var result = ""
            var last = 0
            for m in re.matches(in: out, range: NSRange(location: 0, length: ns.length)) {
                result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
                let hex = m.range(at: 1).length > 0
                let num = ns.substring(with: m.range(at: 2))
                if let v = UInt32(num, radix: hex ? 16 : 10), let sc = Unicode.Scalar(v) { result.unicodeScalars.append(sc) }
                last = m.range.location + m.range.length
            }
            result += ns.substring(from: last)
            out = result
        }
        return out.replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: export
    static func export(_ root: Bookmark) -> String {
        var lines = [
            "<!DOCTYPE NETSCAPE-Bookmark-file-1>",
            "<!-- This is an automatically generated file.",
            "     It will be read and overwritten.",
            "     DO NOT EDIT! -->",
            "<META HTTP-EQUIV=\"Content-Type\" CONTENT=\"text/html; charset=UTF-8\">",
            "<TITLE>Bookmarks</TITLE>",
            "<H1>Bookmarks</H1>",
            "<DL><p>"
        ]
        func write(_ b: Bookmark, indent: Int) {
            let pad = String(repeating: "    ", count: indent)
            let date = Int(b.added.timeIntervalSince1970)
            if let kids = b.children {
                let toolbar = b.role == "toolbar" ? " PERSONAL_TOOLBAR_FOLDER=\"true\"" : ""
                lines.append("\(pad)<DT><H3 ADD_DATE=\"\(date)\"\(toolbar)>\(escape(b.title))</H3>")
                lines.append("\(pad)<DL><p>")
                kids.forEach { write($0, indent: indent + 1) }
                lines.append("\(pad)</DL><p>")
            } else if let url = b.url {
                lines.append("\(pad)<DT><A HREF=\"\(escape(url.absoluteString))\" ADD_DATE=\"\(date)\">\(escape(b.title))</A>")
            }
        }
        (root.children ?? []).forEach { write($0, indent: 1) }
        lines.append("</DL><p>")
        return lines.joined(separator: "\n") + "\n"
    }

    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
