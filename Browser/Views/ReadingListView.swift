import SwiftUI

struct ReadingListView: View {
    @EnvironmentObject var readingList: ReadingListStore
    @Environment(\.dismiss) private var dismiss
    @State private var showUnreadOnly = false
    @State private var query = ""

    private var shown: [ReadingItem] {
        readingList.items.filter { item in
            (!showUnreadOnly || !item.isRead) &&
            (query.isEmpty || item.title.localizedCaseInsensitiveContains(query) || item.site.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        List {
            ForEach(shown) { item in
                Button { open(item) } label: { ReadingRow(item: item) }
                    .swipeActions(edge: .leading) {
                        Button { readingList.setRead(item.id, !item.isRead) } label: {
                            Label(item.isRead ? "Unread" : "Read", systemImage: item.isRead ? "circle.fill" : "checkmark.circle")
                        }
                        .tint(.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { readingList.remove(item.id) } label: { Label("Delete", systemImage: "trash") }
                    }
                    .contextMenu {
                        if item.savedFile != nil {
                            Button { open(item) } label: { Label("Open Saved Copy", systemImage: "doc.richtext") }
                        }
                        Button { open(item, live: true) } label: { Label("Open Live Page", systemImage: "globe") }
                        Button { open(item, newTab: true) } label: { Label("Open in New Tab", systemImage: "plus.square.on.square") }
                        Button { readingList.setRead(item.id, !item.isRead) } label: {
                            Label(item.isRead ? "Mark as Unread" : "Mark as Read", systemImage: item.isRead ? "circle" : "checkmark.circle")
                        }
                        Button { UIPasteboard.general.url = item.url } label: { Label("Copy Link", systemImage: "doc.on.doc") }
                        Button { ShareSheet.present([item.url]) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                        Button(role: .destructive) { readingList.remove(item.id) } label: { Label("Delete", systemImage: "trash") }
                    }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Search Reading List")
        .overlay {
            if readingList.items.isEmpty {
                ContentUnavailableView("No Articles", systemImage: "eyeglasses",
                                       description: Text("Tap Share › Add to Reading List (or “Read later” in the reader). Obert keeps an unlocked copy you can read offline."))
            } else if shown.isEmpty && showUnreadOnly && query.isEmpty {
                ContentUnavailableView("All Caught Up", systemImage: "checkmark.circle", description: Text("You’ve read everything on your list."))
            }
        }
        .navigationTitle("Reading List")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Picker("", selection: $showUnreadOnly) {
                    Text("All").tag(false)
                    Text("Unread (\(readingList.unread.count))").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 240)
            }
            ToolbarItem(placement: .bottomBar) {
                Button("Clear Read", role: .destructive) { readingList.clearRead() }
                    .disabled(!readingList.items.contains { $0.isRead })
            }
        }
    }

    private func open(_ item: ReadingItem, live: Bool = false, newTab: Bool = false) {
        let tabs = TabManager.shared
        if newTab || tabs.selected == nil || tabs.selected?.isPrivate == true {
            let tab = tabs.openTab(url: nil, isPrivate: false, select: true)
            tab.openReadingItem(item, live: live)
        } else {
            tabs.selected?.openReadingItem(item, live: live)
        }
        dismiss()
    }
}

struct ReadingRow: View {
    let item: ReadingItem

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Favicon(url: item.url, size: 40)
                .overlay(alignment: .topLeading) {
                    if !item.isRead {
                        Circle().fill(Color.accentColor).frame(width: 10, height: 10)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                            .offset(x: -4, y: -4)
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(item.isRead ? .secondary : .primary)
                    .lineLimit(2)
                if !item.excerpt.isEmpty {
                    Text(item.excerpt).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 6) {
                    Text(item.site)
                    if item.minutes > 0 { Text("·"); Text("\(item.minutes) min") }
                    if item.savedFile != nil {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                            .accessibilityLabel("Saved for offline reading")
                    }
                    Spacer(minLength: 0)
                    Text(item.added, format: .relative(presentation: .named))
                }
                .font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}
