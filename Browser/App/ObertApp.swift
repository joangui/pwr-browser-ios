import SwiftUI

@main
struct ObertApp: App {
    @StateObject private var tabs = TabManager.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var bookmarks = BookmarkStore.shared
    @StateObject private var history = HistoryStore.shared
    @StateObject private var downloads = DownloadManager.shared
    @StateObject private var readingList = ReadingListStore.shared
    @StateObject private var speech = SpeechPlayer.shared
    @StateObject private var updates = UpdateChecker.shared
    @StateObject private var clipboard = ClipboardWatcher.shared
    @StateObject private var discover = DiscoverStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            BrowserView()
                .environmentObject(tabs)
                .environmentObject(settings)
                .environmentObject(bookmarks)
                .environmentObject(history)
                .environmentObject(downloads)
                .environmentObject(readingList)
                .environmentObject(speech)
                .environmentObject(updates)
                .environmentObject(clipboard)
                .environmentObject(discover)
                .onOpenURL { url in tabs.handleIncoming(url) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active { updates.checkIfNeeded(); clipboard.check() }
                }
                .task { updates.checkIfNeeded(); clipboard.check() }
        }
    }
}
