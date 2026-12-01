import Foundation
import Combine

struct Bookmark: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String
    var url: URL?
    var children: [Bookmark]?
    var added = Date()
    /// "toolbar" for Chrome's Bookmarks bar, "favorites" for our own Favorites folder.
    var role: String?

    var isFolder: Bool { children != nil }

    static func folder(_ title: String, role: String? = nil, children: [Bookmark] = []) -> Bookmark {
        Bookmark(title: title, url: nil, children: children, role: role)
    }
    static func link(_ title: String, _ url: URL) -> Bookmark {
        Bookmark(title: title, url: url, children: nil)
    }

    /// All links below this node (depth-first).
    var allLinks: [Bookmark] {
        guard let children else { return url == nil ? [] : [self] }
        return children.flatMap { $0.allLinks }
    }
    /// All folders below this node, with depth, for pickers.
    func allFolders(depth: Int = 0) -> [(Bookmark, Int)] {
        guard let children else { return [] }
        return [(self, depth)] + children.flatMap { $0.allFolders(depth: depth + 1) }
    }
}

@MainActor
final class BookmarkStore: ObservableObject {
    static let shared = BookmarkStore()
    private static let file = "bookmarks.json"

    @Published private(set) var root: Bookmark

    private init() {
        if let saved = JSONStore.load(Bookmark.self, from: Self.file) {
            root = saved
        } else {
            root = .folder("Bookmarks", children: [
                .folder("Favorites", role: "favorites"),
                .folder("Mobile bookmarks")
            ])
        }
    }

    private func save() { JSONStore.save(root, to: Self.file) }

    // MARK: queries
    func node(_ id: UUID) -> Bookmark? { find(id, in: root) }
    private func find(_ id: UUID, in n: Bookmark) -> Bookmark? {
        if n.id == id { return n }
        for c in n.children ?? [] { if let f = find(id, in: c) { return f } }
        return nil
    }

    var favoritesFolder: Bookmark? { root.children?.first { $0.role == "favorites" } }
    var mobileFolderID: UUID { root.children?.first { $0.title == "Mobile bookmarks" }?.id ?? root.id }

    /// Favorites folder links, then links from any imported Chrome "Bookmarks bar".
    var favorites: [Bookmark] {
        var out = favoritesFolder?.children?.filter { !$0.isFolder } ?? []
        func collectToolbars(_ n: Bookmark) {
            if n.role == "toolbar" { out += n.children?.filter { !$0.isFolder } ?? [] }
            n.children?.forEach(collectToolbars)
        }
        collectToolbars(root)
        return out
    }

    var allLinks: [Bookmark] { root.allLinks }

    func isBookmarked(_ url: URL?) -> Bool {
        guard let s = url?.absoluteString else { return false }
        return allLinks.contains { $0.url?.absoluteString == s }
    }

    // MARK: mutations
    func add(_ item: Bookmark, to folderID: UUID? = nil) {
        let target = folderID ?? mobileFolderID
        _ = mutate(&root, id: target) { $0.children?.append(item) }
        save()
    }

    func addLink(title: String, url: URL, to folderID: UUID? = nil) {
        add(.link(title.isEmpty ? (url.host ?? url.absoluteString) : title, url), to: folderID)
    }

    func update(_ id: UUID, title: String, url: URL?) {
        _ = mutate(&root, id: id) { b in
            b.title = title
            if !b.isFolder { b.url = url }
        }
        save()
    }

    func remove(_ id: UUID) {
        _ = remove(id, from: &root)
        save()
    }

    func removeLinks(matching url: URL) {
        let s = url.absoluteString
        for b in allLinks where b.url?.absoluteString == s { _ = remove(b.id, from: &root) }
        save()
    }

    func move(in folderID: UUID, from: IndexSet, to: Int) {
        _ = mutate(&root, id: folderID) { $0.children?.move(fromOffsets: from, toOffset: to) }
        save()
    }

    func importFolder(_ folder: Bookmark) {
        _ = mutate(&root, id: root.id) { $0.children?.append(folder) }
        save()
    }

    func replaceAll(with newRoot: Bookmark) { root = newRoot; save() }

    // MARK: helpers
    @discardableResult
    private func mutate(_ node: inout Bookmark, id: UUID, _ f: (inout Bookmark) -> Void) -> Bool {
        if node.id == id { f(&node); return true }
        guard var kids = node.children else { return false }
        for i in kids.indices where mutate(&kids[i], id: id, f) {
            node.children = kids
            return true
        }
        return false
    }

    private func remove(_ id: UUID, from node: inout Bookmark) -> Bool {
        guard var kids = node.children else { return false }
        if let i = kids.firstIndex(where: { $0.id == id }) {
            kids.remove(at: i); node.children = kids; return true
        }
        for i in kids.indices where remove(id, from: &kids[i]) {
            node.children = kids
            return true
        }
        return false
    }
}
