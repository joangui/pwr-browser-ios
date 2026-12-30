import SwiftUI
import WebKit
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var updates: UpdateChecker
    @EnvironmentObject var bookmarks: BookmarkStore
    @EnvironmentObject var history: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var message: String?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { AISettingsView() } label: { Label("AI Assistant", systemImage: "sparkles") }
                    NavigationLink { DiscoverSettingsView() } label: { Label("Discover", systemImage: "sparkles.rectangle.stack") }
                    NavigationLink { OpenLinksHelpView() } label: { Label("Open Links from Other Apps", systemImage: "link") }
                }

                Section {
                    LabeledContent("Homepage") {
                        TextField("Start Page", text: $settings.homepage)
                            .multilineTextAlignment(.trailing)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    Toggle("Open New Tabs With Homepage", isOn: $settings.newTabsOpenHomepage)
                        .disabled(settings.homepage.trimmingCharacters(in: .whitespaces).isEmpty)
                    Picker("Page Zoom", selection: $settings.defaultZoom) {
                        ForEach([0.75, 0.85, 1.0, 1.15, 1.25, 1.5, 1.75, 2.0], id: \.self) { z in
                            Text("\(Int((z * 100).rounded()))%").tag(z)
                        }
                    }
                    Toggle("Request Desktop Websites", isOn: $settings.desktopByDefault)
                    Toggle("Open Links in Background", isOn: $settings.openLinksInBackground)
                    Picker("Close Tabs", selection: $settings.autoCloseTabs) {
                        ForEach(AutoCloseTabs.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Reopen Tabs at Launch", isOn: $settings.restoreTabs)
                    Picker("Address Bar", selection: $settings.addressBar) {
                        ForEach(AddressBarPosition.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Show Full Website Address", isOn: $settings.showFullAddress)
                } header: {
                    Text("General")
                } footer: {
                    Text("Page zoom applies to every website; change one page from Aa › Smaller / Larger. Closed tabs stay in Recently Closed.")
                }

                Section {
                    Toggle("Block Pop-up Windows", isOn: $settings.blockPopups)
                    Toggle("JavaScript", isOn: $settings.javaScriptEnabled)
                    Toggle("Fraudulent Website Warning", isOn: $settings.fraudWarning)
                    Picker("Camera & Microphone", selection: $settings.mediaAccess) {
                        ForEach(MediaAccess.allCases) { Text($0.label).tag($0) }
                    }
                } header: {
                    Text("Websites")
                } footer: {
                    Text("Turning JavaScript off breaks many sites but doesn’t stop Obert’s paywall reader, ad blocking or reader view. Pop-up and warning changes apply to new tabs.")
                }

                Section {
                    NavigationLink { PasswordsSettingsView() } label: { Label("Bitwarden and AutoFill", systemImage: "key.fill") }
                    NavigationLink { ChromePasswordsHelp() } label: { Label("Use Chrome Passwords", systemImage: "key") }
                } header: {
                    Text("Passwords")
                }

                Section("Search") {
                    Picker("Search Engine", selection: $settings.searchEngine) {
                        ForEach(SearchEngine.allCases) { Text($0.name).tag($0) }
                    }
                    Toggle("Search Suggestions", isOn: $settings.searchSuggestions)
                }

                Section {
                    Picker("When a Paywall Is Found", selection: $settings.paywallMode) {
                        ForEach(PaywallMode.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("Fresh Copy Without Cookies", isOn: $settings.cleanFetch)
                    Toggle("Reload With Paywall Scripts Blocked", isOn: $settings.cleanReload)
                    NavigationLink("Never Unlock On (\(settings.excludedSites.count))") { ExcludedSitesView() }
                } header: {
                    Text("Paywall Reader")
                } footer: {
                    Text("Works on your iPhone only, with no outside service. It removes overlays, reads the full text the site already sends, fetches a fresh copy without cookies, and as a last resort reloads with paywall scripts blocked. Hard paywalls that never send the text can’t be unlocked.")
                }

                Section {
                    Picker("Theme", selection: $settings.readerTheme) {
                        ForEach(ReaderTheme.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Font", selection: $settings.readerFont) {
                        ForEach(ReaderFont.allCases) { Text($0.label).tag($0) }
                    }
                    Stepper("Text Size: \(settings.readerSize)", value: $settings.readerSize, in: 13...32)
                    Picker("Line Width", selection: $settings.readerWidth) {
                        ForEach(ReaderWidth.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Listening Speed", selection: Binding(get: { settings.speechRate },
                                                                 set: { SpeechPlayer.shared.setRate($0) })) {
                        ForEach(SpeechPlayer.rates, id: \.self) { Text(SpeechPlayer.label(for: $0)).tag($0) }
                    }
                } header: {
                    Text("Reader")
                } footer: {
                    Text("Also adjustable from the Aa button inside the reader. Saved Reading List articles use the same look.")
                }

                Section {
                    Toggle("Block Ads", isOn: $settings.blockAds)
                    Toggle("Block Trackers", isOn: $settings.blockTrackers)
                    Toggle("Hide Pop-ups and Social Widgets", isOn: $settings.hideAnnoyances)
                    Toggle("Dismiss Cookie Banners", isOn: $settings.dismissCookieBanners)
                    NavigationLink("Blocking Off On (\(settings.blockingDisabledSites.count))") { BlockingOffSitesView() }
                    NavigationLink("Hidden Elements (\(settings.hiddenElements.values.reduce(0) { $0 + $1.count }))") { HiddenElementsView() }
                } header: {
                    Text("Ads and Banners")
                } footer: {
                    Text("Uses EasyList, EasyList Spanish, EasyPrivacy and Fanboy’s pop-up lists (\(ContentBlocker.shared.totalRules.formatted()) rules, updated \(ContentBlocker.shared.listsDate)). “Hide Pop-ups” also answers subscription and newsletter offers with their own “Not now”. Anything still in the way: Aa › Hide an Element…. If a site doesn’t work, turn blocking off for it from the Aa menu.")
                }

                Section {
                    Button("Clear History and Website Data…", role: .destructive) { confirmClear = true }
                } header: {
                    Text("Privacy")
                } footer: {
                    Text("Cookie banners are answered with “reject” / “only necessary” where the site offers it; otherwise the banner is hidden.")
                }

                Section {
                    Button { importing = true } label: { Label("Import Bookmarks from Chrome", systemImage: "square.and.arrow.down") }
                    Button { exportBookmarks() } label: { Label("Export Bookmarks for Chrome", systemImage: "square.and.arrow.up") }
                } header: {
                    Text("Chrome")
                } footer: {
                    Text("On your computer, open Chrome › Bookmarks › Bookmark manager › ⋮ › Export bookmarks, then send the .html file to your iPhone (AirDrop, Drive, Files…) and import it here. Exporting creates a file that Chrome can import the same way.")
                }

                Section("About") {
                    LabeledContent("Version", value: "\(updates.installedVersion) (\(updates.installedBuild))")
                    if let update = updates.available {
                        Button {
                            updates.install(update) { url in TabManager.shared.selected?.load(url); dismiss() }
                        } label: {
                            Label("Install Obert \(update.version) with SideStore", systemImage: "arrow.down.app")
                        }
                    } else {
                        Button { Task { await updates.check() } } label: { Label("Check for Updates", systemImage: "arrow.clockwise") }
                    }
                    LabeledContent("Engine", value: "WebKit")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.html, .plainText, .data]) { result in
                importChrome(result)
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .confirmationDialog("Clear history, cookies and cached data? You’ll be signed out of websites.",
                                isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear History and Data", role: .destructive) { clearData() }
            }
        }
    }

    private func importChrome(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            message = "Couldn’t read that file."; return
        }
        let df = DateFormatter(); df.dateStyle = .medium
        let folder = NetscapeBookmarks.parse(html, folderTitle: "Imported from Chrome (\(df.string(from: Date())))")
        let count = folder.allLinks.count
        guard count > 0 else { message = "No bookmarks found. Make sure it’s the .html file from Chrome’s “Export bookmarks”."; return }
        bookmarks.importFolder(folder)
        Haptics.success()
        message = "Imported \(count) bookmarks."
    }

    private func exportBookmarks() {
        let html = NetscapeBookmarks.export(bookmarks.root)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Obert bookmarks.html")
        do {
            try html.write(to: url, atomically: true, encoding: .utf8)
            ShareSheet.present([url])
        } catch {
            message = "Export failed: \(error.localizedDescription)"
        }
    }

    private func clearData() {
        history.clear()
        WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        URLCache.shared.removeAllCachedResponses()
        Haptics.success()
        message = "History and website data cleared."
    }
}

struct ExcludedSitesView: View {
    @EnvironmentObject var settings: AppSettings
    @State private var newSite = ""

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("example.com", text: $newSite)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(newSite.isEmpty)
                }
            } footer: {
                Text("Sites you subscribe to. The paywall reader never acts on them.")
            }
            Section {
                ForEach(settings.excludedSites, id: \.self) { Text($0) }
                    .onDelete { settings.excludedSites.remove(atOffsets: $0) }
            }
        }
        .navigationTitle("Never Unlock On")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func add() {
        var s = newSite.lowercased().trimmingCharacters(in: .whitespaces)
        s = s.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "")
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        if !s.isEmpty && !settings.excludedSites.contains(s) { settings.excludedSites.append(s) }
        newSite = ""
    }
}

struct PasswordsSettingsView: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                Text("1. Tap **Turn On AutoFill** below › **AutoFill & Passwords**.")
                Text("2. Turn on **Bitwarden** (and keep **AutoFill Passwords and Passkeys** on).")
                Text("3. On a sign-in page in Obert, tap the field: Bitwarden’s logins appear above the keyboard.")
                Button { PasswordManager.openAutoFillSettings() } label: { Label("Turn On AutoFill", systemImage: "gearshape") }
            } header: {
                Text("Fill from the keyboard (iOS AutoFill)")
            }
            Section {
                Toggle("Show Key Button on Sign-in Pages", isOn: $settings.showPasswordButton)
                Text("Tap 🔑 in the address bar (or Aa › Fill Password): Bitwarden opens, unlocks with Face ID and Obert fills the username and password. Long-press 🔑 › **Save Login…** to store a new one.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { PasswordManager.openBitwarden() } label: { Label("Open Bitwarden", systemImage: "arrow.up.forward.app") }
            } header: {
                Text("Fill with one tap")
            } footer: {
                Text("The first time, Bitwarden may be hidden in the share sheet: scroll the bottom row › Edit Actions… › add Bitwarden. Obert never stores your passwords; they go from Bitwarden straight into the page.")
            }
        }
        .navigationTitle("Bitwarden and AutoFill")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct HiddenElementsView: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        List {
            ForEach(settings.hiddenElements.keys.sorted(), id: \.self) { site in
                Section(site) {
                    ForEach(settings.hiddenElements[site] ?? [], id: \.self) { sel in
                        Text(sel).font(.caption.monospaced()).lineLimit(2)
                    }
                    .onDelete { offsets in
                        var list = settings.hiddenElements[site] ?? []
                        list.remove(atOffsets: offsets)
                        settings.hiddenElements[site] = list.isEmpty ? nil : list
                    }
                }
            }
        }
        .overlay {
            if settings.hiddenElements.isEmpty {
                ContentUnavailableView("Nothing Hidden", systemImage: "eye.slash",
                                       description: Text("On any page, use Aa › Hide an Element… and tap what you want gone. It stays hidden on that site."))
            }
        }
        .navigationTitle("Hidden Elements")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BlockingOffSitesView: View {
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        List {
            Section {
                ForEach(settings.blockingDisabledSites, id: \.self) { Text($0) }
                    .onDelete { settings.blockingDisabledSites.remove(atOffsets: $0) }
            } footer: {
                Text("Ads, trackers and pop-ups aren’t blocked on these sites. Add a site from the Aa menu while you’re on it.")
            }
        }
        .overlay {
            if settings.blockingDisabledSites.isEmpty {
                ContentUnavailableView("No Exceptions", systemImage: "checkmark.shield", description: Text("Blocking is on everywhere."))
            }
        }
        .navigationTitle("Blocking Off On")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ChromePasswordsHelp: View {
    var body: some View {
        List {
            Section {
                Text("Obert fills in passwords saved in your Google account through iOS AutoFill, the same way Safari does.")
            }
            Section("Set it up once") {
                Label("Install Google Chrome from the App Store and sign in with your Google account.", systemImage: "1.circle")
                Label("Open the iPhone Settings app › General › AutoFill & Passwords.", systemImage: "2.circle")
                Label("Under “AutoFill From”, turn on Chrome.", systemImage: "3.circle")
                Label("In Obert, tap a username or password field and choose “Passwords” or the key icon above the keyboard.", systemImage: "4.circle")
            }
            Section {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            } footer: {
                Text("Sign in to Google sites (Gmail, Drive…) normally inside Obert. Chrome’s bookmarks and history sync service is reserved for Google’s own apps, so use Import/Export for bookmarks.")
            }
        }
        .navigationTitle("Chrome Passwords")
        .navigationBarTitleDisplayMode(.inline)
    }
}
