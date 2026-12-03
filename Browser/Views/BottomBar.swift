import SwiftUI

struct BottomBar: View {
    @ObservedObject var tab: BrowserTab
    @Binding var editing: Bool
    @Binding var showTabs: Bool
    @Binding var sheet: BrowserSheet?
    @EnvironmentObject var tabs: TabManager
    @EnvironmentObject var bookmarks: BookmarkStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var readingList: ReadingListStore

    var body: some View {
        VStack(spacing: 6) {
            if settings.addressBar == .bottom {
                AddressPill(tab: tab, editing: $editing)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }
            HStack {
                barButton("chevron.backward", enabled: tab.canGoBack) { tab.goBack() }
                Spacer()
                barButton("chevron.forward", enabled: tab.canGoForward) { tab.goForward() }
                Spacer()
                shareButton
                Spacer()
                barButton("sparkles", enabled: true) { sheet = .ai }
                    .accessibilityLabel("AI Assistant")
                Spacer()
                barButton("book", enabled: true) { sheet = .bookmarks }
                    .contextMenu {
                        Button { sheet = .addBookmark } label: { Label("Add Bookmark", systemImage: "plus") }
                        Button { sheet = .readingList } label: { Label("Reading List", systemImage: "eyeglasses") }
                        Button { sheet = .history } label: { Label("History", systemImage: "clock") }
                        Button { sheet = .downloads } label: { Label("Downloads", systemImage: "arrow.down.circle") }
                        Button { sheet = .settings } label: { Label("Settings", systemImage: "gearshape") }
                    }
                Spacer()
                tabsButton
            }
            .padding(.horizontal, 22)
            .padding(.top, settings.addressBar == .top ? 6 : 0)
            .padding(.bottom, 2)
        }
        .background(alignment: .top) {
            Rectangle().fill(.bar).ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) { Divider() }
        }
        .tint(tab.isPrivate ? .purple : .accentColor)
    }

    private func barButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { Haptics.tap(); action() }) {
            Image(systemName: icon).font(.system(size: 20, weight: .regular)).frame(width: 44, height: 40)
        }
        .disabled(!enabled)
    }

    private var shareButton: some View {
        Menu {
            if let url = tab.url, !tab.showsStartPage {
                Button { ShareSheet.present([url]) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                Button { ClipboardWatcher.copy(url) } label: { Label("Copy Link", systemImage: "doc.on.doc") }
                Button { sheet = .addBookmark } label: { Label("Add Bookmark", systemImage: "book") }
                if readingList.contains(url) {
                    Button { readingList.remove(url: url) } label: { Label("Remove from Reading List", systemImage: "eyeglasses") }
                } else {
                    Button { tab.addToReadingList() } label: { Label("Add to Reading List", systemImage: "eyeglasses") }
                }
                if bookmarks.isBookmarked(url) {
                    Button(role: .destructive) { bookmarks.removeLinks(matching: url) } label: { Label("Remove Bookmark", systemImage: "bookmark.slash") }
                }
                Divider()
            }
            Button { tabs.openTab() } label: { Label("New Tab", systemImage: "plus.square.on.square") }
            Button { tabs.openTab(isPrivate: true) } label: { Label("New Private Tab", systemImage: "hand.raised") }
            Divider()
            Button { sheet = .readingList } label: { Label("Reading List", systemImage: "eyeglasses") }
            Button { sheet = .history } label: { Label("History", systemImage: "clock") }
            Button { sheet = .downloads } label: { Label("Downloads", systemImage: "arrow.down.circle") }
            Button { sheet = .settings } label: { Label("Settings", systemImage: "gearshape") }
        } label: {
            Image(systemName: "square.and.arrow.up").font(.system(size: 20)).frame(width: 44, height: 40)
        }
    }

    private var tabsButton: some View {
        Button {
            Haptics.tap()
            tab.captureThumbnail { showTabs = true }
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 5).stroke(lineWidth: 1.6).frame(width: 22, height: 22)
                Text("\(tab.isPrivate ? tabs.privateTabs.count : tabs.tabs.count)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
            .frame(width: 44, height: 40)
        }
        .contextMenu {
            Button { tabs.openTab() } label: { Label("New Tab", systemImage: "plus") }
            Button { tabs.openTab(isPrivate: true) } label: { Label("New Private Tab", systemImage: "hand.raised") }
            if let last = tabs.recentlyClosed.first {
                Button { tabs.reopen(last) } label: { Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward") }
            }
            Button(role: .destructive) { tabs.close(tab) } label: { Label("Close This Tab", systemImage: "xmark") }
        }
    }
}

/// The address bar when it sits at the top of the screen (Settings › General › Address Bar).
struct TopAddressBar: View {
    @ObservedObject var tab: BrowserTab
    @Binding var editing: Bool

    var body: some View {
        AddressPill(tab: tab, editing: $editing)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(alignment: .bottom) {
                Rectangle().fill(.bar).ignoresSafeArea(edges: .top)
                    .overlay(alignment: .bottom) { Divider() }
            }
            .tint(tab.isPrivate ? .purple : .accentColor)
    }
}

struct AddressPill: View {
    @ObservedObject var tab: BrowserTab
    @Binding var editing: Bool
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var tabs: TabManager

    var body: some View {
        HStack(spacing: 4) {
            pageMenu
            Button { editing = true } label: {
                HStack(spacing: 5) {
                    if tab.showsStartPage || tab.url == nil {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        Text("Search or enter website").foregroundStyle(.secondary)
                    } else {
                        if tab.url?.scheme == "https" {
                            Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                        } else if tab.url?.scheme == "http" {
                            Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                        }
                        Text(settings.showFullAddress ? URLInput.full(tab.url) : URLInput.display(tab.url))
                            .foregroundStyle(.primary)
                            .truncationMode(settings.showFullAddress ? .middle : .tail)
                    }
                }
                .font(.system(size: 16))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu { addressMenu }
            if tab.hasLoginForm && settings.showPasswordButton && !tab.showsStartPage {
                Button { PasswordManager.fill(tab) } label: {
                    Image(systemName: "key.fill").font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.orange).frame(width: 30, height: 34)
                }
                .accessibilityLabel("Fill password from your password manager")
                .contextMenu {
                    Button { PasswordManager.fill(tab) } label: { Label("Fill Password", systemImage: "key.fill") }
                    Button { PasswordManager.save(tab) } label: { Label("Save Login…", systemImage: "square.and.arrow.down") }
                    Button { PasswordManager.openAutoFillSettings() } label: { Label("Set Up AutoFill", systemImage: "gearshape") }
                }
            }
            paywallIndicator
            if !tab.showsStartPage {
                Button { tab.isLoading ? tab.stop() : tab.reload() } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium)).frame(width: 34, height: 34)
                }
                .foregroundStyle(.primary)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 46)
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tab.isPrivate ? Color.purple.opacity(0.18) : Color(.secondarySystemBackground))
        }
        .overlay(alignment: .bottom) {
            if tab.isLoading && tab.progress < 1 {
                GeometryReader { g in
                    Capsule().fill(Color.accentColor)
                        .frame(width: max(8, g.size.width * tab.progress), height: 2.5)
                        .animation(.linear(duration: 0.2), value: tab.progress)
                }
                .frame(height: 2.5)
                .padding(.horizontal, 10)
            }
        }
    }

    /// Long-press on the address bar (like Safari): copy, paste and go, close tab / other tabs.
    @ViewBuilder private var addressMenu: some View {
        Section {
            if let url = tab.url, !tab.showsStartPage {
                Button { ClipboardWatcher.copy(url); Haptics.success() } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
            if UIPasteboard.general.hasStrings || UIPasteboard.general.hasURLs {
                Button {
                    let text = UIPasteboard.general.url?.absoluteString ?? UIPasteboard.general.string ?? ""
                    tab.submit(text)
                } label: { Label("Paste and Go", systemImage: "doc.on.clipboard") }
            }
        }
        if let url = tab.url, !tab.showsStartPage {
            Section {
                Button { tab.listen() } label: { Label("Listen to Page", systemImage: "headphones") }
                if !ReadingListStore.shared.contains(url) {
                    Button { tab.addToReadingList() } label: { Label("Add to Reading List", systemImage: "eyeglasses") }
                }
            }
        }
        Section {
            Button { tabs.openTab(isPrivate: tab.isPrivate) } label: { Label("New Tab", systemImage: "plus.square.on.square") }
            if let last = tabs.recentlyClosed.first, !tab.isPrivate {
                Button { tabs.reopen(last) } label: { Label("Reopen Closed Tab", systemImage: "arrow.uturn.backward") }
            }
            Button(role: .destructive) { tabs.close(tab) } label: { Label("Close Tab", systemImage: "xmark") }
            if (tab.isPrivate ? tabs.privateTabs.count : tabs.tabs.count) > 1 {
                Button(role: .destructive) { tabs.closeOthers(keeping: tab) } label: {
                    Label("Close Other Tabs", systemImage: "xmark.square")
                }
            }
        }
    }

    private var pageMenu: some View {
        Menu {
          if !tab.showsStartPage {
            Section {
                Button { tab.readerView() } label: { Label("Reader View", systemImage: "doc.plaintext") }
                Button { tab.listen() } label: { Label("Listen to Page", systemImage: "headphones") }
                Button { tab.unlockPaywall() } label: { Label("Unlock Paywall", systemImage: "lock.open") }
                Button { tab.showFindInPage() } label: { Label("Find on Page", systemImage: "doc.text.magnifyingglass") }
                Button { tab.translate() } label: { Label("Translate Page", systemImage: "character.bubble") }
            }
            Section {
                Button { tab.toggleDesktopMode() } label: {
                    Label(tab.desktopMode ? "Request Mobile Website" : "Request Desktop Website",
                          systemImage: tab.desktopMode ? "iphone" : "desktopcomputer")
                }
                ControlGroup {
                    Button { tab.zoom(by: -0.1) } label: { Label("Smaller", systemImage: "textformat.size.smaller") }
                    Button { tab.resetZoom() } label: { Text("100%") }
                    Button { tab.zoom(by: 0.1) } label: { Label("Larger", systemImage: "textformat.size.larger") }
                }
            }
            Section {
                Button { tab.startElementPicker() } label: { Label("Hide an Element…", systemImage: "eye.slash") }
                if !settings.hiddenSelectors(for: tab.url).isEmpty {
                    Button {
                        settings.clearHidden(for: tab.url)
                        tab.webView.reload()
                    } label: {
                        Label("Show Hidden Elements (\(settings.hiddenSelectors(for: tab.url).count))", systemImage: "eye")
                    }
                }
                Button {
                    settings.toggleBlocking(tab.url)
                    tab.webView.reload()
                } label: {
                    Label(settings.isBlockingDisabled(tab.url) ? "Turn On Ad Blocking for This Site" : "Turn Off Ad Blocking for This Site",
                          systemImage: settings.isBlockingDisabled(tab.url) ? "checkmark.shield" : "shield.slash")
                }
                Button { settings.toggleExcluded(tab.url) } label: {
                    Label(settings.isExcluded(tab.url) ? "Allow Paywall Unlock on This Site" : "Never Unlock on This Site",
                          systemImage: "nosign")
                }
            }
            Section {
                Button { PasswordManager.fill(tab) } label: { Label("Fill Password (Bitwarden)", systemImage: "key.fill") }
                Button { PasswordManager.save(tab) } label: { Label("Save Login to Bitwarden…", systemImage: "key.viewfinder") }
            }
          }
            Section {
                Button { tabs.requestedSheet = .settings } label: { Label("Browser Settings", systemImage: "gearshape") }
            }
        } label: {
            Image(systemName: "textformat.size").font(.system(size: 15, weight: .medium))
                .frame(width: 34, height: 34).foregroundStyle(.primary)
        }
    }

    @ViewBuilder private var paywallIndicator: some View {
        switch tab.paywall {
        case .none:
            EmptyView()
        case .detected:
            Button { tab.unlockPaywall() } label: {
                Image(systemName: "lock.open.fill").foregroundStyle(.orange).frame(width: 30, height: 34)
            }
            .accessibilityLabel("Unlock paywall")
        case .working:
            ProgressView().controlSize(.small).frame(width: 30, height: 34)
        case .unlocked:
            Button { tab.readerView() } label: {
                Image(systemName: "checkmark.shield.fill").foregroundStyle(.green).frame(width: 30, height: 34)
            }
            .accessibilityLabel("Paywall unlocked — open reader view")
        case .failed:
            Button { tab.readerView() } label: {
                Image(systemName: "lock.slash").foregroundStyle(.secondary).frame(width: 30, height: 34)
            }
            .accessibilityLabel("Could not unlock")
        }
    }
}
