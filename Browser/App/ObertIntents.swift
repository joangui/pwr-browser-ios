import AppIntents
import Foundation

/// "Open in Obert" for Shortcuts and Siri. Put it in a shortcut that shows in the Share Sheet and
/// any app's Share button can send its link to Obert (Obert can't be the default browser on a free
/// Apple ID, so this is the fast way in).
struct OpenInObertIntent: AppIntent {
    static var title: LocalizedStringResource = "Open in Obert"
    static var description = IntentDescription("Opens a web page in Obert, which reads past paywalls and blocks ads.",
                                               categoryName: "Browsing")
    static var openAppWhenRun: Bool = true

    @Parameter(title: "Link", description: "A web address, or text that contains one.")
    var link: String

    @Parameter(title: "Open in Reader", default: false)
    var reader: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$link) in Obert") { \.$reader }
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let url = ClipboardWatcher.firstURL(in: link) else {
            throw $link.needsValueError("Which web page should Obert open?")
        }
        TabManager.shared.handleIncoming(url)
        if reader, let tab = TabManager.shared.selected {
            // give the page a moment to load, then show it in the reader
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            tab.readerView()
        }
        return .result()
    }
}

struct ObertShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenInObertIntent(),
                    phrases: ["Open a link in \(.applicationName)", "Open in \(.applicationName)"],
                    shortTitle: "Open in Obert",
                    systemImageName: "lock.open")
    }
}
