import Foundation
import Combine

struct HistoryEntry: Identifiable, Codable, Hashable {
    var id = UUID()
    var url: URL
    var title: String
    var date: Date
}

@MainActor
final class HistoryStore: ObservableObject {
    static let shared = HistoryStore()
    private static let file = "history.json"
    private static let limit = 5000

    @Published private(set) var entries: [HistoryEntry]   // newest first
    private var saveWork: DispatchWorkItem?

    private init() {
        entries = JSONStore.load([HistoryEntry].self, from: Self.file) ?? []
    }

    func record(url: URL, title: String) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        if let first = entries.first, first.url == url, Date().timeIntervalSince(first.date) < 60 {
            if !title.isEmpty { entries[0].title = title }
        } else {
            entries.insert(HistoryEntry(url: url, title: title, date: Date()), at: 0)
            if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        }
        scheduleSave()
    }

    func updateTitle(for url: URL, title: String) {
        guard !title.isEmpty, let i = entries.firstIndex(where: { $0.url == url }), i < 5 else { return }
        entries[i].title = title
        scheduleSave()
    }

    func remove(_ ids: Set<UUID>) { entries.removeAll { ids.contains($0.id) }; scheduleSave() }
    func clear(since date: Date = .distantPast) { entries.removeAll { $0.date >= date }; scheduleSave(); DiscoverStore.shared.historyCleared() }

    func search(_ q: String, limit: Int = 50) -> [HistoryEntry] {
        let q = q.lowercased()
        guard !q.isEmpty else { return Array(entries.prefix(limit)) }
        var seen = Set<URL>()
        return entries.filter { e in
            guard !seen.contains(e.url) else { return false }
            let hit = e.title.lowercased().contains(q) || e.url.absoluteString.lowercased().contains(q)
            if hit { seen.insert(e.url) }
            return hit
        }.prefix(limit).map { $0 }
    }

    /// Most visited sites (one per host), for the start page.
    func topSites(limit: Int = 8) -> [HistoryEntry] {
        var counts: [String: (Int, HistoryEntry)] = [:]
        for e in entries.prefix(2000) {
            guard let h = URLInput.bareHost(e.url) else { continue }
            if let c = counts[h] { counts[h] = (c.0 + 1, c.1) } else { counts[h] = (1, e) }
        }
        return counts.values.sorted { $0.0 > $1.0 }.prefix(limit).map { v in
            var e = v.1
            e.url = URL(string: "https://\(e.url.host ?? "")/") ?? e.url
            return e
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let snapshot = entries
        let file = Self.file
        let w = DispatchWorkItem { JSONStore.save(snapshot, to: file) }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }
}
