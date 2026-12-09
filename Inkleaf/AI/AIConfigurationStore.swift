import Foundation

struct AIConfigurationStore {
    private static let storageKey = "settings.aiConfiguration"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static let retiredDefaultModels: [AIProviderPreset: [String: String]] = [
        .gemini: [
            "gemini-2.5-flash": "gemini-4-hydrogen",
            "gemini-2.5-pro": "gemini-4-neon",
            "gemini-2.5-flash-lite": "gemini-3.8-flash",
            "gemini-2.0-flash": "gemini-4-hydrogen"
        ],
        .openRouter: [
            "google/gemini-2.5-flash": "google/gemini-4-neon",
            "openai/gpt-4o-mini": "openai/gpt-6.2-astra",
            "deepseek/deepseek-chat-v3-0324": "deepseek/deepseek-v4-flash",
            "anthropic/claude-3.5-haiku": "anthropic/claude-opus-5.5"
        ],
        .openAI: [
            "gpt-4o-mini": "gpt-6.2-sol",
            "gpt-4.1-mini": "gpt-6.2-sol",
            "gpt-4o": "gpt-6.2-astra"
        ],
        .anthropic: [
            "claude-3-5-haiku-latest": "claude-haiku-5-5",
            "claude-sonnet-4-20250514": "claude-sonnet-5-5",
            "claude-3-7-sonnet-latest": "claude-sonnet-5-5"
        ]
    ]

    func load() -> AIConfiguration {
        guard let data = defaults.data(forKey: Self.storageKey),
              var configuration = try? JSONDecoder().decode(AIConfiguration.self, from: data) else {
            return .default
        }
        if !configuration.customModels.contains(configuration.model),
           let replacement = Self.retiredDefaultModels[configuration.provider]?[configuration.model] {
            configuration.model = replacement
        }
        return Self.normalized(configuration)
    }

    func save(_ configuration: AIConfiguration) {
        guard let data = try? JSONEncoder().encode(Self.normalized(configuration)) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    static func normalized(_ configuration: AIConfiguration) -> AIConfiguration {
        var configuration = configuration
        let defaults = AIConfiguration.default
        let baseURL = configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = baseURL.isEmpty ? configuration.provider.defaultBaseURL : baseURL
        // 不把非空但无效的地址悄悄替换为另一个主机，连接测试会给出地址错误。
        configuration.baseURL = normalizedBaseURL(candidate)?.absoluteString ?? candidate
        configuration.model = nonEmpty(configuration.model, or: configuration.provider.defaultModel)
        configuration.targetLanguage = nonEmpty(configuration.targetLanguage, or: defaults.targetLanguage)
        configuration.translationPrompt = nonEmpty(configuration.translationPrompt, or: defaults.translationPrompt)
        configuration.explainPrompt = nonEmpty(configuration.explainPrompt, or: defaults.explainPrompt)
        configuration.systemPrompt = nonEmpty(configuration.systemPrompt, or: defaults.systemPrompt)
        if !configuration.temperature.isFinite {
            configuration.temperature = defaults.temperature
        }
        if configuration.maxHistoryMessages <= 0 {
            configuration.maxHistoryMessages = defaults.maxHistoryMessages
        }
        return configuration
    }

    static func normalizedBaseURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              !trimmed.hasPrefix("/") else { return nil }
        let address = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        let authority = address.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false).dropFirst(2).first
        guard var components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty,
              host.rangeOfCharacter(from: CharacterSet(charactersIn: "%/\\?#@ ").union(.whitespacesAndNewlines)) == nil,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              authority?.hasSuffix(":") == false,
              components.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        components.scheme = scheme
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path
        return components.url
    }

    private static func nonEmpty(_ value: String, or fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
