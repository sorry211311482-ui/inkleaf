import Foundation
import XCTest
@testable import Inkleaf

final class AICoreEngineTests: XCTestCase {
    func testDefaultConfigurationUsesGeminiAndGoogleAIStudio() throws {
        let configuration = AIConfiguration.default
        XCTAssertEqual(configuration.provider, .gemini)
        XCTAssertEqual(configuration.model, "gemini-4-hydrogen")
        XCTAssertEqual(configuration.baseURL, AIProviderPreset.gemini.defaultBaseURL)
        XCTAssertEqual(configuration.apiFormat, .openAICompatible)
        XCTAssertEqual(try XCTUnwrap(configuration.provider.apiKeyURL).absoluteString, "https://aistudio.google.com/apikey")
        XCTAssertEqual(configuration.provider.apiKeyPortalTitle, "Google AI Studio")
        XCTAssertEqual(AIProviderPreset.gemini.recommendedModels, [
            "gemini-4-hydrogen", "gemini-4-neon", "gemini-4-carbon", "gemini-3.8-flash"
        ])
        XCTAssertEqual(AIProviderPreset.openAI.defaultModel, "gpt-6.2-sol")
        XCTAssertEqual(AIProviderPreset.anthropic.defaultModel, "claude-sonnet-5-5")
        XCTAssertEqual(AIProviderPreset.deepSeek.defaultModel, "deepseek-flash")
    }

    func testRetiredBuiltInDefaultModelMigratesUnlessExplicitlyCustom() throws {
        let suite = try DefaultsFixture()
        let store = AIConfigurationStore(defaults: suite.defaults)

        var legacy = AIConfiguration.default
        legacy.model = "gemini-2.5-flash"
        store.save(legacy)
        XCTAssertEqual(store.load().model, "gemini-4-hydrogen")

        var custom = AIConfiguration.default
        custom.model = "gemini-2.5-flash"
        custom.customModels = ["gemini-2.5-flash"]
        store.save(custom)
        XCTAssertEqual(store.load().model, "gemini-2.5-flash")
    }

    @MainActor
    func testCustomModelsDoNotLeakAcrossBuiltInProviders() throws {
        let suite = try DefaultsFixture()
        let controller = AIChatController(
            keychain: InMemoryAIKeychainStore(),
            configurationStore: AIConfigurationStore(defaults: suite.defaults),
            usageStore: AIUsageStore(defaults: suite.defaults),
            localGeminiAPIKeyProvider: { nil }
        )

        var gemini = controller.configuration
        gemini.model = "gemini-4-neon"
        gemini.customModels = ["gemini-4-neon", "gemini-experimental-1"]
        controller.saveSettings(configuration: gemini, apiKey: nil)
        XCTAssertEqual(controller.configuration.customModels, ["gemini-4-neon", "gemini-experimental-1"])
        XCTAssertTrue(controller.configuration.availableModels(including: []).contains("gemini-4-neon"))

        controller.switchProvider(.openRouter)
        XCTAssertEqual(controller.configuration.provider, .openRouter)
        XCTAssertEqual(controller.configuration.model, AIProviderPreset.openRouter.defaultModel)
        XCTAssertTrue(controller.configuration.customModels.isEmpty)
        let routerModels = controller.configuration.availableModels(including: ["google/gemini-4-neon"])
        XCTAssertFalse(routerModels.contains("gemini-4-neon"))
        XCTAssertFalse(routerModels.contains("gemini-experimental-1"))

        controller.switchProvider(.openAI)
        XCTAssertEqual(controller.configuration.provider, .openAI)
        XCTAssertEqual(controller.configuration.model, AIProviderPreset.openAI.defaultModel)
        let openAIModels = controller.configuration.availableModels(including: [])
        XCTAssertFalse(openAIModels.contains("gemini-4-neon"))
        XCTAssertFalse(openAIModels.contains("claude-sonnet-5-5"))
        XCTAssertFalse(openAIModels.contains("deepseek-flash"))
    }

    func testNormalizationRejectsForeignBareModel() throws {
        var pollutedOpenAI = AIConfiguration.default
        pollutedOpenAI.provider = .openAI
        pollutedOpenAI.model = "claude-sonnet-5-5"
        pollutedOpenAI.customModels = []
        XCTAssertEqual(AIConfigurationStore.normalized(pollutedOpenAI).model, AIProviderPreset.openAI.defaultModel)

        var pollutedRouter = AIConfiguration.default
        pollutedRouter.provider = .openRouter
        pollutedRouter.model = "gemini-4-neon"
        pollutedRouter.customModels = []
        XCTAssertEqual(AIConfigurationStore.normalized(pollutedRouter).model,
                       AIProviderPreset.openRouter.defaultModel)
        let routerModels = AIConfigurationStore.normalized(pollutedRouter).availableModels(including: [])
        XCTAssertFalse(routerModels.contains("gemini-4-neon"))

        var whitelisted = pollutedRouter
        whitelisted.customModels = ["gemini-4-neon"]
        XCTAssertEqual(AIConfigurationStore.normalized(whitelisted).model, "gemini-4-neon")
    }

    @MainActor
    func testSwitchModelIgnoresBlankInput() throws {
        let suite = try DefaultsFixture()
        let controller = AIChatController(
            keychain: InMemoryAIKeychainStore(),
            configurationStore: AIConfigurationStore(defaults: suite.defaults),
            usageStore: AIUsageStore(defaults: suite.defaults),
            localGeminiAPIKeyProvider: { nil }
        )
        let original = controller.configuration.model
        controller.switchModel("   \n\t ")
        XCTAssertEqual(controller.configuration.model, original)
        controller.switchModel("  gemini-4-carbon  ")
        XCTAssertEqual(controller.configuration.model, "gemini-4-carbon")
    }

    func testLegacyConfigurationWithCustomModelsDecodesLosslessly() throws {
        let json = """
        {
          "provider": "gemini",
          "baseURL": "https://generativelanguage.googleapis.com/v1beta/openai",
          "model": "gemini-4-neon",
          "apiFormat": "openAICompatible",
          "targetLanguage": "简体中文",
          "translationPrompt": "翻译",
          "explainPrompt": "解释",
          "systemPrompt": "系统",
          "temperature": 0.3,
          "maxHistoryMessages": 16,
          "customModels": ["gemini-4-neon", "my-private-model"]
        }
        """
        let decoded = try JSONDecoder().decode(AIConfiguration.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.provider, .gemini)
        XCTAssertEqual(decoded.model, "gemini-4-neon")
        XCTAssertEqual(decoded.customModels, ["gemini-4-neon", "my-private-model"])
    }

    @MainActor
    func testRefreshAvailableModelsFetchesStripsPrefixFiltersNonChatAndSorts() async throws {
        let fixture = try ChatFixture(provider: .gemini, localGeminiAPIKeyProvider: { "test-gemini-key" }) { _, _ in
            .init(
                contentType: "application/json",
                chunks: [
                    Data(#"{"data":[{"id":"models/text-embedding-004"},{"id":"models/gemini-3.8-flash"},{"id":"models/imagen-4"},{"id":"models/gemini-4-neon"},{"id":"models/gemini-4-hydrogen"}]}"#.utf8)
                ]
            )
        }
        let controller = fixture.controller
        let result = await controller.refreshAvailableModels()
        guard case .success(let models) = result else {
            return XCTFail("应成功拉取并清洗模型列表：\(result)")
        }
        XCTAssertEqual(models, ["gemini-4-hydrogen", "gemini-4-neon", "gemini-3.8-flash"])
        XCTAssertEqual(controller.fetchedModels(for: .gemini), models)
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertEqual(fixture.http.requests[0].method, "GET")
        XCTAssertTrue(fixture.http.requests[0].path.hasSuffix("/models"))
        XCTAssertEqual(fixture.http.requests[0].headers["authorization"], "Bearer test-gemini-key")
    }

    func testLocalSecretsSanitizeIgnoresEmptyPlaceholderAndUnexpandedValues() {
        XCTAssertNil(AILocalSecrets.sanitize(nil))
        for value in ["", " \t\n", "$(INKLEAF_GEMINI_API_KEY)", "prefix$(UNEXPANDED)", " YOUR_GEMINI_API_KEY ", "AIza...", "AIza…"] {
            XCTAssertNil(AILocalSecrets.sanitize(value), value)
        }
        XCTAssertEqual(AILocalSecrets.sanitize("\n gemini-local-key-fixture \t"), "gemini-local-key-fixture")
    }

    @MainActor
    func testGeminiKeychainOverridesLocalBuildAndClearRestoresFallback() throws {
        let suite = try DefaultsFixture()
        let keys = InMemoryAIKeychainStore()
        let controller = AIChatController(
            keychain: keys,
            configurationStore: AIConfigurationStore(defaults: suite.defaults),
            usageStore: AIUsageStore(defaults: suite.defaults),
            localGeminiAPIKeyProvider: { " \n local-gemini-key-fixture " }
        )
        keys.saveAPIKey(" \n ", for: .gemini)
        XCTAssertEqual(controller.apiKeySource(for: .gemini), .localBuildConfig)
        XCTAssertEqual(controller.apiKey(for: .gemini), "local-gemini-key-fixture")
        XCTAssertTrue(controller.hasActiveAPIKey)

        controller.saveSettings(configuration: controller.configuration, apiKey: "  keychain-gemini-key-fixture  ")
        XCTAssertEqual(controller.apiKeySource(for: .gemini), .keychain)
        XCTAssertEqual(controller.apiKey(for: .gemini), "keychain-gemini-key-fixture")
        XCTAssertTrue(controller.hasActiveAPIKey)

        controller.clearAPIKey(for: .gemini)
        XCTAssertNil(keys.loadAPIKey(for: .gemini))
        XCTAssertEqual(controller.apiKeySource(for: .gemini), .localBuildConfig)
        XCTAssertEqual(controller.apiKey(for: .gemini), "local-gemini-key-fixture")
        XCTAssertTrue(controller.hasActiveAPIKey)

        for provider in AIProviderPreset.allCases where provider != .gemini {
            controller.switchProvider(provider)
            XCTAssertEqual(controller.apiKeySource(for: provider), .none)
            XCTAssertEqual(controller.apiKey(for: provider), "")
            XCTAssertFalse(controller.hasActiveAPIKey)
        }
        controller.switchProvider(.gemini)
        XCTAssertTrue(controller.hasActiveAPIKey)
    }

    @MainActor
    func testSettingsNormalizeAndStoreKeysSeparatelyPerProvider() throws {
        let suite = try DefaultsFixture()
        let store = AIConfigurationStore(defaults: suite.defaults)
        let keys = InMemoryAIKeychainStore()
        let usageStore = AIUsageStore(defaults: suite.defaults)
        let controller = AIChatController(keychain: keys, configurationStore: store, usageStore: usageStore,
                                          localGeminiAPIKeyProvider: { nil })
        XCTAssertEqual(controller.configuration, .default)
        XCTAssertFalse(controller.hasActiveAPIKey)
        XCTAssertEqual(controller.apiKeySource(for: .gemini), .none)
        controller.saveSettings(configuration: controller.configuration, apiKey: "distinct-test-gemini-key")
        XCTAssertEqual(controller.apiKey(for: .gemini), "distinct-test-gemini-key")

        controller.switchProvider(.openRouter)
        XCTAssertFalse(controller.hasActiveAPIKey)
        var configuration = controller.configuration
        configuration.baseURL = "  router.example/api/v1/// \n"
        configuration.model = "  "
        configuration.targetLanguage = " 日本語 "
        configuration.temperature = .nan
        configuration.maxHistoryMessages = 0
        controller.saveSettings(configuration: configuration, apiKey: "  distinct-test-router-key  ")
        XCTAssertTrue(controller.hasActiveAPIKey)
        XCTAssertEqual(controller.apiKey(for: .openRouter), "distinct-test-router-key")
        XCTAssertEqual(controller.configuration.baseURL, "https://router.example/api/v1")
        XCTAssertEqual(controller.configuration.model, AIProviderPreset.openRouter.defaultModel)
        XCTAssertEqual(controller.configuration.targetLanguage, "日本語")
        XCTAssertEqual(controller.configuration.temperature, AIConfiguration.default.temperature)
        XCTAssertEqual(controller.configuration.maxHistoryMessages, AIConfiguration.default.maxHistoryMessages)
        let reloaded = AIChatController(keychain: keys, configurationStore: store, usageStore: usageStore,
                                        localGeminiAPIKeyProvider: { nil })
        XCTAssertEqual(reloaded.configuration, controller.configuration)

        controller.switchProvider(.anthropic)
        XCTAssertFalse(controller.hasActiveAPIKey)
        XCTAssertEqual(controller.configuration.apiFormat, .anthropic)
        XCTAssertEqual(controller.configuration.baseURL, AIProviderPreset.anthropic.defaultBaseURL)
        controller.saveSettings(configuration: controller.configuration, apiKey: "distinct-test-claude-key")
        controller.switchModel("  claude-test ")
        XCTAssertEqual(store.load().model, "claude-test")
        controller.switchProvider(.openRouter)
        XCTAssertEqual(controller.apiKey(for: .anthropic), "distinct-test-claude-key")
        XCTAssertEqual(controller.apiKey(for: .openRouter), "distinct-test-router-key")
        XCTAssertEqual(controller.apiKey(for: .gemini), "distinct-test-gemini-key")
        let defaults = try XCTUnwrap(suite.defaults.persistentDomain(forName: suite.name))
        XCTAssertEqual(defaults.count, 1)
        let encoded = try XCTUnwrap(defaults.values.first as? Data)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("distinct-test-"))

        controller.saveSettings(configuration: controller.configuration, apiKey: " ")
        XCTAssertNil(keys.loadAPIKey(for: .openRouter))
        controller.clearAPIKey(for: .anthropic)
        XCTAssertNil(keys.loadAPIKey(for: .anthropic))
        XCTAssertEqual(keys.loadAPIKey(for: .gemini), "distinct-test-gemini-key")

        let settingsKey = try XCTUnwrap(defaults.keys.first)
        suite.defaults.set(Data("corrupt".utf8), forKey: settingsKey)
        XCTAssertEqual(store.load(), .default)
    }

    func testUsageEstimatesMixedTextQuotesAndImages() {
        XCTAssertEqual(AIUsageStore.estimateTokens(for: ""), 0)
        XCTAssertEqual(AIUsageStore.estimateTokens(for: "a"), 1)
        XCTAssertEqual(AIUsageStore.estimateTokens(for: "aaaaa中文🚀"), 5)
        let messages = [
            AIMessage(role: .user, content: "text中文", quote: sampleQuote),
            AIMessage(role: .assistant, content: "答案")
        ]
        XCTAssertEqual(AIUsageStore.estimateInputTokens(messages: messages, hasImage: false), 7)
        XCTAssertEqual(AIUsageStore.estimateInputTokens(messages: messages, hasImage: true), 265)
    }

    func testUsageStoreAggregatesLocalCalendarDaysAndPrunesOnReadAndWrite() throws {
        let suite = try DefaultsFixture()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: 23, minute: 55)))
        let second = try XCTUnwrap(calendar.date(byAdding: .minute, value: 10, to: first))
        let clock = LockedValues<Date>()
        clock.append(first)
        let store = AIUsageStore(defaults: suite.defaults, calendar: calendar, now: { clock.values.last ?? first })
        let reloaded = AIUsageStore(defaults: suite.defaults, calendar: calendar, now: { clock.values.last ?? first })
        XCTAssertEqual(store.summary(), .empty)

        _ = store.record(inputTokens: 12, outputTokens: 3)
        XCTAssertEqual(store.record(inputTokens: 5, outputTokens: 7), AIUsageSummary(
            requestsToday: 2, requestsThisWeek: 2, estimatedInputTokensWeek: 17,
            estimatedOutputTokensWeek: 10, lastUpdatedAt: first
        ))
        clock.append(second)
        XCTAssertEqual(reloaded.summary().requestsToday, 0)
        XCTAssertEqual(reloaded.record(inputTokens: 6, outputTokens: 4), AIUsageSummary(
            requestsToday: 1, requestsThisWeek: 3, estimatedInputTokensWeek: 23,
            estimatedOutputTokensWeek: 14, lastUpdatedAt: second
        ))
        XCTAssertEqual(store.summary(), reloaded.summary())

        clock.append(try XCTUnwrap(calendar.date(byAdding: .day, value: 5, to: second)))
        XCTAssertEqual(store.summary().requestsThisWeek, 3) // Includes March 7, the seventh day.
        let seventhDay = try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: second))
        clock.append(seventhDay)
        XCTAssertEqual(store.record(inputTokens: 7, outputTokens: 1), AIUsageSummary(
            requestsToday: 1, requestsThisWeek: 2, estimatedInputTokensWeek: 13,
            estimatedOutputTokensWeek: 5, lastUpdatedAt: seventhDay
        ))
        clock.append(try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: second)))
        XCTAssertEqual(reloaded.summary(), AIUsageSummary(
            requestsToday: 0, requestsThisWeek: 1, estimatedInputTokensWeek: 7,
            estimatedOutputTokensWeek: 1, lastUpdatedAt: seventhDay
        ))
        clock.append(try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: seventhDay)))
        XCTAssertEqual(reloaded.summary(), .empty)
        XCTAssertTrue(suite.defaults.persistentDomain(forName: suite.name)?.isEmpty ?? true)
    }

    @MainActor
    func testControllerCountsActualChatHistoryAndRestoresAndResetsUsageWithoutStoringKeysOrText() async throws {
        let localKey = "gemini-local-auth-fixture"
        let savedKey = "gemini-keychain-auth-fixture"
        let fixture = try ChatFixture(provider: .gemini, localGeminiAPIKeyProvider: { localKey }) { _, _ in
            .stream("答案abcd")
        }
        let controller = fixture.controller
        XCTAssertEqual(controller.usageSummary, .empty)
        controller.loadNotebook(id: UUID(), name: "课堂笔记", isReadOnlyDocument: false)
        controller.draftInput = "abcd中文"
        controller.pendingQuote = sampleQuote
        controller.pendingImage = AIImageAttachment(jpegData: Data([0xff, 0xd8, 0xff, 0xd9]), label: "Mock page")
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(fixture.http.requests.first?.headers["authorization"], "Bearer \(localKey)")
        XCTAssertEqual(controller.usageSummary.requestsToday, 1)
        XCTAssertEqual(controller.usageSummary.requestsThisWeek, 1)
        XCTAssertEqual(controller.usageSummary.estimatedInputTokensWeek, 263)
        XCTAssertEqual(controller.usageSummary.estimatedOutputTokensWeek, 3)
        XCTAssertNotNil(controller.usageSummary.lastUpdatedAt)

        controller.saveSettings(configuration: controller.configuration, apiKey: savedKey)
        controller.draftInput = "more"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(fixture.http.requests.last?.headers["authorization"], "Bearer \(savedKey)")
        XCTAssertEqual(controller.usageSummary.requestsToday, 2)
        XCTAssertEqual(controller.usageSummary.requestsThisWeek, 2)
        XCTAssertEqual(controller.usageSummary.estimatedInputTokensWeek, 272) // Adds the first quoted turn, reply and follow-up.
        XCTAssertEqual(controller.usageSummary.estimatedOutputTokensWeek, 6)

        let suite = fixture.defaults
        let snapshot = try XCTUnwrap(suite.defaults.persistentDomain(forName: suite.name))
        XCTAssertEqual(snapshot.count, 2) // AI configuration and daily usage.
        for value in snapshot.values {
            let json = String(decoding: try XCTUnwrap(value as? Data), as: UTF8.self)
            for excluded in [localKey, savedKey, sampleQuote.text, "abcd中文", "答案abcd"] {
                XCTAssertFalse(json.contains(excluded))
            }
        }

        let configurationStore = AIConfigurationStore(defaults: suite.defaults)
        let reloadedStore = AIUsageStore(defaults: suite.defaults)
        let reloaded = AIChatController(keychain: InMemoryAIKeychainStore(), configurationStore: configurationStore,
                                        usageStore: reloadedStore, localGeminiAPIKeyProvider: { nil })
        XCTAssertEqual(reloaded.usageSummary, controller.usageSummary)
        reloaded.resetUsageStats()
        XCTAssertEqual(reloaded.usageSummary, .empty)
        XCTAssertEqual(reloadedStore.summary(), .empty)
        XCTAssertEqual(suite.defaults.persistentDomain(forName: suite.name)?.count, 1)
        XCTAssertEqual(configurationStore.load(), controller.configuration)
    }

    func testBaseURLValidationAndDefaultFallback() {
        XCTAssertEqual(AIConfigurationStore.normalizedBaseURL("https://api.example/v1/")?.absoluteString,
                       "https://api.example/v1")
        XCTAssertEqual(AIConfigurationStore.normalizedBaseURL("http://localhost:11434/v1//")?.absoluteString,
                       "http://localhost:11434/v1")
        XCTAssertEqual(AIConfigurationStore.normalizedBaseURL("http://[::1]:11434/v1")?.absoluteString,
                       "http://[::1]:11434/v1")
        for invalid in ["", "https://", "ftp://api.example", "http://api .example",
                        "https://user:secret@api.example/v1", "https://api.example/v1?q=key",
                        "https://api.example/v1#fragment", "http://api.example:99999",
                        "https:/api.example/v1", "https://api.example:/v1"] {
            XCTAssertNil(AIConfigurationStore.normalizedBaseURL(invalid), invalid)
        }
        var custom = AIConfiguration.default
        custom.applyPreset(.custom)
        custom.baseURL = "  "
        XCTAssertEqual(AIConfigurationStore.normalized(custom).baseURL, AIProviderPreset.custom.defaultBaseURL)
        custom.baseURL = "bad url"
        XCTAssertEqual(AIConfigurationStore.normalized(custom).baseURL, "bad url")
    }

    func testOpenAISSEHandlesFragmentedUTF8CRLFCommentsAndDone() throws {
        var parser = AISSEParser(format: .openAICompatible, model: "mock")
        let response = "\u{FEFF}: keepalive\r\n\r\n"
            + "data: {\"choices\":[\r\n"
            + "data: {\"delta\":{\"content\":\"中🚀 文\"}}]}\r\n\r\n"
            + "data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}\n\n"
            + "data: [DONE]\r\r"
        // Each byte is a separate chunk, including each byte of multibyte characters and of CRLF.
        let events = try response.utf8.compactMap { try parser.consume($0) }
        XCTAssertEqual(events, [.text("中🚀 文"), .done])
        XCTAssertNil(try parser.finish())

        var atEOF = AISSEParser(format: .openAICompatible, model: "mock")
        for byte in #"data: {"choices":[{"delta":{"content":"末尾"}}]}"#.utf8 {
            XCTAssertNil(try atEOF.consume(byte))
        }
        XCTAssertEqual(try atEOF.finish(), .text("末尾"))
    }

    func testAnthropicSSEIgnoresNonTextAndMapsInStreamErrors() throws {
        var parser = AISSEParser(format: .anthropic, model: "mock")
        let response = "event: ping\ndata: {\"type\":\"ping\"}\n\n"
            + "event: content_block_delta\ndata: {\"delta\":{\"type\":\"text_delta\",\"text\":\"你好🌱\"}}\n\n"
            + "data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"input_json_delta\"}}\n\n"
            + "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n"
        XCTAssertEqual(try response.utf8.compactMap { try parser.consume($0) }, [.text("你好🌱"), .done])
        let anthropicError = "event: error\ndata: {\"type\":\"error\",\"error\":{\"type\":\"overloaded_error\"}}\n\n"
        XCTAssertThrowsError(try anthropicError.utf8.compactMap { try parser.consume($0) }) {
            XCTAssertEqual($0 as? AIError, .httpError(statusCode: 529, message: ""))
        }
        var openAI = AISSEParser(format: .openAICompatible, model: "mock")
        let openAIError = "data: {\"error\":{\"code\":429,\"message\":\"quota\"}}\n\n"
        XCTAssertThrowsError(try openAIError.utf8.compactMap { try openAI.consume($0) }) {
            XCTAssertEqual($0 as? AIError, .rateLimited(""))
        }
    }

    func testOpenRouterMultimodalRequestAndStream() async throws {
        let jpeg = Data([0xff, 0xd8, 0x88, 0xff, 0xd9])
        let fixture = HTTPFixture { _, _ in
            let event = Self.openAIEvent("你好🚀")
            let split = event.utf8.firstIndex { $0 >= 0xf0 }!
            let cut = event.utf8.index(after: split)
            return .init(chunks: [
                Data(event.utf8[..<cut]), Data(event.utf8[cut...]),
                Data("data: [DONE]\n\ndata: invalid after terminal event\n\n".utf8)
            ])
        }
        let deltas = LockedValues<String>()
        try await AIStreamingClient(session: fixture.session).streamChat(
            configuration: fixture.configuration(.openRouter), apiKey: "router-test",
            messages: [AIMessage(role: .user, content: "图片写了什么？", quote: sampleQuote)],
            image: AIImageAttachment(jpegData: jpeg, label: "Page")
        ) { deltas.append($0) }
        XCTAssertEqual(deltas.values, ["你好🚀"])
        let request = try XCTUnwrap(fixture.requests.first)
        XCTAssertEqual(request.path, "/v1/chat/completions")
        XCTAssertEqual(request.method, "POST")
        XCTAssertEqual(request.headers["authorization"], "Bearer router-test")
        XCTAssertEqual(request.headers["http-referer"], "https://inkleaf.local")
        XCTAssertEqual(request.headers["x-title"], "Inkleaf")
        let body = try request.json()
        XCTAssertEqual(body["stream"] as? Bool, true)
        let turns = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(turns.map { $0["role"] as? String }, ["system", "user"])
        let parts = try XCTUnwrap(turns.last?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.map { $0["type"] as? String }, ["text", "image_url"])
        XCTAssertTrue((parts.first?["text"] as? String)?.contains(sampleQuote.text) == true)
        let image = parts.last?["image_url"] as? [String: String]
        XCTAssertEqual(image?["url"], "data:image/jpeg;base64,\(jpeg.base64EncodedString())")
    }

    func testAnthropicMultimodalRequestAndStream() async throws {
        let fixture = HTTPFixture { _, _ in
            .init(chunks: [
                Data("event: content_block_delta\r\n".utf8),
                Data("data: {\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"答\"}}\r\n\r\n".utf8),
                Data("data: {\"type\":\"message_stop\"}\n\n".utf8)
            ])
        }
        let deltas = LockedValues<String>()
        let jpeg = Data([0xff, 0xd8, 0xff, 0xd9])
        let configuration = fixture.configuration(.anthropic)
        try await AIStreamingClient(session: fixture.session).streamChat(
            configuration: configuration, apiKey: "claude-test",
            messages: [AIMessage(role: .user, content: "看图")],
            image: AIImageAttachment(jpegData: jpeg, label: "Page")
        ) { deltas.append($0) }
        XCTAssertEqual(deltas.values, ["答"])
        let request = try XCTUnwrap(fixture.requests.first)
        XCTAssertEqual(request.path, "/v1/messages")
        XCTAssertEqual(request.headers["x-api-key"], "claude-test")
        XCTAssertEqual(request.headers["anthropic-version"], "2023-06-01")
        XCTAssertNil(request.headers["authorization"])
        let body = try request.json()
        XCTAssertEqual(body["stream"] as? Bool, true)
        XCTAssertEqual(body["system"] as? String, configuration.systemPrompt)
        XCTAssertEqual(body["max_tokens"] as? Int, 4096)
        let turns = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(turns.map { $0["role"] as? String }, ["user"])
        let parts = try XCTUnwrap(turns.first?["content"] as? [[String: Any]])
        XCTAssertEqual(parts.map { $0["type"] as? String }, ["text", "image"])
        XCTAssertEqual(parts.last?["source"] as? [String: String],
                       ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()])
    }

    func testProbeSuccessIsLightweightForBothFormatsAndAllowsKeylessCustom() async throws {
        let fixture = HTTPFixture { request, _ in
            let body = request.path.hasSuffix("/messages")
                ? #"{"content":[{"type":"text","text":"OK"}]}"#
                : #"{"choices":[{"message":{"content":"OK"}}]}"#
            return .init(contentType: "application/json", chunks: [Data(body.utf8)])
        }
        let client = AIStreamingClient(session: fixture.session)
        let probes: [(AIProviderPreset, String)] = [(.custom, ""), (.anthropic, "claude-test")]
        for (provider, key) in probes {
            let result = await client.testConnection(configuration: fixture.configuration(provider), apiKey: key)
            guard case .success(let latency, let preview) = result else {
                return XCTFail("Probe failed: \(result)")
            }
            XCTAssertGreaterThanOrEqual(latency, 0)
            XCTAssertEqual(preview, "OK")
        }
        XCTAssertEqual(fixture.requests.count, 2)
        for request in fixture.requests {
            let body = try request.json()
            XCTAssertEqual(body["max_tokens"] as? Int, 16)
            XCTAssertEqual(body["stream"] as? Bool, false)
            XCTAssertNil(body["system"])
            let turns = try XCTUnwrap(body["messages"] as? [[String: String]])
            XCTAssertEqual(turns, [["role": "user", "content": "Reply with OK"]])
        }
        XCTAssertNil(fixture.requests.first?.headers["authorization"])
        XCTAssertNil(fixture.requests.first?.headers["x-api-key"])
    }

    func testProbeAndStreamClassifyHTTPAndTransportFailures() async throws {
        let statuses: [(Int, AIError)] = [
            (401, .unauthorized("")),
            (403, .unauthorized("权限不足（403），请检查 API Key 或模型权限。")),
            (404, .modelNotFound("mock-model")),
            (429, .rateLimited("")),
            (500, .httpError(statusCode: 500, message: ""))
        ]
        let cases = statuses.map { (HTTPResponse(status: $0.0), $0.1) } + [
            (HTTPResponse(error: URLError(.timedOut)), .timedOut),
            (HTTPResponse(error: URLError(.notConnectedToInternet)), .networkUnavailable("")),
            (HTTPResponse(error: URLError(.cancelled)), .cancelled)
        ]
        for (response, expected) in cases {
            let fixture = HTTPFixture { _, _ in response }
            let client = AIStreamingClient(session: fixture.session)
            let configuration = fixture.configuration(.openAI)
            let result = await client.testConnection(configuration: configuration, apiKey: "mock-key")
            XCTAssertEqual(result, .failure(expected.localizedDescription))
            do {
                try await client.streamChat(configuration: configuration, apiKey: "mock-key",
                                            messages: [AIMessage(role: .user, content: "Hi")]) { _ in
                    XCTFail("Unexpected text for \(expected)")
                }
                XCTFail("Unexpected success for \(expected)")
            } catch {
                XCTAssertEqual(error as? AIError, expected)
            }
        }
        let noRequest = HTTPFixture { _, _ in .init(status: 500) }
        let client = AIStreamingClient(session: noRequest.session)
        var configuration = noRequest.configuration(.openAI)
        let missing = await client.testConnection(configuration: configuration, apiKey: "")
        XCTAssertEqual(missing, .failure(AIError.missingAPIKey(provider: .openAI).localizedDescription))
        configuration.baseURL = "not a url"
        let invalid = await client.testConnection(configuration: configuration, apiKey: "mock-key")
        XCTAssertEqual(invalid, .failure(AIError.invalidBaseURL("not a url").localizedDescription))
        XCTAssertTrue(noRequest.requests.isEmpty)
    }

    @MainActor
    func testConversationStoreAndControllerNeverWriteReadOnlyNotebook() async throws {
        let fixture = try ChatFixture()
        let existing = UUID()
        let missing = UUID()
        let healthy = UUID()
        let original = AIConversation(title: "已有会话", messages: [AIMessage(role: .user, content: "原始内容")])
        XCTAssertTrue(fixture.store.load(notebookID: missing).isEmpty)
        try fixture.store.save([original], notebookID: existing, isReadOnlyDocument: false)
        let url = fixture.store.fileURL(for: existing)
        let before = try Data(contentsOf: url)
        XCTAssertEqual(fixture.store.load(notebookID: existing), [original])
        XCTAssertEqual(AIConversationStore().fileURL(for: existing),
                       NotebookStore.directory(for: existing).appendingPathComponent("ai_sessions.json"))

        let controller = fixture.controller
        controller.loadNotebook(id: existing, name: "损坏笔记", isReadOnlyDocument: true)
        XCTAssertEqual(controller.conversations, [original])
        controller.deleteConversation(original.id)
        controller.createNewConversation()
        controller.draftInput = "仅临时保留"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        controller.loadNotebook(id: missing, name: "缺失笔记", isReadOnlyDocument: true)
        controller.createNewConversation()
        try fixture.store.save([original], notebookID: missing, isReadOnlyDocument: true)
        controller.loadNotebook(id: healthy, name: "正常笔记", isReadOnlyDocument: false)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.store.fileURL(for: missing).deletingLastPathComponent().path))
        XCTAssertTrue(controller.conversations.isEmpty)

        controller.draftInput = "第一条消息 \(String(repeating: "长", count: 45))"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        let saved = try XCTUnwrap(controller.activeConversation)
        XCTAssertEqual(saved.title.count, 24)
        XCTAssertEqual(saved.messages.map(\.role), [.user, .assistant])
        controller.loadNotebook(id: existing, name: "损坏笔记", isReadOnlyDocument: true)
        XCTAssertEqual(controller.conversations, [original])
        controller.loadNotebook(id: healthy, name: "正常笔记", isReadOnlyDocument: false)
        XCTAssertEqual(controller.activeConversation, saved)

        let corrupt = Data("not valid JSON".utf8)
        try corrupt.write(to: url, options: .atomic)
        XCTAssertTrue(fixture.store.load(notebookID: existing).isEmpty)
        controller.loadNotebook(id: existing, name: "损坏会话", isReadOnlyDocument: true)
        controller.createNewConversation()
        controller.loadNotebook(id: healthy, name: "正常笔记", isReadOnlyDocument: false)
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    @MainActor
    func testControllerStopsAndPersistsPartialThenRetriesAndRegeneratesInPlace() async throws {
        let cancelled = expectation(description: "URLSession cancelled the unfinished stream")
        let fixture = try ChatFixture { _, index in
            switch index {
            case 0:
                return .init(chunks: [Data(Self.openAIEvent("收到部分🚀").utf8)], finish: false) { cancelled.fulfill() }
            case 1: return .stream("重试完成")
            case 2: return .stream("第二个回答")
            default: return .stream("重生成第一个回答")
            }
        }
        let controller = fixture.controller
        let notebook = UUID()
        controller.loadNotebook(id: notebook, name: "课堂笔记", isReadOnlyDocument: false)
        let jpeg = Data([0xff, 0xd8, 0x01, 0x02, 0xff, 0xd9])
        controller.pendingImage = AIImageAttachment(jpegData: jpeg, label: "截图")
        controller.draftInput = "第一题"
        controller.sendDraft()
        try await waitUntil { controller.streamingContent == "收到部分🚀" }
        XCTAssertTrue(controller.isStreaming)
        controller.stopStreaming()
        XCTAssertFalse(controller.isStreaming)
        XCTAssertEqual(controller.streamingContent, "")
        let partial = try XCTUnwrap(controller.activeConversation?.messages.last)
        XCTAssertEqual(partial.content, "收到部分🚀")
        XCTAssertEqual(controller.usageSummary.requestsToday, 1)
        XCTAssertEqual(controller.usageSummary.estimatedInputTokensWeek, 261)
        XCTAssertEqual(controller.usageSummary.estimatedOutputTokensWeek, 5)
        XCTAssertEqual(fixture.store.load(notebookID: notebook).first?.messages.last, partial)
        let file = try String(contentsOf: fixture.store.fileURL(for: notebook), encoding: .utf8)
        XCTAssertFalse(file.replacingOccurrences(of: #"\/"#, with: "/").contains(jpeg.base64EncodedString()))
        await fulfillment(of: [cancelled], timeout: 3)

        controller.retryLastMessage()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(controller.activeConversation?.messages.map(\.content), ["第一题", "重试完成"])
        XCTAssertEqual(controller.activeConversation?.messages.last?.id, partial.id)
        let request = try XCTUnwrap(fixture.http.requests.last)
        let turns = try XCTUnwrap(try request.json()["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(turns.last?["content"] as? [[String: Any]])
        let image = parts.last?["image_url"] as? [String: String]
        XCTAssertEqual(image?["url"], "data:image/jpeg;base64,\(jpeg.base64EncodedString())")
        controller.draftInput = "第二题"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        controller.regenerateMessage(partial.id)
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(controller.activeConversation?.messages.map(\.content),
                       ["第一题", "重生成第一个回答", "第二题", "第二个回答"])
        XCTAssertEqual(controller.activeConversation?.messages[1].id, partial.id)
        let regenerated = try XCTUnwrap(fixture.http.requests.last)
        XCTAssertFalse(String(decoding: regenerated.body, as: UTF8.self).contains("第二题"))

        controller.loadNotebook(id: UUID(), name: "另一本", isReadOnlyDocument: false)
        controller.loadNotebook(id: notebook, name: "课堂笔记", isReadOnlyDocument: false)
        controller.regenerateMessage(partial.id)
        XCTAssertFalse(controller.isStreaming)
        XCTAssertTrue(controller.lastErrorMessage?.contains("重新附加图片") == true)
        XCTAssertEqual(fixture.http.requests.count, 4)
        XCTAssertEqual(controller.usageSummary.requestsToday, 4)
    }

    @MainActor
    func testControllerNetworkFailureRetriesWithoutDuplicatingUserAndSwitchStopsStream() async throws {
        let fixture = try ChatFixture { _, index in
            if index == 0 { return .init(status: 429) }
            if index == 1 { return .stream("重试成功") }
            return .init(chunks: [Data(Self.openAIEvent("切换前收到").utf8)], finish: false)
        }
        let controller = fixture.controller
        let first = UUID()
        let second = UUID()
        controller.loadNotebook(id: first, name: "A", isReadOnlyDocument: false)
        controller.draftInput = "问题"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(controller.lastErrorMessage, AIError.rateLimited("").localizedDescription)
        XCTAssertEqual(controller.activeConversation?.messages.map(\.role), [.user])
        XCTAssertEqual(controller.usageSummary, .empty)
        controller.retryLastMessage()
        try await waitUntil { !controller.isStreaming }
        XCTAssertNil(controller.lastErrorMessage)
        XCTAssertEqual(controller.activeConversation?.messages.map(\.content), ["问题", "重试成功"])

        controller.draftInput = "切换"
        controller.sendDraft()
        try await waitUntil { controller.streamingContent == "切换前收到" }
        controller.loadNotebook(id: second, name: "B", isReadOnlyDocument: false)
        XCTAssertFalse(controller.isStreaming)
        XCTAssertTrue(controller.conversations.isEmpty)
        XCTAssertEqual(fixture.store.load(notebookID: first).first?.messages.last?.content, "切换前收到")
        XCTAssertTrue(fixture.store.load(notebookID: second).isEmpty)
    }

    @MainActor
    func testMarkingActiveNotebookReadOnlyStopsStreamBeforeWritingPartial() async throws {
        let fixture = try ChatFixture { _, _ in
            .init(chunks: [Data(Self.openAIEvent("未落盘的答案").utf8)], finish: false)
        }
        let controller = fixture.controller
        let notebook = UUID()
        controller.loadNotebook(id: notebook, name: "A", isReadOnlyDocument: false)
        controller.draftInput = "正常状态下提问"
        controller.sendDraft()
        try await waitUntil { controller.streamingContent == "未落盘的答案" }
        let url = fixture.store.fileURL(for: notebook)
        let before = try Data(contentsOf: url)
        controller.loadNotebook(id: notebook, name: "A", isReadOnlyDocument: true)
        XCTAssertFalse(controller.isStreaming)
        XCTAssertEqual(try Data(contentsOf: url), before)
        XCTAssertEqual(controller.activeConversation?.messages.map(\.role), [.user])
    }

    @MainActor
    func testControllerUpdatesConnectionTestAndClearsItOnModelChange() async throws {
        let fixture = try ChatFixture { _, _ in
            .init(contentType: "application/json", chunks: [Data(#"{"choices":[{"message":{"content":"OK"}}]}"#.utf8)])
        }
        let controller = fixture.controller
        let result = await controller.testConnection()
        guard case .success(_, "OK") = result else { return XCTFail("Unexpected probe result: \(result)") }
        XCTAssertEqual(controller.lastConnectionTest, result)
        XCTAssertFalse(controller.isTestingConnection)
        XCTAssertEqual(controller.usageSummary, .empty)
        controller.switchModel("another-model")
        XCTAssertNil(controller.lastConnectionTest)
        XCTAssertEqual(fixture.http.requests.count, 1)
    }

    @MainActor
    func testQuickActionsTemplatesPageContextAndFlashcardDrafts() async throws {
        let fixture = try ChatFixture { _, index in
            index == 5 ? .stream("**Q:** 什么是惯性？\n**A:** 物体保持原运动状态的性质。") : .stream("普通回答")
        }
        let controller = fixture.controller
        let notebook = UUID()
        controller.loadNotebook(id: notebook, name: "课堂笔记", isReadOnlyDocument: false)
        controller.configuration.targetLanguage = "日本語"
        controller.configuration.translationPrompt = "译为{targetLanguage}"
        controller.configuration.explainPrompt = "用{targetLanguage}解释"
        controller.configuration.maxHistoryMessages = 1
        let quote = sampleQuote
        let page = AIPageContextSnapshot(notebookName: "课堂笔记", pageID: UUID(), pageNumber: 4,
                                         extractedText: "牛顿定律", screenshotJPEGData: Data([0xff, 0xd8, 0xff, 0xd9]))

        controller.draftInput = "惯性的含义？"
        controller.triggerQuickAction(.ask, quote: quote, pageContext: nil)
        XCTAssertEqual(controller.draftInput, "惯性的含义？")
        XCTAssertEqual(controller.pendingQuote, quote)
        XCTAssertFalse(controller.isStreaming)
        XCTAssertTrue(fixture.http.requests.isEmpty)
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        XCTAssertNil(controller.pendingQuote)
        let firstAnswer = try XCTUnwrap(controller.activeConversation?.messages.last)

        let actions: [AIQuickAction] = [.translate, .explain, .summarizePage, .translatePage, .generateFlashcard]
        for action in actions {
            controller.triggerQuickAction(action, quote: action == .generateFlashcard ? nil : quote,
                                          pageContext: page)
            try await waitUntil { !controller.isStreaming }
        }
        let users = try XCTUnwrap(controller.activeConversation?.messages.filter { $0.role == .user })
        XCTAssertEqual(users.count, 6)
        XCTAssertEqual(users[1].content, "译为日本語")
        XCTAssertEqual(users[2].content, "用日本語解释")
        XCTAssertEqual(users[1].quote, quote)
        XCTAssertEqual(users[2].quote, quote)
        XCTAssertTrue(users[3].content.contains("概括本页"))
        XCTAssertTrue(users[4].content.contains("翻译为日本語"))
        XCTAssertEqual(users[3].quote?.text, "牛顿定律")
        XCTAssertEqual(users[3].quote?.pageNumber, 4)
        XCTAssertTrue(users[3].hasImageAttachment)
        XCTAssertTrue(users[4].hasImageAttachment)
        XCTAssertTrue(users[5].content.contains("Q:"))
        XCTAssertTrue(users[5].content.contains("A:"))
        let pageRequest = try XCTUnwrap(fixture.http.requests.dropFirst(3).first)
        let messages = try XCTUnwrap(try pageRequest.json()["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 2)  // System prompt and current user only.
        let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
        XCTAssertTrue((parts.first?["text"] as? String)?.contains("牛顿定律") == true)
        XCTAssertEqual(parts.last?["type"] as? String, "image_url")

        let structured = try XCTUnwrap(controller.activeConversation?.messages.last)
        XCTAssertEqual(controller.buildFlashcardDraft(from: structured),
                       AIFlashcardDraft(question: "什么是惯性？", answer: "物体保持原运动状态的性质。"))
        XCTAssertEqual(controller.buildFlashcardDraft(from: AIMessage(role: .assistant, content: "问题：定义\n答案：第一点\n第二点")),
                       AIFlashcardDraft(question: "定义", answer: "第一点\n第二点"))
        XCTAssertEqual(controller.buildFlashcardDraft(from: firstAnswer),
                       AIFlashcardDraft(question: quote.text, answer: "普通回答"))

        let screenshotOnly = AIPageContextSnapshot(notebookName: "课堂笔记", pageID: UUID(), pageNumber: 5,
                                                   extractedText: "", screenshotJPEGData: Data([0x01]))
        controller.triggerQuickAction(.summarizePage, quote: nil, pageContext: screenshotOnly)
        try await waitUntil { !controller.isStreaming }
        let imageOnlyMessages = try XCTUnwrap(controller.activeConversation?.messages)
        XCTAssertTrue(imageOnlyMessages[imageOnlyMessages.count - 2].hasImageAttachment)
        XCTAssertNil(imageOnlyMessages[imageOnlyMessages.count - 2].quote)
    }

    private var sampleQuote: AIQuoteContext {
        AIQuoteContext(text: "Inertia", notebookName: "课堂笔记", pageNumber: 3, sourceKind: .pdfSelection)
    }

    static func openAIEvent(_ text: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["choices": [["delta": ["content": text]]]])
        return "data: \(String(decoding: data, as: UTF8.self))\n\n"
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(4)
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard condition() else {
            XCTFail("The controller did not reach the expected state", file: file, line: line)
            throw URLError(.timedOut)
        }
    }
}

private final class DefaultsFixture {
    let name = "AICoreEngineTests.\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws { defaults = try XCTUnwrap(UserDefaults(suiteName: name)) }
    deinit { defaults.removePersistentDomain(forName: name) }
}

@MainActor
private final class ChatFixture {
    let defaults: DefaultsFixture
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let http: HTTPFixture
    let store: AIConversationStore
    let controller: AIChatController

    convenience init(handler: @escaping HTTPFixture.Handler = { _, _ in .stream("普通回答") }) throws {
        try self.init(provider: .custom, localGeminiAPIKeyProvider: { nil }, handler: handler)
    }

    init(
        provider: AIProviderPreset,
        localGeminiAPIKeyProvider: @escaping @Sendable () -> String?,
        handler: @escaping HTTPFixture.Handler
    ) throws {
        defaults = try DefaultsFixture()
        http = HTTPFixture(handler: handler)
        store = AIConversationStore(rootDirectory: root)
        controller = AIChatController(keychain: InMemoryAIKeychainStore(),
                                      configurationStore: AIConfigurationStore(defaults: defaults.defaults),
                                      client: AIStreamingClient(session: http.session),
                                      conversationStore: store,
                                      usageStore: AIUsageStore(defaults: defaults.defaults),
                                      localGeminiAPIKeyProvider: localGeminiAPIKeyProvider)
        controller.configuration = http.configuration(provider)
    }

    deinit { try? FileManager.default.removeItem(at: root) }
}

private struct HTTPRequest {
    let path: String
    let method: String
    let headers: [String: String]
    let body: Data

    init(_ request: URLRequest) {
        path = request.url?.path ?? ""
        method = request.httpMethod ?? ""
        headers = Dictionary(uniqueKeysWithValues: (request.allHTTPHeaderFields ?? [:]).map { ($0.key.lowercased(), $0.value) })
        if let data = request.httpBody {
            body = data
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 4096)
            var data = Data()
            while true {
                let count = stream.read(&bytes, maxLength: bytes.count)
                guard count > 0 else { break }
                data.append(contentsOf: bytes.prefix(count))
            }
            body = data
        } else {
            body = Data()
        }
    }

    func json() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }
}

private struct HTTPResponse: Sendable {
    var status = 200
    var contentType = "text/event-stream"
    var chunks: [Data] = []
    var error: URLError?
    var finish = true
    var onCancel: (@Sendable () -> Void)?

    static func stream(_ text: String) -> HTTPResponse {
        .init(chunks: [Data(AICoreEngineTests.openAIEvent(text).utf8), Data("data: [DONE]\n\n".utf8)])
    }
}

private final class HTTPFixture {
    typealias Handler = @Sendable (HTTPRequest, Int) -> HTTPResponse
    let session: URLSession
    private let host = "mock-\(UUID().uuidString.lowercased()).example"
    private let captured = LockedValues<HTTPRequest>()

    var requests: [HTTPRequest] { captured.values }

    init(handler: @escaping Handler) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AIMockURLProtocol.self]
        session = URLSession(configuration: configuration)
        AIMockURLProtocol.register(host: host) { [captured] request in
            handler(request, captured.append(request))
        }
    }

    func configuration(_ provider: AIProviderPreset) -> AIConfiguration {
        var configuration = AIConfiguration.default
        configuration.applyPreset(provider)
        configuration.baseURL = "https://\(host)/v1"
        configuration.model = "mock-model"
        return configuration
    }

    deinit {
        session.invalidateAndCancel()
        AIMockURLProtocol.unregister(host: host)
    }
}

private final class AIMockURLProtocol: URLProtocol, @unchecked Sendable {
    private typealias Handler = @Sendable (HTTPRequest) -> HTTPResponse
    private static let lock = NSLock()
    private static var handlers: [String: Handler] = [:]
    private let cancelLock = NSLock()
    private var onCancel: (@Sendable () -> Void)?

    static func register(host: String, handler: @escaping @Sendable (HTTPRequest) -> HTTPResponse) {
        lock.withLock { handlers[host] = handler }
    }

    static func unregister(host: String) {
        lock.withLock { handlers[host] = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host?.hasPrefix("mock-") == true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host,
              let handler = Self.lock.withLock({ Self.handlers[host] }) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let reply = handler(HTTPRequest(request))
        cancelLock.withLock { onCancel = reply.onCancel }
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": reply.contentType])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in reply.chunks { client?.urlProtocol(self, didLoad: chunk) }
        if reply.finish { client?.urlProtocolDidFinishLoading(self) }
    }

    override func stopLoading() {
        let action = cancelLock.withLock {
            let action = onCancel
            onCancel = nil
            return action
        }
        action?()
    }
}

private final class LockedValues<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []
    var values: [Value] { lock.withLock { storage } }

    @discardableResult
    func append(_ value: Value) -> Int {
        lock.withLock {
            let index = storage.count
            storage.append(value)
            return index
        }
    }
}
