import Foundation
import Combine

struct ReadingItem: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: URL
    var title: String
    var site: String
    var excerpt: String = ""
    var added: Date = Date()
    var isRead = false
    /// File name (in ReadingListStore.directory) of the saved, already-unlocked copy.
    var savedFile: String?
    var words: Int = 0

    var minutes: Int { words > 0 ? max(1, Int((Double(words) / 220).rounded())) : 0 }
}

/// "Read later" queue. Each item keeps a clean, self-contained copy of the article
/// (taken from the unlocked reader text, images inlined) so it can be read offline.
@MainActor
final class ReadingListStore: ObservableObject {
    static let shared = ReadingListStore()
    private static let file = "reading-list.json"

    @Published private(set) var items: [ReadingItem]   // newest first

    static var directory: URL {
        let dir = JSONStore.directory.appendingPathComponent("ReadingList", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private init() {
        items = JSONStore.load([ReadingItem].self, from: Self.file) ?? []
    }

    var unread: [ReadingItem] { items.filter { !$0.isRead } }

    /// Same article regardless of #fragment or tracking parameters.
    nonisolated static func key(_ url: URL) -> String {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
        c.fragment = nil
        c.scheme = c.scheme?.lowercased()
        c.host = c.host?.lowercased().replacingOccurrences(of: "www.", with: "", options: .anchored)
        let tracking: Set<String> = ["fbclid", "gclid", "mc_cid", "mc_eid", "igshid", "ref", "ref_src", "s", "smid"]
        let kept = (c.queryItems ?? []).filter { q in
            let n = q.name.lowercased()
            return !n.hasPrefix("utm_") && !tracking.contains(n)
        }
        c.queryItems = kept.isEmpty ? nil : kept
        var s = c.string ?? url.absoluteString
        if s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func item(for url: URL?) -> ReadingItem? {
        guard let url else { return nil }
        let k = Self.key(url)
        return items.first { Self.key($0.url) == k }
    }

    func contains(_ url: URL?) -> Bool { item(for: url) != nil }

    @discardableResult
    func add(url: URL, title: String) -> ReadingItem {
        if let existing = item(for: url), let i = items.firstIndex(where: { $0.id == existing.id }) {
            var it = items.remove(at: i)
            it.isRead = false
            if !title.isEmpty { it.title = title }
            items.insert(it, at: 0)
            save()
            return it
        }
        let it = ReadingItem(url: url, title: title.isEmpty ? URLInput.display(url) : title,
                             site: URLInput.bareHost(url) ?? "")
        items.insert(it, at: 0)
        save()
        return it
    }

    /// Stores the offline copy for an item.
    func attachSnapshot(to id: UUID, html: String, title: String?, excerpt: String?, words: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        let name = "\(id.uuidString).html"
        let url = Self.directory.appendingPathComponent(name)
        guard (try? Data(html.utf8).write(to: url, options: .atomic)) != nil else { return }
        items[i].savedFile = name
        if let title, !title.isEmpty { items[i].title = title }
        if let excerpt, !excerpt.isEmpty { items[i].excerpt = excerpt }
        if words > 0 { items[i].words = words }
        save()
    }

    func savedHTML(for item: ReadingItem) -> String? {
        guard let name = item.savedFile else { return nil }
        return try? String(contentsOf: Self.directory.appendingPathComponent(name), encoding: .utf8)
    }

    func setRead(_ id: UUID, _ read: Bool) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].isRead != read else { return }
        items[i].isRead = read
        save()
    }

    func markRead(url: URL?) {
        guard let it = item(for: url), !it.isRead else { return }
        setRead(it.id, true)
    }

    func remove(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let name = items[i].savedFile {
            try? FileManager.default.removeItem(at: Self.directory.appendingPathComponent(name))
        }
        items.remove(at: i)
        save()
    }

    func remove(url: URL) { if let it = item(for: url) { remove(it.id) } }

    func clearRead() {
        for id in items.filter({ $0.isRead }).map({ $0.id }) { remove(id) }
    }

    private func save() { JSONStore.save(items, to: Self.file) }
}
