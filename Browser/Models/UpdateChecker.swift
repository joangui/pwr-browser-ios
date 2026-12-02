import Foundation
import UIKit

/// Checks the SideStore source published with every GitHub build and offers the update.
@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()
    static let sourceURL = URL(string: "https://github.com/joangui/pwr-browser-ios/releases/download/latest/source.json")!
    static let releasePage = URL(string: "https://github.com/joangui/pwr-browser-ios/releases/tag/latest")!

    struct Available: Equatable {
        let version: String
        let build: Int
        let notes: String
        let downloadURL: URL
    }

    @Published private(set) var available: Available?
    @Published var dismissedBuild: Int = UserDefaults.standard.integer(forKey: "dismissedUpdateBuild") {
        didSet { UserDefaults.standard.set(dismissedBuild, forKey: "dismissedUpdateBuild") }
    }
    private var lastCheck: Date?

    var installedBuild: Int { Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0 }
    var installedVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }

    /// Show the banner only for an update the user hasn't dismissed.
    var banner: Available? {
        guard let available, available.build > dismissedBuild else { return nil }
        return available
    }

    func checkIfNeeded() {
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 3 * 3600 { return }
        Task { await check() }
    }

    func check() async {
        lastCheck = Date()
        var request = URLRequest(url: Self.sourceURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Obert/\(installedVersion)", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let found = Self.parse(data) else { return }
        available = found.build > installedBuild ? found : nil
    }

    nonisolated static func parse(_ data: Data) -> Available? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let app = (root["apps"] as? [[String: Any]])?.first(where: { ($0["bundleIdentifier"] as? String) == "com.joanguisado.obert" }),
              let v = (app["versions"] as? [[String: Any]])?.first,
              let version = v["version"] as? String,
              let buildText = v["buildVersion"] as? String, let build = Int(buildText),
              let url = (v["downloadURL"] as? String).flatMap(URL.init(string:)) else { return nil }
        return Available(version: version, build: build, notes: v["localizedDescription"] as? String ?? "", downloadURL: url)
    }

    /// Hands the new IPA to SideStore (or AltStore); if neither is installed, opens the release page.
    func install(_ update: Available, fallback: @escaping (URL) -> Void) {
        let encoded = update.downloadURL.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        let candidates = ["sidestore://install?url=\(encoded)", "altstore://install?url=\(encoded)"].compactMap(URL.init(string:))
        Task {
            for url in candidates {
                if await UIApplication.shared.open(url) { return }
            }
            fallback(Self.releasePage)
        }
    }
}
