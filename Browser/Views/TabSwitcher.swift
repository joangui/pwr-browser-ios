import SwiftUI

struct TabSwitcher: View {
    @EnvironmentObject var tabs: TabManager
    @Binding var isPresented: Bool
    @State private var showPrivate: Bool = false
    @State private var confirmCloseAll = false
    @State private var undo: ClosedTab?
    @State private var undoToken = UUID()
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $showPrivate) {
                Text("\(tabs.tabs.count) Tabs").tag(false)
                Text("Private").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            let list = showPrivate ? tabs.privateTabs : tabs.tabs
            if list.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "hand.raised.fill").font(.system(size: 40)).foregroundStyle(.purple)
                    Text("Private Browsing").font(.title3.bold())
                    Text("Pages you open in private tabs aren’t saved to history and their cookies are deleted when you close them.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 18) {
                        ForEach(list) { tab in
                            TabCard(tab: tab, isSelected: tab.id == tabs.selectedID) {
                                tabs.select(tab); isPresented = false
                            } onClose: {
                                close(tab)
                            }
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                        }
                    }
                    .padding(16)
                    .padding(.bottom, undo == nil ? 0 : 50)
                }
            }

            HStack {
                Menu {
                    if !showPrivate && !tabs.recentlyClosed.isEmpty {
                        recentlyClosedMenu
                    }
                    Button(role: .destructive) { confirmCloseAll = true } label: {
                        Label("Close All \(showPrivate ? "Private " : "")Tabs", systemImage: "xmark")
                    }
                } label: { Text("Edit").frame(minWidth: 60, alignment: .leading) }
                Spacer()
                Button {
                    tabs.openTab(isPrivate: showPrivate)
                    isPresented = false
                } label: {
                    Image(systemName: "plus").font(.system(size: 22, weight: .medium)).frame(width: 44, height: 40)
                }
                .contextMenu {
                    Button { tabs.openTab(isPrivate: showPrivate); isPresented = false } label: {
                        Label(showPrivate ? "New Private Tab" : "New Tab", systemImage: "plus.square.on.square")
                    }
                    if !showPrivate && !tabs.recentlyClosed.isEmpty {
                        Section("Recently Closed") {
                            ForEach(tabs.recentlyClosed.prefix(10)) { c in
                                Button { tabs.reopen(c); isPresented = false } label: {
                                    Label(c.title, systemImage: "arrow.uturn.backward")
                                }
                            }
                        }
                    }
                }
                Spacer()
                Button("Done") {
                    if showPrivate, tabs.privateTabs.isEmpty == false, tabs.selected?.isPrivate == false {
                        tabs.select(tabs.privateTabs.last!)
                    } else if !showPrivate, tabs.selected?.isPrivate == true, let last = tabs.tabs.last {
                        tabs.select(last)
                    }
                    isPresented = false
                }
                .fontWeight(.semibold)
                .frame(minWidth: 60, alignment: .trailing)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(.bar)
        }
        .overlay(alignment: .bottom) {
            if let undo {
                UndoCapsule(title: undo.title) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        _ = tabs.reopen(undo, select: false)
                        self.undo = nil
                    }
                }
                .padding(.bottom, 70)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: undo?.id)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .tint(showPrivate ? .purple : .accentColor)
        .onAppear { showPrivate = tabs.isPrivateMode }
        .confirmationDialog("Close all tabs?", isPresented: $confirmCloseAll, titleVisibility: .visible) {
            Button("Close All Tabs", role: .destructive) { undo = nil; tabs.closeAll(isPrivate: showPrivate) }
        }
    }

    private var recentlyClosedMenu: some View {
        Menu {
            ForEach(tabs.recentlyClosed.prefix(15)) { c in
                Button { tabs.reopen(c); isPresented = false } label: { Label(c.title, systemImage: "arrow.uturn.backward") }
            }
            Divider()
            Button(role: .destructive) { tabs.clearRecentlyClosed() } label: { Label("Clear Recently Closed", systemImage: "trash") }
        } label: {
            Label("Recently Closed", systemImage: "clock.arrow.circlepath")
        }
    }

    private func close(_ tab: BrowserTab) {
        Haptics.tap()
        var record: ClosedTab?
        withAnimation(.easeOut(duration: 0.2)) { record = tabs.close(tab) }
        guard let record else { return }
        undo = record
        let token = UUID()
        undoToken = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            if undoToken == token { undo = nil }
        }
    }
}

private struct UndoCapsule: View {
    let title: String
    let onUndo: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Text("Closed “\(title)”").font(.subheadline).lineLimit(1)
            Button("Undo", action: onUndo).font(.subheadline.weight(.semibold))
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
        .padding(.horizontal, 24)
    }
}

struct TabCard: View {
    @ObservedObject var tab: BrowserTab
    let isSelected: Bool
    let onSelect: () -> Void
    let onClose: () -> Void
    @State private var dragX: CGFloat = 0
    @State private var closing = false

    var body: some View {
        // The close button must NOT be nested inside the card's Button: on iOS the outer
        // button swallows the tap, so "×" selected the tab instead of closing it.
        // Card and close button are siblings in a ZStack instead.
        ZStack(alignment: .topTrailing) {
            Button(action: onSelect) { card }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.displayTitle)
                .accessibilityHint("Opens this tab")
                .accessibilityAction(named: "Close tab") { onClose() }

            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close tab")
        }
        .offset(x: dragX)
        .rotationEffect(.degrees(Double(dragX) / 40))
        .opacity(1 - min(Double(abs(dragX)) / 320, 0.7))
        // Swipe a card sideways to close it (like Safari). Simultaneous, so vertical scrolling keeps working.
        .simultaneousGesture(
            DragGesture(minimumDistance: 18)
                .onChanged { v in
                    guard !closing else { return }
                    let dx = v.translation.width, dy = v.translation.height
                    if dragX != 0 || abs(dx) > abs(dy) * 1.6 { dragX = dx }
                }
                .onEnded { v in
                    guard !closing, dragX != 0 else { return }
                    let fling = abs(v.predictedEndTranslation.width) > 260
                    if abs(dragX) > 110 || (fling && abs(dragX) > 40) {
                        closing = true
                        withAnimation(.easeOut(duration: 0.16)) { dragX = dragX > 0 ? 520 : -520 }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { onClose() }
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { dragX = 0 }
                    }
                }
        )
    }

    private var card: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Favicon(url: tab.url, size: 16)
                Text(tab.displayTitle).font(.caption.weight(.semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Color.clear.frame(width: 34, height: 24) // room for the close button overlay
            }
            .padding(.leading, 8).padding(.trailing, 2).padding(.vertical, 4)
            .background(Color(.secondarySystemGroupedBackground))

            ZStack {
                Color(.systemBackground)
                if let img = tab.thumbnail, !tab.showsStartPage {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if !tab.showsStartPage, tab.url != nil {
                    VStack(spacing: 10) {
                        Favicon(url: tab.url, size: 52)
                        Text(URLInput.display(tab.url)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                } else {
                    Image(systemName: tab.isPrivate ? "hand.raised" : "lock.open")
                        .font(.system(size: 30)).foregroundStyle(.quaternary)
                }
            }
            .frame(height: 200)
            .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(isSelected ? Color.accentColor : Color.black.opacity(0.08), lineWidth: isSelected ? 3 : 1)
        )
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
    }
}
