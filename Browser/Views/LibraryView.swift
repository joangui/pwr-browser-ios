import SwiftUI
import QuickLook

enum LibrarySection: String, CaseIterable, Identifiable {
    case bookmarks = "Bookmarks", readingList = "Reading List", history = "History", downloads = "Downloads"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .bookmarks: return "book"
        case .readingList: return "eyeglasses"
        case .history: return "clock"
        case .downloads: return "arrow.down.circle"
        }
    }
}

struct LibraryView: View {
    @State var initial: LibrarySection
    let onOpen: (URL, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var bookmarks: BookmarkStore

    var body: some View {
        NavigationStack {
            Group {
                switch initial {
                case .bookmarks: FolderView(folderID: bookmarks.root.id, onOpen: onOpen)
                case .readingList: ReadingListView()
                case .history: HistoryListView(onOpen: onOpen)
                case .downloads: DownloadsListView()
                }
            }
            .safeAreaInset(edge: .top) {
                Picker("", selection: $initial) {
                    ForEach(LibrarySection.allCases) { s in Image(systemName: s.icon).tag(s) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.bottom, 6)
                .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Bookmarks
struct FolderView: View {
    let folderID: UUID
    let onOpen: (URL, Bool) -> Void
    @EnvironmentObject var bookmarks: BookmarkStore
    @State private var editing: Bookmark?
    @State private var newFolder = false
    @State private var newFolderName = ""

    var body: some View {
        let folder = bookmarks.node(folderID)
        List {
            ForEach(folder?.children ?? []) { item in
                if item.isFolder {
                    NavigationLink {
                        FolderView(folderID: item.id, onOpen: onOpen)
                    } label: {
                        Label(item.title, systemImage: item.role == "favorites" ? "star" : "folder")
                    }
                    .contextMenu { folderMenu(item) }
                } else if let url = item.url {
                    Button { onOpen(url, false) } label: {
                        HStack(spacing: 12) {
                            Favicon(url: url, size: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).foregroundStyle(.primary).lineLimit(1)
                                Text(URLInput.display(url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .contextMenu {
                        Button { onOpen(url, true) } label: { Label("Open in New Tab", systemImage: "plus.square.on.square") }
                        Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "doc.on.doc") }
                        Button { editing = item } label: { Label("Edit", systemImage: "pencil") }
                        Button(role: .destructive) { bookmarks.remove(item.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }
            .onDelete { idx in
                let kids = folder?.children ?? []
                idx.map { kids[$0].id }.forEach(bookmarks.remove)
            }
            .onMove { from, to in bookmarks.move(in: folderID, from: from, to: to) }
        }
        .overlay {
            if (folder?.children ?? []).isEmpty {
                ContentUnavailableView("No Bookmarks", systemImage: "book",
                                       description: Text("Add pages from the share menu, or import your Chrome bookmarks in Settings."))
            }
        }
        .navigationTitle(folder?.title ?? "Bookmarks")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("New Folder") { newFolderName = ""; newFolder = true }
                Spacer()
                EditButton()
            }
        }
        .sheet(item: $editing) { b in EditBookmarkView(bookmark: b) }
        .alert("New Folder", isPresented: $newFolder) {
            TextField("Name", text: $newFolderName)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let name = newFolderName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { bookmarks.add(.folder(name), to: folderID) }
            }
        }
    }

    @ViewBuilder private func folderMenu(_ item: Bookmark) -> some View {
        Button {
            for link in item.allLinks.prefix(20) { if let u = link.url { onOpen(u, true) } }
        } label: { Label("Open All in New Tabs", systemImage: "plus.square.on.square") }
        Button { editing = item } label: { Label("Rename", systemImage: "pencil") }
        if item.role != "favorites" {
            Button(role: .destructive) { bookmarks.remove(item.id) } label: { Label("Delete Folder", systemImage: "trash") }
        }
    }
}

struct EditBookmarkView: View {
    let bookmark: Bookmark
    @EnvironmentObject var bookmarks: BookmarkStore
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var url = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                if !bookmark.isFolder {
                    TextField("Address", text: $url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .navigationTitle(bookmark.isFolder ? "Edit Folder" : "Edit Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        bookmarks.update(bookmark.id, title: title, url: URL(string: url))
                        dismiss()
                    }
                    .disabled(title.isEmpty)
                }
            }
            .onAppear { title = bookmark.title; url = bookmark.url?.absoluteString ?? "" }
        }
    }
}

struct AddBookmarkView: View {
    @State var title: String
    let url: URL?
    @EnvironmentObject var bookmarks: BookmarkStore
    @Environment(\.dismiss) private var dismiss
    @State private var folderID: UUID?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        Favicon(url: url, size: 40)
                        VStack(alignment: .leading) {
                            TextField("Title", text: $title)
                            Text(url?.absoluteString ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Section("Location") {
                    Picker("Folder", selection: Binding(get: { folderID ?? bookmarks.mobileFolderID }, set: { folderID = $0 })) {
                        ForEach(bookmarks.root.allFolders().filter { $0.0.id != bookmarks.root.id }, id: \.0.id) { pair in
                            Text(String(repeating: "   ", count: max(0, pair.1 - 1)) + pair.0.title).tag(pair.0.id)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
            }
            .navigationTitle("Add Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let url { bookmarks.addLink(title: title, url: url, to: folderID ?? bookmarks.mobileFolderID) }
                        Haptics.success()
                        dismiss()
                    }
                    .disabled(url == nil)
                }
            }
        }
    }
}

// MARK: - History
struct HistoryListView: View {
    let onOpen: (URL, Bool) -> Void
    @EnvironmentObject var history: HistoryStore
    @State private var query = ""
    @State private var confirmClear = false

    private var grouped: [(String, [HistoryEntry])] {
        let cal = Calendar.current
        let items = query.isEmpty ? Array(history.entries.prefix(1000)) : history.search(query, limit: 300)
        let groups = Dictionary(grouping: items) { cal.startOfDay(for: $0.date) }
        let fmt = DateFormatter()
        fmt.dateStyle = .full
        return groups.keys.sorted(by: >).map { day in
            let label = cal.isDateInToday(day) ? "Today" : cal.isDateInYesterday(day) ? "Yesterday" : fmt.string(from: day)
            return (label, groups[day]!.sorted { $0.date > $1.date })
        }
    }

    var body: some View {
        List {
            ForEach(grouped, id: \.0) { section in
                Section(section.0) {
                    ForEach(section.1) { e in
                        Button { onOpen(e.url, false) } label: {
                            HStack(spacing: 12) {
                                Favicon(url: e.url, size: 28)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(e.title.isEmpty ? URLInput.display(e.url) : e.title).foregroundStyle(.primary).lineLimit(1)
                                    Text(URLInput.display(e.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(e.date, style: .time).font(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .swipeActions { Button(role: .destructive) { history.remove([e.id]) } label: { Label("Delete", systemImage: "trash") } }
                        .contextMenu {
                            Button { onOpen(e.url, true) } label: { Label("Open in New Tab", systemImage: "plus.square.on.square") }
                            Button { UIPasteboard.general.url = e.url } label: { Label("Copy Link", systemImage: "doc.on.doc") }
                            Button { BookmarkStore.shared.addLink(title: e.title, url: e.url) } label: { Label("Add to Bookmarks", systemImage: "book") }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search History")
        .overlay {
            if history.entries.isEmpty {
                ContentUnavailableView("No History", systemImage: "clock", description: Text("Pages you visit appear here."))
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button("Clear…", role: .destructive) { confirmClear = true }.disabled(history.entries.isEmpty)
            }
        }
        .confirmationDialog("Clear history", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("The Last Hour", role: .destructive) { history.clear(since: Date().addingTimeInterval(-3600)) }
            Button("Today", role: .destructive) { history.clear(since: Calendar.current.startOfDay(for: Date())) }
            Button("All History", role: .destructive) { history.clear() }
        }
    }
}

// MARK: - Downloads
struct DownloadsListView: View {
    @EnvironmentObject var downloads: DownloadManager
    @State private var preview: URL?

    var body: some View {
        List {
            ForEach(downloads.items) { item in DownloadRow(item: item) { preview = item.localURL } }
                .onDelete { idx in idx.map { downloads.items[$0] }.forEach(downloads.delete) }
        }
        .overlay {
            if downloads.items.isEmpty {
                ContentUnavailableView("No Downloads", systemImage: "arrow.down.circle",
                                       description: Text("Downloaded files are kept in Files › On My iPhone › Obert › Downloads."))
            }
        }
        .quickLookPreview($preview)
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DownloadRow: View {
    @ObservedObject var item: DownloadItem
    let onOpen: () -> Void
    @EnvironmentObject var downloads: DownloadManager

    var body: some View {
        Button(action: { if item.state == .finished { onOpen() } }) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(.tint).frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.filename).foregroundStyle(.primary).lineLimit(1)
                    switch item.state {
                    case .running: ProgressView(value: item.progress)
                    case .finished: Text(item.sizeText).font(.caption).foregroundStyle(.secondary)
                    case .failed(let msg): Text(msg).font(.caption).foregroundStyle(.red).lineLimit(1)
                    }
                }
                if item.state == .running {
                    Button { downloads.cancel(item) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                }
            }
        }
        .contextMenu {
            if let url = item.localURL, item.state == .finished {
                Button { ShareSheet.present([url]) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
            }
            Button(role: .destructive) { downloads.delete(item) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var icon: String {
        let ext = (item.filename as NSString).pathExtension.lowercased()
        switch ext {
        case "pdf": return "doc.richtext"
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return "photo"
        case "mp4", "mov", "m4v": return "film"
        case "mp3", "m4a", "wav": return "music.note"
        case "zip", "gz", "rar", "7z": return "doc.zipper"
        case "html", "htm": return "doc.text"
        default: return "doc"
        }
    }
}
