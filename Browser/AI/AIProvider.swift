import Foundation
import Security
import WebKit

/// The assistants Obert can talk to.
enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case claude, chatgpt, gemini
    var id: String { rawValue }

    var name: String {
        switch self {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .gemini: return "Gemini"
        }
    }

    var company: String {
        switch self {
        case .claude: return "Anthropic"
        case .chatgpt: return "OpenAI"
        case .gemini: return "Google"
        }
    }

    /// The provider's own chat website (used with "My account").
    var webURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/new")!
        case .chatgpt: return URL(string: "https://chatgpt.com/")!
        case .gemini: return URL(string: "https://gemini.google.com/app")!
        }
    }

    /// Domains whose website data belongs to the account sign-in (for "Sign Out").
    var accountDomains: [String] {
        switch self {
        case .claude: return ["claude.ai", "anthropic.com"]
        case .chatgpt: return ["chatgpt.com", "openai.com"]
        case .gemini: return ["gemini.google.com"]
        }
    }

    /// Where to create an API key.
    var keyURL: URL {
        switch self {
        case .claude: return URL(string: "https://console.anthropic.com/settings/keys")!
        case .chatgpt: return URL(string: "https://platform.openai.com/api-keys")!
        case .gemini: return URL(string: "https://aistudio.google.com/app/apikey")!
        }
    }

    var keyPlaceholder: String {
        switch self {
        case .claude: return "sk-ant-…"
        case .chatgpt: return "sk-…"
        case .gemini: return "AIza…"
        }
    }

    /// Used until the provider's own model list has been fetched.
    var fallbackModel: String {
        switch self {
        case .claude: return "claude-sonnet-5-5"
        case .chatgpt: return "gpt-5.5"
        case .gemini: return "gemini-3.6-flash"
        }
    }

    /// Picks a good everyday model from the provider's list (newest balanced model, not the priciest).
    func defaultModel(from models: [String]) -> String? {
        let sorted = models.sorted { a, b in a.compare(b, options: .numeric) == .orderedDescending }
        switch self {
        case .claude:
            return sorted.first { $0.contains("sonnet") } ?? sorted.first { $0.contains("opus") } ?? sorted.first
        case .chatgpt:
            for pref in ["terra", "mini"] { if let m = sorted.first(where: { $0.contains(pref) }) { return m } }
            return sorted.first
        case .gemini:
            return sorted.first { $0.contains("flash") && !$0.contains("lite") } ?? sorted.first
        }
    }

    /// Keeps only chat models from a provider's model list.
    func isChatModel(_ id: String) -> Bool {
        let s = id.lowercased()
        switch self {
        case .claude:
            return s.hasPrefix("claude")
        case .chatgpt:
            guard s.hasPrefix("gpt-") || s.hasPrefix("o") && s.dropFirst().first?.isNumber == true else { return false }
            let excluded = ["audio", "realtime", "image", "tts", "transcribe", "search", "embedding", "moderation",
                            "instruct", "codex", "-pro", "cyber", "chat-latest", "oss", "-16k", "0301", "0613"]
            return !excluded.contains { s.contains($0) }
        case .gemini:
            let excluded = ["image", "tts", "audio", "embedding", "live", "vision", "aqa", "veo", "imagen", "omni", "robotics", "computer-use"]
            return s.hasPrefix("gemini") && !excluded.contains { s.contains($0) }
        }
    }
}

enum AIMode: String, CaseIterable, Identifiable {
    case account, apiKey
    var id: String { rawValue }
    var label: String { self == .account ? "My Account" : "API Key" }
}

/// API keys live in the Keychain, never in plain settings.
enum Keychain {
    private static let service = "com.joanguisado.obert.ai"

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(item as CFDictionary, nil)
    }

    static func get(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: account,
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// Which assistant is chosen and how it's connected.
@MainActor
final class AIConfig: ObservableObject {
    static let shared = AIConfig()
    private let d = UserDefaults.standard

    @Published var provider: AIProvider {
        didSet { d.set(provider.rawValue, forKey: "ai.provider") }
    }
    @Published private var modes: [String: String] {
        didSet { d.set(modes, forKey: "ai.modes") }
    }
    @Published private var models: [String: String] {
        didSet { d.set(models, forKey: "ai.models") }
    }
    @Published private(set) var availableModels: [AIProvider: [String]] = [:]
    @Published private(set) var keyVersion = 0      // bumps when a key changes, to refresh views
    @Published var hasChosen: Bool {
        didSet { d.set(hasChosen, forKey: "ai.chosen") }
    }

    private init() {
        provider = AIProvider(rawValue: d.string(forKey: "ai.provider") ?? "") ?? .claude
        modes = d.dictionary(forKey: "ai.modes") as? [String: String] ?? [:]
        models = d.dictionary(forKey: "ai.models") as? [String: String] ?? [:]
        hasChosen = d.bool(forKey: "ai.chosen")
    }

    func mode(for p: AIProvider) -> AIMode { AIMode(rawValue: modes[p.rawValue] ?? "") ?? .account }
    func setMode(_ m: AIMode, for p: AIProvider) { modes[p.rawValue] = m.rawValue }
    var mode: AIMode { mode(for: provider) }

    func key(for p: AIProvider) -> String? { Keychain.get("key." + p.rawValue) }
    func hasKey(for p: AIProvider) -> Bool { !(key(for: p) ?? "").isEmpty }
    func setKey(_ key: String?, for p: AIProvider) {
        Keychain.set(key?.trimmingCharacters(in: .whitespacesAndNewlines), for: "key." + p.rawValue)
        keyVersion += 1
    }

    func model(for p: AIProvider) -> String { models[p.rawValue] ?? p.fallbackModel }
    func setModel(_ m: String, for p: AIProvider) { models[p.rawValue] = m }

    /// Ready to chat with the chosen assistant?
    var isReady: Bool { mode == .account || hasKey(for: provider) }

    /// Checks the key by listing the provider's models; keeps the list for the model picker.
    func connect(_ p: AIProvider) async throws {
        guard let key = key(for: p), !key.isEmpty else { throw AIError.message("Add your API key first.") }
        let list = try await AIClient.listModels(p, key: key).filter(p.isChatModel)
        let sorted = list.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        availableModels[p] = sorted
        if models[p.rawValue] == nil || !sorted.contains(model(for: p)), let pick = p.defaultModel(from: sorted) {
            models[p.rawValue] = pick
        }
    }

    /// Signs out of the provider's website (account mode).
    func signOutOfWebsite(_ p: AIProvider) async {
        let store = WKWebsiteDataStore.default()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        let records = await store.dataRecords(ofTypes: types)
        let mine = records.filter { r in p.accountDomains.contains { r.displayName.contains($0) } }
        await store.removeData(ofTypes: types, for: mine)
        AIWebSessions.shared.reset(p)
    }
}

enum AIError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}
