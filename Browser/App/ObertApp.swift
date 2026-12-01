import SwiftUI

@main
struct ObertApp: App {
    @StateObject private var tabs = TabManager.shared
    @StateObject private var settings = AppSettings.shared
    @StateObject private var bookmarks = BookmarkStore.shared
    @StateObject private var history = HistoryStore.shared
    @StateObject private var downloads = DownloadManager.shared

    var body: some Scene {
        WindowGroup {
            BrowserView()
                .environmentObject(tabs)
                .environmentObject(settings)
                .environmentObject(bookmarks)
                .environmentObject(history)
                .environmentObject(downloads)
                .onOpenURL { url in tabs.handleIncoming(url) }
        }
    }
}
