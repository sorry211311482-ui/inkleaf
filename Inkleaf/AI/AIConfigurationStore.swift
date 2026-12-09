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
        // 内置服务商下若残留其他服务商的专属裸模型（且不在推荐/自定义白名单中），
        // 安全回退到该服务商默认模型，杜绝跨服务商污染。
        if configuration.provider != .custom,
           !configuration.provider.recommendedModels.contains(configuration.model),
           !configuration.customModels.contains(configuration.model),
           !modelBelongsToProvider(configuration.model, provider: configuration.provider) {
            configuration.model = configuration.provider.defaultModel
        }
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

    /// 判断一个模型名是否可归属于指定服务商（用于剔除跨服务商残留的裸模型）。
    ///
    /// 带 `/` 前缀的聚合型模型 ID（如 `google/gemini-4-neon`）视为合法；
    /// 裸模型仅当没有其他内置服务商专属前缀，或前缀恰好属于当前服务商时合法。
    static func modelBelongsToProvider(_ model: String, provider: AIProviderPreset) -> Bool {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if provider == .custom { return true }
        if provider.recommendedModels.contains(trimmed) { return true }
        if trimmed.contains("/") { return true }
        guard let owner = builtInFamilyOwner(of: trimmed) else { return true }
        return owner == provider
    }

    private static func builtInFamilyOwner(of model: String) -> AIProviderPreset? {
        let lowered = model.lowercased()
        if lowered.hasPrefix("gemini-") { return .gemini }
        if lowered.hasPrefix("gpt-") || lowered.hasPrefix("o1-") || lowered.hasPrefix("o3-") { return .openAI }
        if lowered.hasPrefix("claude-") { return .anthropic }
        if lowered.hasPrefix("deepseek-") { return .deepSeek }
        return nil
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
