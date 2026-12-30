import Foundation
import Combine

/// The Discover feed on the start page. Like Chrome's: the stories are kept on the phone, refreshed when
/// they get old, and shown again at once in the next new tab. Unlike Chrome's: interests are worked out
/// here from Obert's own history, and only the resulting searches leave the phone, without cookies.
@MainActor
final class DiscoverStore: ObservableObject {
    static let shared = DiscoverStore()
    private static let file = "discover.json"
    /// Older than this: refresh when a new tab opens.
    static let staleAfter: TimeInterval = 3 * 3600
    /// Older than this: don't show it while the new one loads.
    static let expiresAfter: TimeInterval = 48 * 3600
    static let pageSize = 10

    private struct Saved: Codable {
        var articles: [DiscoverArticle] = []
        var refreshed: Date?
        var followed: [DiscoverInterest] = []
        var feedback = DiscoverEngine.Feedback()
        var rotation = 0
    }

    @Published private var saved: Saved
    @Published private(set) var inferred: [DiscoverInterest] = []
    @Published private(set) var isLoading = false
    @Published private(set) var failed = false
    /// How many stories are on screen; grows while scrolling.
    @Published private(set) var visibleCount = DiscoverStore.pageSize

    private var lastAttempt = Date.distantPast
    private var countedViews = Set<String>()
    private var generation = 0
    private var saveWork: DispatchWorkItem?

    private init() { saved = JSONStore.load(Saved.self, from: Self.file) ?? Saved() }

    var followed: [DiscoverInterest] { saved.followed }
    var feedback: DiscoverEngine.Feedback { saved.feedback }
    var lastRefresh: Date? { saved.refreshed }

    private var articles: [DiscoverArticle] {
        guard let r = saved.refreshed, Date().timeIntervalSince(r) < Self.expiresAfter else { return [] }
        return saved.articles
    }
    var visible: [DiscoverArticle] { Array(articles.prefix(visibleCount)) }
    var hasMore: Bool { articles.count > visibleCount }

    var interests: [DiscoverInterest] {
        DiscoverEngine.merge(followed: saved.followed, inferred: inferred, feedback: saved.feedback)
    }

    /// Why a story is in the feed: the topic, or nil for sites and general news.
    func reason(for a: DiscoverArticle) -> DiscoverInterest? {
        guard let id = a.interestID, let i = interests.first(where: { $0.id == id }), i.kind == .topic else { return nil }
        return i
    }

    // MARK: loading

    func refreshIfNeeded() async {
        guard AppSettings.shared.discoverEnabled else { return }
        if let r = saved.refreshed, Date().timeIntervalSince(r) < Self.staleAfter, !saved.articles.isEmpty { return }
        guard Date().timeIntervalSince(lastAttempt) > 60 else { return }
        await refresh()
    }

    func refresh() async {
        guard AppSettings.shared.discoverEnabled, !isLoading else { return }
        isLoading = true
        lastAttempt = Date()
        let run = generation
        // Not tied to the view: closing the tab mustn't cancel a refresh halfway.
        await Task { await self.load(run) }.value
        isLoading = false
        // Interests or history changed meanwhile: what was fetched no longer applies.
        if run != generation, AppSettings.shared.discoverEnabled { await refresh() }
    }

    private func load(_ run: Int) async {
        await updateInterests()
        guard run == generation else { return }
        let interests = self.interests
        let requests = DiscoverEngine.requests(for: interests, languages: AppSettings.shared.discoverLanguages, rotation: saved.rotation)
        let found = await Self.fetch(requests)
        guard run == generation else { return }
        guard !found.isEmpty else { failed = true; return }
        let feedback = saved.feedback
        let read = Set(HistoryStore.shared.entries.prefix(2000).map { ReadingListStore.key($0.url) })
        let ranked = await Task.detached(priority: .userInitiated) {
            DiscoverEngine.rank(found, interests: interests, feedback: feedback, read: read)
        }.value
        guard run == generation else { return }
        failed = false
        saved.articles = ranked.filter { !isGone($0) }   // hidden while this was loading
        saved.refreshed = Date()
        saved.rotation += 1
        trimFeedback()
        visibleCount = Self.pageSize
        countedViews = []
        save()
    }

    func updateInterests() async {
        let visits = HistoryStore.shared.entries.map { DiscoverEngine.Visit(url: $0.url, title: $0.title, date: $0.date) }
        let run = generation
        let found = await Task.detached(priority: .userInitiated) { DiscoverEngine.interests(from: visits) }.value
        if run == generation { inferred = found }
    }

    /// No cookies, no cache, no identifiers: each search stands on its own.
    private nonisolated static func fetch(_ requests: [DiscoverEngine.Request]) async -> [DiscoverArticle] {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 12
        c.httpMaximumConnectionsPerHost = 4
        let session = URLSession(configuration: c)
        defer { session.finishTasksAndInvalidate() }
        return await withTaskGroup(of: [DiscoverArticle].self) { group in
            for r in requests {
                group.addTask {
                    guard let (data, response) = try? await session.data(from: r.url),
                          (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
                    return DiscoverEngine.parse(data, interestID: r.interestID)
                }
            }
            var all: [DiscoverArticle] = []
            for await part in group { all += part }
            return all
        }
    }

    // MARK: what the user does with a story

    func appeared(_ a: DiscoverArticle) {
        if countedViews.insert(a.id).inserted {
            saved.feedback.views[a.id, default: 0] += 1
            save()
        }
        // Chrome loads more when five stories are left; so does this.
        if let i = visible.firstIndex(where: { $0.id == a.id }), i >= visibleCount - 5, hasMore { visibleCount += Self.pageSize }
    }

    func opened(_ a: DiscoverArticle) {
        saved.feedback.opened.insert(a.id)
        adjust(a.interestID, by: 1.1)
        save()
    }

    func moreLikeThis(_ a: DiscoverArticle) { adjust(a.interestID, by: 1.3); save() }

    func dismiss(_ a: DiscoverArticle) {
        saved.feedback.dismissed.insert(a.id)
        adjust(a.interestID, by: 0.8)
        removeHidden()
    }

    func hideSite(_ host: String) {
        guard !host.isEmpty, !saved.feedback.hiddenSites.contains(host) else { return }
        saved.feedback.hiddenSites.append(host)
        saved.followed.removeAll { $0.kind == .site && DiscoverEngine.isHidden($0.value, [host]) }
        removeHidden()
    }

    func hideInterest(_ i: DiscoverInterest) {
        saved.followed.removeAll { $0.id == i.id }
        if !saved.feedback.hiddenInterests.contains(i.id) { saved.feedback.hiddenInterests.append(i.id) }
        removeHidden()
    }

    func unhideSite(_ host: String) { saved.feedback.hiddenSites.removeAll { $0 == host }; markStale() }
    func unhideInterest(_ id: String) { saved.feedback.hiddenInterests.removeAll { $0 == id }; markStale() }

    // MARK: following

    /// "ara.cat" follows the site, anything else a topic.
    func follow(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        let url = URL(string: t.contains("://") ? t : "https://\(t)")
        if !t.contains(" "), let host = URLInput.bareHost(url), URLInput.looksLikeHost(host), host.contains(".") {
            follow(DiscoverInterest(kind: .site, value: host))
        } else {
            follow(DiscoverInterest(kind: .topic, value: t))
        }
    }

    func follow(_ interest: DiscoverInterest) {
        var i = interest
        i.isFollowed = true
        i.weight = 1
        saved.feedback.hiddenInterests.removeAll { $0 == i.id }
        if i.kind == .site { saved.feedback.hiddenSites.removeAll { $0 == i.value } }
        if !saved.followed.contains(where: { $0.id == i.id }) { saved.followed.insert(i, at: 0) }
        markStale()
    }

    func unfollow(_ i: DiscoverInterest) { saved.followed.removeAll { $0.id == i.id }; markStale() }
    func isFollowed(_ i: DiscoverInterest) -> Bool { saved.followed.contains { $0.id == i.id } }

    /// The next new tab fetches a new feed; the current one stays meanwhile.
    func markStale() {
        generation += 1
        if let r = saved.refreshed { saved.refreshed = min(r, Date().addingTimeInterval(-Self.staleAfter - 1)) }
        lastAttempt = .distantPast
        save()
    }

    /// History was cleared: forget everything worked out from it. What the user set by hand stays.
    func historyCleared() {
        generation += 1
        inferred = []
        saved.articles = []
        saved.refreshed = nil
        saved.feedback.opened = []
        saved.feedback.views = [:]
        saved.feedback.affinity = [:]
        lastAttempt = .distantPast
        save()
    }

    // MARK: private

    private func adjust(_ id: String?, by factor: Double) {
        guard let id else { return }
        saved.feedback.affinity[id] = min(2.5, max(0.3, (saved.feedback.affinity[id] ?? 1) * factor))
    }

    private func isGone(_ a: DiscoverArticle) -> Bool {
        let f = saved.feedback
        return f.dismissed.contains(a.id) || DiscoverEngine.isHidden(a.host, f.hiddenSites) || a.interestID.map(f.hiddenInterests.contains) == true
    }

    private func removeHidden() {
        saved.articles.removeAll(where: isGone)
        save()
    }

    /// Stories older than the feed's window can't come back, so their marks aren't needed. Without a date
    /// for each mark, keep those of stories still around plus a bounded number of others.
    private func trimFeedback() {
        let current = Set(saved.articles.map(\.id))
        saved.feedback.views = saved.feedback.views.count > 1000 ? saved.feedback.views.filter { current.contains($0.key) } : saved.feedback.views
        if saved.feedback.opened.count > 1000 { saved.feedback.opened.formIntersection(current) }
        if saved.feedback.dismissed.count > 2000 { saved.feedback.dismissed.formIntersection(current) }
    }

    private func save() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            JSONStore.save(self.saved, to: Self.file)
        }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: w)
    }
}
