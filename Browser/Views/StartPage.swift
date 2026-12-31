import SwiftUI

struct Favicon: View {
    let url: URL?
    var size: CGFloat = 28

    var body: some View {
        let host = URLInput.bareHost(url) ?? "?"
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(hue: Double(host.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360, saturation: 0.35, brightness: 0.85))
            Text(String(host.prefix(1)).uppercased())
                .font(.system(size: size * 0.48, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
            if let h = url?.host, let icon = URL(string: "https://www.google.com/s2/favicons?domain=\(h)&sz=128") {
                AsyncImage(url: icon) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFit().padding(size * 0.16)
                            .background(Color(.systemBackground))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            }
        }
        .frame(width: size, height: size)
    }
}

struct StartPage: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject var bookmarks: BookmarkStore
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var readingList: ReadingListStore
    @EnvironmentObject var updates: UpdateChecker
    @EnvironmentObject var clipboard: ClipboardWatcher
    @EnvironmentObject var discover: DiscoverStore
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        ScrollViewReader { scroll in
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(spacing: 10) {
                    Image(systemName: tab.isPrivate ? "hand.raised.fill" : "lock.open.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(tab.isPrivate ? .purple : .orange)
                    Text(tab.isPrivate ? "Private Browsing" : "Obert")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Spacer()
                    Button { TabManager.shared.requestedSheet = .settings } label: {
                        Image(systemName: "gearshape").font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary)
                            .frame(width: 40, height: 40)
                    }
                    .accessibilityLabel("Settings")
                }
                .padding(.top, 36)

                if clipboard.hasLink {
                    CopiedLinkCard(tab: tab)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if let update = updates.banner, !tab.isPrivate {
                    UpdateBanner(update: update) { url in tab.load(url) }
                }

                if tab.isPrivate {
                    Text("Obert won’t remember the pages you visit, your search history or your AutoFill information after you close these tabs.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }

                let favs = Array(bookmarks.favorites.prefix(12))
                if !favs.isEmpty {
                    section("Favorites") {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(favs) { b in tile(title: b.title, url: b.url) }
                        }
                    }
                }

                let top = tab.isPrivate ? [] : history.topSites(limit: 8)
                if !top.isEmpty {
                    section("Frequently Visited") {
                        LazyVGrid(columns: columns, spacing: 18) {
                            ForEach(top) { e in tile(title: URLInput.bareHost(e.url) ?? e.title, url: e.url) }
                        }
                    }
                }

                let toRead = tab.isPrivate ? [] : Array(readingList.unread.prefix(3))
                if !toRead.isEmpty {
                    section("Reading List") {
                        VStack(spacing: 0) {
                            ForEach(toRead) { item in
                                Button { tab.openReadingItem(item) } label: { ReadingRow(item: item) }
                                    .buttonStyle(.plain)
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .contextMenu {
                                        Button { tab.openReadingItem(item, live: true) } label: { Label("Open Live Page", systemImage: "globe") }
                                        Button { readingList.setRead(item.id, true) } label: { Label("Mark as Read", systemImage: "checkmark.circle") }
                                        Button(role: .destructive) { readingList.remove(item.id) } label: { Label("Delete", systemImage: "trash") }
                                    }
                                if item.id != toRead.last?.id { Divider().padding(.leading, 64) }
                            }
                        }
                        .padding(.vertical, 6)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }

                if favs.isEmpty && top.isEmpty && !tab.isPrivate {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Paywalls are unlocked automatically", systemImage: "lock.open")
                        Label("Ads and trackers are blocked", systemImage: "shield.lefthalf.filled")
                        Label("Import your Chrome bookmarks in Settings", systemImage: "square.and.arrow.down")
                        Label("Passwords fill in from Chrome via iOS AutoFill", systemImage: "key")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
                }

                if !tab.isPrivate { DiscoverSection(tab: tab).id("discover") }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 30)
        }
        .refreshable { if !tab.isPrivate { await discover.refresh() } }
        .background(Color(.systemBackground))
        .task {
            // For the automated screenshots
            guard ProcessInfo.processInfo.arguments.contains("-scrollToDiscover") else { return }
            try? await Task.sleep(for: .seconds(12))
            scroll.scrollTo("discover", anchor: .top)
        }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title3.weight(.bold))
            content()
        }
    }

    private func tile(title: String, url: URL?) -> some View {
        Button {
            if let url { tab.load(url) }
        } label: {
            VStack(spacing: 6) {
                Favicon(url: url, size: 58)
                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
                Text(title).font(.caption).foregroundStyle(.primary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let url {
                Button { TabManager.shared.openTab(url: url, select: false) } label: { Label("Open in New Tab", systemImage: "plus.square.on.square") }
                Button { ClipboardWatcher.copy(url) } label: { Label("Copy Link", systemImage: "doc.on.doc") }
            }
        }
    }
}

/// "Obert x.y is available" card on the start page; Update hands the build to SideStore.
struct UpdateBanner: View {
    let update: UpdateChecker.Available
    let openFallback: (URL) -> Void
    @EnvironmentObject var updates: UpdateChecker

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.down.app.fill").font(.system(size: 28)).foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 4) {
                Text("Obert \(update.version) is available").font(.subheadline.weight(.semibold))
                if !update.notes.isEmpty {
                    Text(update.notes).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 10) {
                    Button("Update") { updates.install(update, fallback: openFallback) }
                        .buttonStyle(.borderedProminent).tint(.orange).controlSize(.small)
                    Button("Later") { withAnimation { updates.dismissedBuild = update.build } }
                        .controlSize(.small)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// "Link you copied": one tap opens a link copied in another app (WhatsApp, X, Mail…).
/// Uses the system Paste button, so iOS doesn't ask for permission.
struct CopiedLinkCard: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject var clipboard: ClipboardWatcher

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "link")
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(.orange)
                .frame(width: 40, height: 40)
                .background(Color.orange.opacity(0.14), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Link you copied").font(.subheadline.weight(.semibold))
                Text("Paste to open it here, without the paywall").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            PasteButton(payloadType: String.self) { strings in
                let text = strings.first ?? ""
                Task { @MainActor in
                    clipboard.markHandled()
                    if let url = ClipboardWatcher.firstURL(in: text) { tab.load(url) } else if !text.isEmpty { tab.submit(text) }
                }
            }
            .buttonBorderShape(.capsule)
            .labelStyle(.titleAndIcon)
            .tint(.orange)
            Button { withAnimation { clipboard.markHandled() } } label: {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
            }
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
