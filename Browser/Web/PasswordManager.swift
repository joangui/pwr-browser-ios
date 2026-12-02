import UIKit
import AuthenticationServices
import UniformTypeIdentifiers

/// Native password-manager hand-off. Bitwarden (and 1Password) answer the standard
/// "find login" / "save login" requests: Obert asks for this site's login through the share sheet,
/// the password manager unlocks with Face ID and hands the username and password back, and Obert
/// fills them into the page. Nothing is stored by Obert.
@MainActor
enum PasswordManager {
    static let findLoginType = "org.appextension.find-login-action"
    static let saveLoginType = "org.appextension.save-login-action"

    /// "Fill Password": asks the password manager for this site's login and fills the form.
    static func fill(_ tab: BrowserTab) {
        guard let url = tab.url, !tab.showsStartPage else { return }
        let item: NSDictionary = ["version_number": 184, "url_string": url.absoluteString]
        present(type: findLoginType, item: item) { result in
            let username = result["username"] as? String ?? ""
            let password = result["password"] as? String ?? ""
            guard !username.isEmpty || !password.isEmpty else { return }
            Task { @MainActor in
                let n = await tab.evaluate("return globalThis.ObertLogins ? ObertLogins.fill(u, p) : 0",
                                           ["u": username, "p": password]) as? NSNumber
                if (n?.intValue ?? 0) > 0 {
                    tab.manager?.flash("Signed-in details filled", systemImage: "key.fill")
                } else {
                    UIPasteboard.general.setItems([[UTType.plainText.identifier: password]],
                                                  options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(90)])
                    ClipboardWatcher.shared.markHandled()
                    tab.manager?.flash("No sign-in box found · password copied for 90 s", systemImage: "key")
                }
            }
        }
    }

    /// "Save Login": hands what's typed in the form to the password manager (it can also generate a password).
    static func save(_ tab: BrowserTab) {
        guard let url = tab.url, !tab.showsStartPage else { return }
        Task { @MainActor in
            let cur = await tab.evaluate("return globalThis.ObertLogins ? ObertLogins.current() : null") as? [String: Any] ?? [:]
            let item: NSDictionary = ["version_number": 184,
                                      "url_string": url.absoluteString,
                                      "login_title": (cur["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? tab.displayTitle,
                                      "username": cur["username"] as? String ?? "",
                                      "password": cur["password"] as? String ?? ""]
            present(type: saveLoginType, item: item) { result in
                let username = result["username"] as? String ?? ""
                let password = result["password"] as? String ?? ""
                guard !password.isEmpty else { return }
                Task { @MainActor in
                    _ = await tab.evaluate("return globalThis.ObertLogins ? ObertLogins.fill(u, p) : 0", ["u": username, "p": password])
                    tab.manager?.flash("Saved to your password manager", systemImage: "checkmark.circle.fill")
                }
            }
        }
    }

    private static func present(type: String, item: NSDictionary, completion: @escaping ([String: Any]) -> Void) {
        let provider = NSItemProvider(item: item, typeIdentifier: type)
        let request = NSExtensionItem()
        request.attachments = [provider]
        let sheet = UIActivityViewController(activityItems: [request], applicationActivities: nil)
        sheet.completionWithItemsHandler = { _, completed, items, _ in
            guard completed, let answer = (items?.first as? NSExtensionItem)?.attachments?.first else { return }
            let plist = UTType.propertyList.identifier
            guard answer.hasItemConformingToTypeIdentifier(plist) else { return }
            answer.loadItem(forTypeIdentifier: plist, options: nil) { data, _ in
                var dict: [String: Any] = [:]
                if let d = data as? NSDictionary {
                    for (k, v) in d { if let k = k as? String { dict[k] = v } }
                }
                DispatchQueue.main.async { completion(dict) }
            }
        }
        if let pop = sheet.popoverPresentationController,
           let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first {
            pop.sourceView = window
            pop.sourceRect = CGRect(x: window.bounds.midX, y: window.bounds.maxY - 120, width: 1, height: 1)
        }
        _ = UIApplication.present(sheet)
    }

    /// iOS Settings › AutoFill & Passwords, where Bitwarden is switched on as an AutoFill provider.
    static func openAutoFillSettings() {
        Task {
            do {
                try await ASSettingsHelper.openCredentialProviderAppSettings()
            } catch {
                if let url = URL(string: UIApplication.openSettingsURLString) { _ = await UIApplication.shared.open(url) }
            }
        }
    }

    static func openBitwarden() {
        guard let app = URL(string: "bitwarden://") else { return }
        UIApplication.shared.open(app) { ok in
            if !ok, let store = URL(string: "https://apps.apple.com/app/bitwarden-password-manager/id1137397744") {
                UIApplication.shared.open(store)
            }
        }
    }
}
