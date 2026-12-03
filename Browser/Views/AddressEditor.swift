import SwiftUI

@MainActor
final class SuggestionModel: ObservableObject {
    struct Local: Identifiable, Hashable { let id = UUID(); let title: String; let url: URL; let isBookmark: Bool }
    @Published var search: [String] = []
    @Published var local: [Local] = []
    private var task: Task<Void, Never>?

    func update(_ text: String, isPrivate: Bool) {
        let q = text.trimmingCharacters(in: .whitespaces)
        task?.cancel()
        guard !q.isEmpty else { search = []; local = []; return }
        let lower = q.lowercased()

        var seen = Set<String>()
        var items: [Local] = []
        for b in BookmarkStore.shared.allLinks {
            guard let u = b.url, items.count < 3 else { continue }
            if b.title.lowercased().contains(lower) || u.absoluteString.lowercased().contains(lower), seen.insert(u.absoluteString).inserted {
                items.append(Local(title: b.title, url: u, isBookmark: true))
            }
        }
        for h in HistoryStore.shared.search(q, limit: 10) where items.count < 6 {
            if seen.insert(h.url.absoluteString).inserted {
                items.append(Local(title: h.title.isEmpty ? URLInput.display(h.url) : h.title, url: h.url, isBookmark: false))
            }
        }
        local = items

        guard AppSettings.shared.searchSuggestions, !isPrivate,
              let url = AppSettings.shared.searchEngine.suggestionsURL(q) else { search = []; return }
        task = Task {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
                  json.count > 1, let list = json[1] as? [String] else { return }
            guard !Task.isCancelled else { return }
            self.search = Array(list.prefix(6))
        }
    }
}

struct AddressEditor: View {
    @ObservedObject var tab: BrowserTab
    @Binding var isPresented: Bool
    @EnvironmentObject var settings: AppSettings
    @StateObject private var model = SuggestionModel()
    @EnvironmentObject var clipboard: ClipboardWatcher
    @State private var text = ""
    @FocusState private var focused: Bool

    private var fieldBar: some View {
        HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search or enter website", text: $text)
                        .keyboardType(.webSearch)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .focused($focused)
                        .onSubmit { go(text) }
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 46)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Button("Cancel") { isPresented = false }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.bar)
    }

    var body: some View {
        VStack(spacing: 0) {
            if settings.addressBar == .top { fieldBar }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if text.isEmpty, let url = tab.url, !tab.showsStartPage {
                        currentPageRow(url)
                    }
                    if text.isEmpty, clipboard.hasLink {
                        HStack(spacing: 12) {
                            Image(systemName: "link").foregroundStyle(.orange).frame(width: 22)
                            Text("Link you copied").font(.subheadline.weight(.semibold))
                            Spacer()
                            PasteButton(payloadType: String.self) { strings in
                                let pasted = strings.first ?? ""
                                Task { @MainActor in
                                    clipboard.markHandled()
                                    if let url = ClipboardWatcher.firstURL(in: pasted) { tab.load(url) } else { tab.submit(pasted) }
                                    isPresented = false
                                }
                            }
                            .buttonBorderShape(.capsule)
                            .tint(.orange)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 10)
                    }
                    if !model.search.isEmpty {
                        sectionHeader("\(settings.searchEngine.name) Search")
                        ForEach(model.search, id: \.self) { s in
                            row(icon: "magnifyingglass", title: s, subtitle: nil) { go(s) }
                        }
                    }
                    if !model.local.isEmpty {
                        sectionHeader("Bookmarks and History")
                        ForEach(model.local) { l in
                            row(icon: l.isBookmark ? "book" : "clock", title: l.title, subtitle: URLInput.display(l.url)) {
                                tab.load(l.url); isPresented = false
                            }
                        }
                    }
                }
                .padding(.top, 8)
            }
            .scrollDismissesKeyboard(.interactively)

            if settings.addressBar == .bottom { fieldBar }
        }
        .background(Color(.systemBackground).ignoresSafeArea())
        .onAppear {
            clipboard.check()
            text = URLInput.searchQuery(in: tab.url) ?? (tab.showsStartPage ? "" : (tab.url?.absoluteString ?? ""))
            focused = true
        }
        .onChange(of: text) { _, newValue in model.update(newValue, isPrivate: tab.isPrivate) }
    }

    private func go(_ s: String) {
        tab.submit(s)
        isPresented = false
    }

    private func currentPageRow(_ url: URL) -> some View {
        HStack(spacing: 12) {
            Favicon(url: url, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(tab.title.isEmpty ? URLInput.display(url) : tab.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button { ClipboardWatcher.copy(url); Haptics.success() } label: { Image(systemName: "doc.on.doc") }
            Button { ShareSheet.present([url]) } label: { Image(systemName: "square.and.arrow.up") }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal, 12)
    }

    private func sectionHeader(_ s: String) -> some View {
        Text(s).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 4)
    }

    private func row(icon: String, title: String, subtitle: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(.primary).lineLimit(1)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                Image(systemName: "arrow.up.left").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 20).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
