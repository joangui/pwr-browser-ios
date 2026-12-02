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
                .onOpenURL { url in tabs.handleIncoming(url) }
        }
    }
}
