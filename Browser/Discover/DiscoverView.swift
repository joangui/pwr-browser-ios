import SwiftUI

/// The feed under the shortcuts of a new tab.
struct DiscoverSection: View {
    @ObservedObject var tab: BrowserTab
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var discover: DiscoverStore

    var body: some View {
        if settings.discoverEnabled {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Discover").font(.title3.weight(.bold))
                    Spacer()
                    if discover.isLoading { ProgressView().controlSize(.small) }
                    Menu {
                        Button { Task { await discover.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        Button { TabManager.shared.requestedSheet = .discover } label: { Label("Manage Interests", systemImage: "slider.horizontal.3") }
                        Button { settings.discoverEnabled = false } label: { Label("Turn Off Discover", systemImage: "eye.slash") }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary)
                            .frame(width: 40, height: 32)
                    }
                    .accessibilityLabel("Discover options")
                }
                if discover.visible.isEmpty {
                    placeholder
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], spacing: 16) {
                        ForEach(discover.visible) { a in
                            DiscoverCard(article: a, tab: tab).onAppear { discover.appeared(a) }
                        }
                    }
                    if !discover.hasMore {
                        Text("You’re up to date").font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(.top, 8)
                    }
                }
            }
            .task(id: discover.lastRefresh == nil) { await discover.refreshIfNeeded() }   // again after history is cleared
        } else if !settings.discoverOfferDismissed {
            offer
        }
    }

    @ViewBuilder private var placeholder: some View {
        if discover.isLoading || (discover.lastRefresh == nil && !discover.failed) {
            ForEach(0..<2, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemBackground)).frame(height: 260)
            }
            .accessibilityHidden(true)
        } else {
            VStack(spacing: 10) {
                Text(discover.failed ? "Couldn’t load stories" : "No stories right now").font(.subheadline.weight(.semibold))
                Button("Try Again") { Task { await discover.refresh() } }.buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 28)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var offer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Discover", systemImage: "sparkles.rectangle.stack").font(.headline)
            Text("Stories about what you read, in every new tab. Obert works out your interests on this iPhone from the articles you open and the searches you repeat. To find stories it searches Bing News for those topics and sites, without cookies. Private tabs are never used.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Turn On") { withAnimation { settings.discoverEnabled = true } }.buttonStyle(.borderedProminent).tint(.orange)
                Button("Not Now") { withAnimation { settings.discoverOfferDismissed = true } }
            }
            .controlSize(.small).padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct DiscoverCard: View {
    let article: DiscoverArticle
    let tab: BrowserTab
    @EnvironmentObject var discover: DiscoverStore
    @EnvironmentObject var readingList: ReadingListStore
    @State private var liked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: open) {
                VStack(alignment: .leading, spacing: 0) {
                    if let image = article.image {
                        // The clear box fixes the shape, so the text doesn't jump when the picture arrives.
                        Color(.tertiarySystemFill)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .overlay {
                                AsyncImage(url: image) { phase in
                                    if let picture = phase.image { picture.resizable().scaledToFill() }
                                }
                                .allowsHitTesting(false)
                            }
                            .clipped()
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if let topic = discover.reason(for: article) {
                            Text(topic.value).font(.caption.weight(.semibold)).foregroundStyle(.orange).lineLimit(1)
                        }
                        Text(article.title).font(.headline).foregroundStyle(.primary)
                            .multilineTextAlignment(.leading).lineLimit(4)
                    }
                    .padding(.horizontal, 14).padding(.top, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack(spacing: 8) {
                Favicon(url: article.url, size: 18)
                Text("\(article.source) · \(article.date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow)))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    guard !liked else { return }
                    liked = true
                    discover.moreLikeThis(article)
                    Haptics.tap()
                } label: {
                    Image(systemName: liked ? "heart.fill" : "heart").foregroundStyle(liked ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                        .frame(width: 40, height: 40)
                }
                .accessibilityLabel("More like this")
                Menu { actions } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary).frame(width: 40, height: 40)
                }
                .accessibilityLabel("Story options")
            }
            .padding(.leading, 14).padding(.trailing, 4).padding(.vertical, 2)
        }
        .background(Color(.secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contextMenu { actions }
    }

    private func open() {
        discover.opened(article)
        tab.load(article.url)
    }

    @ViewBuilder private var actions: some View {
        Section {
            Button {
                discover.opened(article)
                TabManager.shared.openTab(url: article.url, select: false)
            } label: { Label("Open in New Tab", systemImage: "plus.square.on.square") }
            Button {
                readingList.add(url: article.url, title: article.title)
                TabManager.shared.flash("Added to Reading List", systemImage: "eyeglasses")
            } label: { Label("Add to Reading List", systemImage: "eyeglasses") }
            Button { ShareSheet.present([article.url]) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
        }
        Section {
            if let topic = discover.reason(for: article) {
                if !discover.isFollowed(topic) {
                    Button { discover.follow(topic) } label: { Label("Follow “\(topic.value)”", systemImage: "plus.circle") }
                }
                Button { withAnimation { discover.hideInterest(topic) } } label: { Label("Not Interested in “\(topic.value)”", systemImage: "minus.circle") }
            }
            Button { withAnimation { discover.dismiss(article) } } label: { Label("Hide This Story", systemImage: "eye.slash") }
            Button(role: .destructive) { withAnimation { discover.hideSite(article.host) } } label: {
                Label("Don’t Show \(article.host)", systemImage: "nosign")
            }
        }
    }
}

/// Settings › Discover: what the feed is based on, and how to change it.
struct DiscoverSettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var discover: DiscoverStore
    @State private var new = ""

    private var suggestions: [DiscoverInterest] {
        discover.inferred.filter { i in
            !discover.isFollowed(i) && !discover.feedback.hiddenInterests.contains(i.id)
                && !(i.kind == .site && DiscoverEngine.isHidden(i.value, discover.feedback.hiddenSites))
        }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Show Discover in New Tabs", isOn: $settings.discoverEnabled)
            } footer: {
                Text("Interests are worked out on this iPhone from the articles you open and the searches you repeat in Obert. To find stories, those topics and sites are searched on Bing News, without cookies. Pictures and site icons come from Bing and Google. Private tabs are never used, and clearing your history clears the feed.")
            }
            if settings.discoverEnabled {
                Section {
                    HStack {
                        TextField("Topic or website", text: $new).autocorrectionDisabled().onSubmit(add)
                        Button("Add", action: add).disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    ForEach(discover.followed) { row($0) }
                        .onDelete { offsets in for i in offsets.map({ discover.followed[$0] }) { discover.unfollow(i) } }
                } header: {
                    Text("Following")
                }
                Section {
                    ForEach(suggestions) { i in
                        HStack {
                            row(i)
                            Spacer()
                            Button("Follow") { discover.follow(i) }.buttonStyle(.borderless)
                        }
                        .swipeActions { Button("Hide", role: .destructive) { discover.hideInterest(i) } }
                    }
                    if suggestions.isEmpty {
                        Text("Nothing yet. Topics appear here after you read a few articles about them.").font(.footnote).foregroundStyle(.secondary)
                    }
                } header: {
                    Text("From Your Browsing")
                } footer: {
                    if !suggestions.isEmpty { Text("Swipe left to hide one.") }
                }
                Section {
                    ForEach(DiscoverLanguage.allCases) { l in
                        Toggle(l.name, isOn: Binding(get: { settings.discoverLanguages.contains(l) }, set: { on in
                            var list = settings.discoverLanguages.filter { $0 != l }
                            if on { list.append(l) }
                            if !list.isEmpty { settings.discoverLanguages = list; discover.markStale() }
                        }))
                    }
                } header: {
                    Text("Languages")
                } footer: {
                    Text("For general news and topics you add. Topics from your browsing use the language you read them in.")
                }
                if !discover.feedback.hiddenSites.isEmpty || !discover.feedback.hiddenInterests.isEmpty {
                    Section {
                        ForEach(discover.feedback.hiddenSites, id: \.self) { s in hidden(s) { discover.unhideSite(s) } }
                        ForEach(discover.feedback.hiddenInterests, id: \.self) { id in
                            hidden(String(id.drop { $0 != ":" }.dropFirst())) { discover.unhideInterest(id) }
                        }
                    } header: {
                        Text("Hidden")
                    }
                }
            }
        }
        .navigationTitle("Discover")
        .navigationBarTitleDisplayMode(.inline)
        .task { await discover.updateInterests() }
        .onDisappear { Task { await discover.refreshIfNeeded() } }   // apply changes to the page behind
    }

    private func row(_ i: DiscoverInterest) -> some View {
        HStack(spacing: 10) {
            if i.kind == .site {
                Favicon(url: URL(string: "https://\(i.value)"), size: 22)
            } else {
                Image(systemName: "number").foregroundStyle(.secondary).frame(width: 22)
            }
            Text(i.value).lineLimit(1)
        }
    }

    private func hidden(_ name: String, show: @escaping () -> Void) -> some View {
        HStack {
            Text(name).foregroundStyle(.secondary)
            Spacer()
            Button("Show Again", action: show).buttonStyle(.borderless)
        }
    }

    private func add() { discover.follow(new); new = "" }
}
