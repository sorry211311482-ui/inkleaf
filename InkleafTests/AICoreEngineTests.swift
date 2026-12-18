import Combine
import Foundation
import Observation
import UIKit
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
        controller.switchModel(AIProviderPreset.gemini.defaultModel)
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
        let fixture = try ChatFixture(provider: .gemini, localGeminiAPIKeyProvider: { "test-key" }) { _, index in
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
        controller.switchModel(AIProviderPreset.gemini.defaultModel)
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
        let fixture = try ChatFixture(provider: .gemini, localGeminiAPIKeyProvider: { "test-key" }) { _, index in
            index == 5 ? .stream("**Q:** 什么是惯性？\n**A:** 物体保持原运动状态的性质。") : .stream("普通回答")
        }
        let controller = fixture.controller
        let notebook = UUID()
        controller.loadNotebook(id: notebook, name: "课堂笔记", isReadOnlyDocument: false)
        controller.switchModel(AIProviderPreset.gemini.defaultModel)
        controller.configuration.targetLanguage = "日本語"
        controller.configuration.translationPrompt = "译为{targetLanguage}"
        controller.configuration.explainPrompt = "用{targetLanguage}解释"
        controller.configuration.maxHistoryMessages = 1
        let quote = sampleQuote
        let page = AIPageContextSnapshot(notebookName: "课堂笔记", pageID: UUID(), pageNumber: 4,
                                         extractedText: "牛顿定律", screenshotJPEGData: nil)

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
        XCTAssertFalse(users[3].hasImageAttachment)
        XCTAssertFalse(users[4].hasImageAttachment)
        XCTAssertTrue(users[5].content.contains("Q:"))
        XCTAssertTrue(users[5].content.contains("A:"))
        let pageRequest = try XCTUnwrap(fixture.http.requests.dropFirst(3).first)
        let messages = try XCTUnwrap(try pageRequest.json()["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 2)  // System prompt and current user only.
        let plain = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(plain.contains("牛顿定律"))

        let structured = try XCTUnwrap(controller.activeConversation?.messages.last)
        XCTAssertEqual(controller.buildFlashcardDraft(from: structured),
                       AIFlashcardDraft(question: "什么是惯性？", answer: "物体保持原运动状态的性质。"))
        XCTAssertEqual(controller.buildFlashcardDraft(from: AIMessage(role: .assistant, content: "问题：定义\n答案：第一点\n第二点")),
                       AIFlashcardDraft(question: "定义", answer: "第一点\n第二点"))
        XCTAssertEqual(controller.buildFlashcardDraft(from: firstAnswer),
                       AIFlashcardDraft(question: quote.text, answer: "普通回答"))

        let screenshotOnly = AIPageContextSnapshot(notebookName: "课堂笔记", pageID: UUID(), pageNumber: 5,
                                                   extractedText: "", screenshotJPEGData: pageJPEG())
        controller.triggerQuickAction(.summarizePage, quote: nil, pageContext: screenshotOnly)
        XCTAssertEqual(fixture.http.requests.count, 6)
        XCTAssertFalse(try XCTUnwrap(controller.pendingPageAttachmentConfirmation).hasTextFallback)
        controller.confirmPendingPageAttachment()
        try await waitUntil { !controller.isStreaming }
        let imageOnlyMessages = try XCTUnwrap(controller.activeConversation?.messages)
        XCTAssertTrue(imageOnlyMessages[imageOnlyMessages.count - 2].hasImageAttachment)
        XCTAssertNil(imageOnlyMessages[imageOnlyMessages.count - 2].quote)
    }

    // MARK: - #180 划词就地流式问答

    private func marginQuote(pageID: UUID = UUID()) -> AIQuoteContext {
        var quote = sampleQuote
        quote.anchor = AIQuotedSelectionAnchor(
            pageID: pageID, pdfAssetID: UUID(), pdfPageIndex: 2,
            linePDFRects: [AIMarginCodableRect(CGRect(x: 22, y: 155, width: 71, height: 12))],
            textSource: .ocr
        )
        return quote
    }

    @MainActor
    func testFourSavedCardsEditingAndSixthCardNeverInterruptLiveStream() async throws {
        let fixture = try ChatFixture { _, _ in
            .init(chunks: [Data(Self.openAIEvent("第一段").utf8)], finish: false)
        }
        let store = FloatingMarginCardStore()
        let scope = store.activate(notebookID: UUID(), pageID: UUID())
        let controller = fixture.controller
        controller.loadNotebook(id: scope.notebookID, name: "并行问答", isReadOnlyDocument: false)
        let quote = marginQuote(pageID: scope.pageID)
        let live = try XCTUnwrap(store.start(.explain, quote: quote, in: scope, controller: controller))
        try await waitUntil { live.contentMarkdown == "第一段" }
        let session = try XCTUnwrap(controller.activeMarginSession)
        XCTAssertTrue(session.isStreaming)
        XCTAssertEqual(live.source, .live(sessionID: session.id))
        var other = AIMarginNote(
            id: UUID(), quotedText: "另一段", contentMarkdown: "已保存", linePDFRects: [],
            preferredSide: .trailing, tint: .rose, isCollapsed: true,
            assistantMessageID: UUID(), createdAt: Date(), modifiedAt: Date()
        )
        XCTAssertEqual(controller.savedMarginSnapshot(other, on: scope.pageID).contentMarkdown, "已保存")
        controller.openSavedMarginNote(other, on: scope.pageID)
        XCTAssertEqual(controller.activeMarginSession, session)
        let saved = try XCTUnwrap(store.openSaved(other, in: scope, controller: controller))
        store.beginEdit(saved.id, in: scope)
        other.contentMarkdown = "另卡改稿"
        store.setSaved(other, for: saved.id, in: scope)
        for _ in 0..<3 {
            other.id = UUID()
            other.assistantMessageID = UUID()
            store.openSaved(other, in: scope, controller: controller)
        }
        let original = store.cards.map(\.id)
        XCTAssertEqual(store.openNoteIDs.count, 4)
        XCTAssertEqual(store.unsavedAnchors.keys.first, live.id)
        other.id = UUID()
        other.assistantMessageID = UUID()
        XCTAssertNil(store.openSaved(other, in: scope, controller: controller))
        XCTAssertNotNil(store.capacityNotice)
        XCTAssertNil(store.start(.translate, quote: quote, in: scope, controller: controller))
        XCTAssertEqual(store.cards.map(\.id), original)
        store.collapse(saved.id, in: scope)
        XCTAssertNil(store.start(.translate, quote: quote, in: scope, controller: controller))
        XCTAssertEqual(controller.activeMarginSession, session)
        XCTAssertTrue(live.isStreaming)
        XCTAssertEqual(fixture.http.requests.count, 1)
        let newScope = store.activate(notebookID: scope.notebookID, pageID: UUID())
        XCTAssertTrue(store.cards.isEmpty)
        XCTAssertNil(controller.activeMarginSession)
        let fresh = try XCTUnwrap(store.start(.ask, quote: marginQuote(pageID: newScope.pageID),
                                              in: newScope, controller: controller))
        var late = session
        late.isStreaming = false
        late.contentMarkdown = "旧页结果"
        store.receive(late, for: fresh.id, in: scope)
        XCTAssertTrue(fresh.isStreaming)
        XCTAssertEqual(fresh.contentMarkdown, "")
        store.deactivate()
        XCTAssertNil(controller.activeMarginSession)
    }

    @MainActor
    func testComposerFailureRetryAndTerminalDeltaKeepOneCardAndOneAnchor() async throws {
        let fixture = try ChatFixture { _, index in
            if index == 0 { return .init(error: URLError(.notConnectedToInternet)) }
            return .init(chunks: [Data(Self.openAIEvent("A").utf8),
                                  Data((Self.openAIEvent("B") + "data: [DONE]\n\n").utf8)])
        }
        let controller = fixture.controller
        let store = FloatingMarginCardStore()
        let scope = store.activate(notebookID: UUID(), pageID: UUID())
        controller.loadNotebook(id: scope.notebookID, name: "重试", isReadOnlyDocument: false)
        let quote = marginQuote(pageID: scope.pageID)
        let card = try XCTUnwrap(store.compose(quote, in: scope))
        let anchors = store.unsavedAnchors
        XCTAssertTrue(store.start(.ask, quote: quote, prompt: "问题", replacing: card.id,
                                  in: scope, controller: controller) === card)
        try await waitUntil { card.errorMessage != nil }
        let first = card.session
        guard case .failed(let failedQuote, .ask, _) = card.source else { return XCTFail("缺少失败状态") }
        XCTAssertEqual(failedQuote, quote)
        XCTAssertTrue(store.start(.ask, quote: quote, prompt: card.title, replacing: card.id,
                                  in: scope, controller: controller) === card)
        store.receive(first, for: card.id, in: scope)
        XCTAssertTrue(card.isStreaming)
        try await waitUntil { !card.isStreaming }
        XCTAssertEqual(card.contentMarkdown, "AB")
        XCTAssertEqual(card.source, .result(session: card.session))
        XCTAssertEqual(card.title, "问题")
        XCTAssertEqual(store.unsavedAnchors, anchors)
        XCTAssertEqual(store.cards.map(\.id), [card.id])
        XCTAssertEqual(card.session, controller.activeMarginSession)
        XCTAssertNotNil(card.assistantMessageID)
        XCTAssertNotNil(card.session.pinRequest)
        XCTAssertEqual(controller.activeConversation?.messages.count, 2)
        var late = card.session
        late.contentMarkdown += "ignored"
        store.receive(late, for: card.id, in: scope)
        XCTAssertEqual(card.contentMarkdown, "AB")
    }

    @MainActor
    func testInlineMarginStreamsThroughProtocolAndPersistsTurnsWithoutConsumingDraft() async throws {
        let fixture = try ChatFixture { _, _ in
            .init(chunks: [Data(Self.openAIEvent("第一段").utf8),
                           Data((Self.openAIEvent(" $x^2$") + "data: [DONE]\n\n").utf8)])
        }
        let notebookID = UUID()
        let session: any AIChatSessionProviding = fixture.controller
        session.loadNotebook(id: notebookID, name: "课堂笔记", isReadOnlyDocument: false)
        session.createNewConversation()
        let conversationID = try XCTUnwrap(session.activeConversationID)
        session.configuration.explainPrompt = "用{targetLanguage}解释"
        session.configuration.translationPrompt = "译为{targetLanguage}"
        session.configuration.targetLanguage = "日语"
        session.draftInput = "侧栏未发送的草稿"
        session.pendingQuote = sampleQuote
        let image = AIImageAttachment(jpegData: Data([1, 2]), label: "待确认的图片")
        session.pendingImage = image
        let quote = marginQuote()
        var updates: [AIMarginLiveSession] = []
        let subscription = fixture.controller.$activeMarginSession.compactMap { $0 }.sink { updates.append($0) }
        defer { subscription.cancel() }
        let changed = expectation(description: "SwiftUI 单独观察页边问答可收到分段更新")
        session.startInlineMarginAction(.explain, quote: quote)
        XCTAssertEqual(session.activeMarginSession?.questionTitle, "解释：Inertia")
        XCTAssertEqual(session.activeMarginSession?.isStreaming, true)
        XCTAssertNil(session.activeMarginSession?.pinRequest)
        XCTAssertFalse(session.isStreaming)
        withObservationTracking {
            _ = session.activeMarginSession?.contentMarkdown
        } onChange: { changed.fulfill() }
        try await waitUntil { session.activeMarginSession?.isStreaming == false }
        await fulfillment(of: [changed], timeout: 1)
        XCTAssertTrue(updates.contains { $0.isStreaming && $0.contentMarkdown == "第一段" })
        XCTAssertEqual(updates.last?.contentMarkdown, "第一段 $x^2$")
        session.startInlineMarginAction(.translate, quote: quote)
        try await waitUntil { session.activeMarginSession?.isStreaming == false }
        XCTAssertEqual(session.activeMarginSession?.questionTitle, "翻译：Inertia")
        session.startInlineMarginAction(.ask, quote: quote, customPrompt: "  为什么物体会有惯性？  ")
        try await waitUntil { session.activeMarginSession?.isStreaming == false }
        let live = try XCTUnwrap(session.activeMarginSession)
        let answerID = try XCTUnwrap(live.assistantMessageID)
        XCTAssertEqual(live.action, .ask)
        XCTAssertEqual(live.questionTitle, "为什么物体会有惯性？")
        XCTAssertEqual(live.quotedText, quote.text)
        XCTAssertEqual(live.anchor, quote.anchor)
        XCTAssertEqual(live.pageID, quote.anchor?.pageID)
        XCTAssertEqual(live.modelName, session.configuration.model)
        XCTAssertEqual(live.conversationID, conversationID)
        XCTAssertNil(live.errorMessage)
        XCTAssertFalse(live.isSavedAsNote)
        XCTAssertNil(live.savedNoteID)
        XCTAssertEqual(live.pinRequest?.anchor, quote.anchor)
        XCTAssertEqual(live.pinRequest?.assistantMessageID, answerID)
        XCTAssertEqual(session.sourceQuote(forAssistantMessageID: answerID), quote)
        XCTAssertEqual(session.draftInput, "侧栏未发送的草稿")
        XCTAssertEqual(session.pendingQuote, sampleQuote)
        XCTAssertEqual(session.pendingImage, image)
        XCTAssertTrue(session.streamingContent.isEmpty)
        XCTAssertNil(session.lastErrorMessage)
        XCTAssertEqual(session.usageSummary.requestsToday, 3)
        let saved = try XCTUnwrap(fixture.store.load(notebookID: notebookID).first)
        XCTAssertEqual(saved.id, conversationID)
        XCTAssertEqual(saved.messages.last?.id, answerID)
        XCTAssertEqual(saved.messages.filter { $0.role == .user }.map(\.content),
                       ["用日语解释", "译为日语", "为什么物体会有惯性？"])
        let request = try XCTUnwrap(fixture.http.requests.last)
        let messages = try XCTUnwrap(try request.json()["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.count, 6) // 系统提示、两轮历史、当前提问。
        let prompt = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(prompt.contains(live.questionTitle))
        XCTAssertTrue(prompt.contains(quote.text))
        XCTAssertFalse(prompt.contains(session.draftInput))
        session.dismissActiveMarginSession()
        XCTAssertNil(session.activeMarginSession)
        session.focusMessage(conversationID: conversationID, messageID: answerID)
        XCTAssertEqual(session.highlightedMessageID, answerID)
    }

    @MainActor
    func testInlineMarginErrorsStayLocalAndPreserveSidebarRetry() async throws {
        let fixture = try makePageChat { _, index in
            switch index {
            case 0: return .init(status: 429)
            case 1: return .init(status: 401)
            default: return .stream("侧栏重试成功")
            }
        }
        let controller = fixture.controller
        controller.draftInput = "侧栏原问题"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        let sidebarError = controller.lastErrorMessage
        XCTAssertTrue(controller.canRetryLastMessage)
        controller.startInlineMarginAction(.translate, quote: marginQuote())
        try await waitUntil { controller.activeMarginSession?.isStreaming == false }
        let failed = try XCTUnwrap(controller.activeMarginSession)
        XCTAssertEqual(failed.errorMessage, AIError.unauthorized("").localizedDescription)
        XCTAssertNil(failed.pinRequest)
        XCTAssertNil(failed.assistantMessageID)
        controller.markActiveMarginSessionSaved(noteID: UUID())
        XCTAssertFalse(try XCTUnwrap(controller.activeMarginSession).isSavedAsNote)
        XCTAssertEqual(controller.lastErrorMessage, sidebarError)
        XCTAssertTrue(controller.canRetryLastMessage)
        XCTAssertEqual(controller.activeConversation?.messages.map(\.content), ["侧栏原问题"])
        XCTAssertEqual(controller.usageSummary, .empty)
        controller.retryLastMessage()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(controller.activeConversation?.messages.map(\.content), ["侧栏原问题", "侧栏重试成功"])
        XCTAssertEqual(controller.activeMarginSession, failed)
        var empty = marginQuote()
        empty.text = " \n "
        controller.startInlineMarginAction(.ask, quote: empty)
        XCTAssertNotNil(controller.activeMarginSession?.errorMessage)
        XCTAssertFalse(try XCTUnwrap(controller.activeMarginSession).isStreaming)
        XCTAssertEqual(fixture.http.requests.count, 3)
    }

    @MainActor
    func testInlineMarginCancellationReplacementAndNotebookSwitchDiscardLateWork() async throws {
        let cancelled = expectation(description: "关闭、替换和切换笔记均取消未完成的网络请求")
        cancelled.expectedFulfillmentCount = 3
        let fixture = try ChatFixture { _, index in
            .init(chunks: [Data(Self.openAIEvent("片段\(index)").utf8)], finish: false) { cancelled.fulfill() }
        }
        let controller = fixture.controller
        let first = UUID()
        let second = UUID()
        controller.loadNotebook(id: first, name: "原笔记", isReadOnlyDocument: false)
        controller.startInlineMarginAction(.explain, quote: marginQuote())
        try await waitUntil { controller.activeMarginSession?.contentMarkdown == "片段0" }
        let requestID = controller.activeMarginSession?.id
        controller.startInlineMarginAction(.ask, quote: marginQuote())
        XCTAssertNotEqual(controller.activeMarginSession?.id, requestID)
        try await waitUntil { controller.activeMarginSession?.contentMarkdown == "片段1" }
        XCTAssertTrue(try XCTUnwrap(controller.activeMarginSession).isStreaming)
        controller.dismissActiveMarginSession()
        XCTAssertNil(controller.activeMarginSession)
        controller.startInlineMarginAction(.translate, quote: marginQuote())
        try await waitUntil { controller.activeMarginSession?.contentMarkdown == "片段2" }
        controller.loadNotebook(id: second, name: "另一本", isReadOnlyDocument: false)
        await fulfillment(of: [cancelled], timeout: 3)
        XCTAssertNil(controller.activeMarginSession)
        XCTAssertNil(controller.lastErrorMessage)
        XCTAssertTrue(controller.conversations.isEmpty)
        XCTAssertTrue(fixture.store.load(notebookID: first).isEmpty)
        XCTAssertTrue(fixture.store.load(notebookID: second).isEmpty)
    }

    @MainActor
    func testInlineMarginDoesNotInterruptConcurrentSidebarStream() async throws {
        let fixture = try makePageChat { _, index in
            if index == 0 { return .init(chunks: [Data(Self.openAIEvent("侧栏片段").utf8)], finish: false) }
            return .stream("页边答案")
        }
        let controller = fixture.controller
        controller.draftInput = "侧栏问题"
        controller.sendDraft()
        try await waitUntil { controller.streamingContent == "侧栏片段" }
        let sidebarID = controller.activeConversationID
        controller.startInlineMarginAction(.ask, quote: marginQuote())
        try await waitUntil { controller.activeMarginSession?.isStreaming == false }
        let live = try XCTUnwrap(controller.activeMarginSession)
        XCTAssertEqual(live.contentMarkdown, "页边答案")
        XCTAssertNotEqual(live.conversationID, sidebarID)
        XCTAssertEqual(controller.activeConversationID, sidebarID)
        controller.dismissActiveMarginSession()
        XCTAssertTrue(controller.isStreaming)
        XCTAssertEqual(controller.streamingContent, "侧栏片段")
        controller.stopStreaming()
        XCTAssertEqual(controller.activeConversation?.messages.map(\.content), ["侧栏问题", "侧栏片段"])
        controller.focusMessage(conversationID: live.conversationID, messageID: try XCTUnwrap(live.assistantMessageID))
        XCTAssertEqual(controller.activeConversation?.messages.last?.content, "页边答案")
    }

    @MainActor
    func testInlineMarginPinReopenFollowUpAndUnpinUsePersistedPageAndConversation() async throws {
        let fixture = try ChatFixture()
        let notebook = Notebook(name: "页边批注", cover: .forest, paper: .lined)
        let store = NotebookStore(directory: fixture.store.fileURL(for: notebook.id).deletingLastPathComponent())
        let editor = EditorModel(notebook: notebook, store: store)
        let pageID = editor.pages[0].id
        let controller = fixture.controller
        controller.loadNotebook(id: notebook.id, name: notebook.name, isReadOnlyDocument: false)
        let quote = marginQuote(pageID: pageID)
        controller.startInlineMarginAction(.translate, quote: quote)
        try await waitUntil { controller.activeMarginSession?.isStreaming == false }
        let request = try XCTUnwrap(controller.activeMarginSession?.pinRequest)
        let anchor = try XCTUnwrap(request.anchor)
        let note = AIMarginNote(
            id: UUID(), quotedText: request.quotedText, contentMarkdown: request.contentMarkdown,
            linePDFRects: anchor.linePDFRects, textSource: anchor.textSource,
            normalizedFallbackRect: anchor.normalizedFallbackRect, preferredSide: .trailing, tint: .indigo,
            isCollapsed: true, conversationID: request.conversationID, assistantMessageID: request.assistantMessageID,
            modelName: request.modelName, createdAt: Date(), modifiedAt: Date()
        )
        editor.addMarginNote(note, to: pageID, undoManager: nil)
        editor.saveNow()
        controller.markActiveMarginSessionSaved(noteID: note.id)
        XCTAssertEqual(controller.activeMarginSession?.savedNoteID, note.id)
        XCTAssertEqual(controller.activeMarginSession?.isSavedAsNote, true)
        controller.dismissActiveMarginSession()
        controller.configuration.translationPrompt = "修改后的翻译模板"
        controller.configuration.targetLanguage = "英语"
        controller.loadNotebook(id: UUID(), name: "另一本", isReadOnlyDocument: false)
        controller.loadNotebook(id: notebook.id, name: notebook.name, isReadOnlyDocument: false)
        controller.createNewConversation()
        let sidebarID = controller.activeConversationID
        let reopened = EditorModel(notebook: notebook, store: store)
        let saved = try XCTUnwrap(reopened.pages[0].aiMarginNotes.first)
        controller.openSavedMarginNote(saved, on: pageID)
        let live = try XCTUnwrap(controller.activeMarginSession)
        XCTAssertEqual(live.savedNoteID, note.id)
        XCTAssertTrue(live.isSavedAsNote)
        XCTAssertFalse(live.isStreaming)
        XCTAssertEqual(live.action, .translate)
        XCTAssertEqual(live.questionTitle, "翻译：Inertia")
        XCTAssertEqual(live.anchor, quote.anchor)
        XCTAssertEqual(live.pinRequest, request)
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertEqual(controller.activeConversationID, sidebarID)
        controller.focusMessage(conversationID: live.conversationID, messageID: request.assistantMessageID)
        XCTAssertEqual(controller.activeConversationID, request.conversationID)
        XCTAssertEqual(controller.highlightedMessageID, request.assistantMessageID)
        reopened.removeMarginNote(note.id, on: pageID, undoManager: nil)
        reopened.saveNow()
        controller.markActiveMarginSessionSaved(noteID: nil)
        XCTAssertNil(controller.activeMarginSession?.savedNoteID)
        XCTAssertEqual(controller.activeMarginSession?.isSavedAsNote, false)
        XCTAssertTrue(EditorModel(notebook: notebook, store: store).pages[0].aiMarginNotes.isEmpty)
        controller.dismissActiveMarginSession()
        XCTAssertNil(controller.activeMarginSession)
    }

    @MainActor
    func testInlineMarginLegacyQuoteUsesBoundPageAndReadOnlyNotebookNeverWrites() async throws {
        let fixture = try ChatFixture()
        let controller = fixture.controller
        let pageID = UUID()
        let notebookID = UUID()
        controller.loadNotebook(id: notebookID, name: "只读", isReadOnlyDocument: true)
        controller.startInlineMarginAction(.explain, quote: sampleQuote)
        XCTAssertNil(controller.activeMarginSession)
        controller.bindPageActions(AINotebookActionCallbacks(currentPageIDProvider: { pageID }))
        controller.startInlineMarginAction(.explain, quote: sampleQuote)
        try await waitUntil { controller.activeMarginSession?.isStreaming == false }
        XCTAssertEqual(controller.activeMarginSession?.pageID, pageID)
        XCTAssertEqual(controller.activeConversation?.messages.first?.quote?.anchor?.pageID, pageID)
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertTrue(fixture.store.load(notebookID: notebookID).isEmpty)
    }

    @MainActor
    func testInlineMarginConversationWriteFailureKeepsAnswerAndReportsOnlyInMargin() async throws {
        let fixture = try ChatFixture()
        let controller = fixture.controller
        let notebookID = UUID()
        let folder = fixture.store.fileURL(for: notebookID).deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("占用目录路径".utf8).write(to: folder)
        controller.loadNotebook(id: notebookID, name: "课堂笔记", isReadOnlyDocument: false)
        controller.startInlineMarginAction(.explain, quote: marginQuote())
        try await waitUntil { controller.activeMarginSession?.isStreaming == false }
        let live = try XCTUnwrap(controller.activeMarginSession)
        XCTAssertEqual(live.contentMarkdown, "普通回答")
        XCTAssertTrue(live.errorMessage?.contains("无法保存 AI 对话") == true)
        XCTAssertNil(controller.lastErrorMessage)
        XCTAssertFalse(controller.canRetryLastMessage)
        XCTAssertNil(live.pinRequest)
        XCTAssertEqual(try String(contentsOf: folder, encoding: .utf8), "占用目录路径")
    }

    // MARK: - #173 整页操作的实际 HTTP 载荷、确认与重试

    func testVisionCapabilityUsesProviderAndExactModelIDs() {
        let cases: [(AIProviderPreset, String, AIModelVisionCapability)] = [
            (.gemini, "gemini-4-hydrogen", .supported),
            (.openAI, "gpt-4o-mini", .supported),
            (.anthropic, "claude-sonnet-5-5", .supported),
            (.openRouter, "google/gemini-4-neon", .supported),
            (.deepSeek, "deepseek-flash", .unsupported),
            (.openRouter, "deepseek/deepseek-v4-flash", .unsupported),
            (.custom, "qwen3:8b", .unsupported),
            (.gemini, "gemini-4-hydrogen-unverified", .unknown),
            (.openRouter, "some-host/gemini-4-neon", .unknown),
            (.custom, "gpt-4o", .unknown),
            (.openAI, "gemini-4-neon", .unknown),
            (.openAI, "", .unknown)
        ]
        for (provider, model, expected) in cases {
            let capability = AIConfigurationStore.visionCapability(for: model, provider: provider)
            XCTAssertEqual(capability, expected, "\(provider) \(model)")
            XCTAssertEqual(capability.allowsImageInput, expected == .supported)
        }
    }

    @MainActor
    func testThreePageActionsSendOnlyLocalNativeScannedAndMergedText() async throws {
        let fixture = try ChatFixture()
        let controller = fixture.controller
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let notebook = Notebook(name: "课本", cover: .forest, paper: .blank)
        let store = NotebookStore(directory: root)
        let scan = PDFOCRFixture.scan([("Scanned botanical chapter", CGPoint(x: 40, y: 230))])
        let pdfs = [
            PDFOCRFixture.data { _, _ in PDFOCRFixture.drawText("Native chapter", at: CGPoint(x: 40, y: 150)) },
            PDFOCRFixture.data { _, _ in scan.draw(at: .zero) },
            PDFOCRFixture.mixedData()
        ]
        let pages = try pdfs.map { pdf -> Page in
            let asset = UUID()
            try store.savePDF(pdf, assetID: asset)
            var page = Page(template: .blank)
            page.pdfSource = PDFPageSource(assetID: asset, pageIndex: 0, pageWidth: 420, pageHeight: 595)
            return page
        }
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: pages))
        let model = EditorModel(notebook: notebook, store: store)
        controller.loadNotebook(id: notebook.id, name: notebook.name, isReadOnlyDocument: false)
        controller.bindPageActions(AINotebookActionCallbacks(
            onRequestPageMaterial: { screenshot in
                XCTAssertFalse(screenshot)
                return await AINotebookBridge.extractPageMaterial(model: model, notebookName: notebook.name)
            },
            currentPageIDProvider: { model.currentPageID }
        ))
        controller.pendingImage = AIImageAttachment(jpegData: pageJPEG(), label: "待发送")
        controller.pendingQuote = sampleQuote
        controller.draftInput = "未发送的提问"
        let expected = ["Native chapter", "Scanned botanical chapter", "Orchid archive"]
        let actions: [(AIQuickAction, String)] = [
            (.summarizePage, "概括本页"), (.translatePage, "翻译为"), (.generateFlashcard, "Q:")
        ]
        for (index, page) in pages.enumerated() {
            model.setCurrentPage(page.id)
            for (action, prompt) in actions {
                let initialCount = fixture.http.requests.count
                controller.triggerQuickAction(action, quote: sampleQuote, pageContext: nil)
                XCTAssertEqual(fixture.http.requests.count, initialCount)
                try await waitUntil { controller.preparingPageAction == nil && !controller.isStreaming }
                XCTAssertNil(controller.lastPageActionFailure)
                XCTAssertEqual(fixture.http.requests.count, initialCount + 1)
                let request = try XCTUnwrap(fixture.http.requests.last)
                let messages = try XCTUnwrap(try request.json()["messages"] as? [[String: Any]])
                XCTAssertEqual(messages.count, 2, "整页请求必须隔离历史对话")
                let text = try XCTUnwrap(messages.last?["content"] as? String)
                XCTAssertTrue(text.contains(prompt))
                XCTAssertTrue(text.contains(expected[index]), text)
                XCTAssertFalse(text.contains(sampleQuote.text) || text.contains("未发送的提问"))
                if index == 2 {
                    XCTAssertEqual(text.components(separatedBy: "Selectable reference").count, 2)
                    XCTAssertTrue(text.contains("Native closing text"))
                }
            }
        }
        XCTAssertEqual(controller.pendingQuote, sampleQuote)
        XCTAssertEqual(controller.pendingImage?.label, "待发送")
        XCTAssertEqual(controller.draftInput, "未发送的提问")
    }

    @MainActor
    func testPageAttachmentRequiresConfirmationAndOnlySendsPreviewOnce() async throws {
        let fixture = try makePageChat()
        let controller = fixture.controller
        let input = PageInput(jpeg: pageJPEG())
        controller.bindPageActions(input.callbacks)
        controller.pendingImage = AIImageAttachment(jpegData: Data([1, 2, 3]), label: "旧图")
        controller.pendingQuote = sampleQuote

        controller.requestPageQuickActionWithAttachment(.generateFlashcard)
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        let preview = try XCTUnwrap(controller.pendingPageAttachmentConfirmation)
        XCTAssertEqual(preview.action, .generateFlashcard)
        XCTAssertEqual(preview.pageID, input.id)
        XCTAssertEqual(preview.pageNumber, 6)
        XCTAssertEqual(preview.notebookName, "课本")
        XCTAssertEqual(preview.screenshotJPEGData, input.jpeg)
        XCTAssertTrue(preview.mayContainAnnotations && preview.hasTextFallback)
        XCTAssertTrue(preview.providerTitle.contains(AIProviderPreset.gemini.title))
        XCTAssertEqual(preview.modelName, controller.configuration.model)
        XCTAssertTrue(fixture.http.requests.isEmpty)
        controller.cancelPendingPageAttachment()
        controller.confirmPendingPageAttachment()
        XCTAssertNil(controller.pendingPageAttachmentConfirmation)
        XCTAssertNil(controller.activeConversation)
        XCTAssertTrue(fixture.http.requests.isEmpty)

        controller.requestPageQuickActionWithAttachment(.translatePage)
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        controller.fallbackPendingPageActionToTextOnly()
        try await waitUntil { !controller.isStreaming }
        let textRequest = try XCTUnwrap(fixture.http.requests.first)
        let messages = try XCTUnwrap(try textRequest.json()["messages"] as? [[String: Any]])
        let text = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(text.contains(input.text) && text.contains("翻译为"))
        XCTAssertNil(controller.pendingPageAttachmentConfirmation)

        controller.requestPageQuickActionWithAttachment(.summarizePage)
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        controller.confirmPendingPageAttachment()
        controller.confirmPendingPageAttachment()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(fixture.http.requests.count, 2)
        let request = try XCTUnwrap(fixture.http.requests.last)
        let turns = try XCTUnwrap(try request.json()["messages"] as? [[String: Any]])
        let parts = try XCTUnwrap(turns.last?["content"] as? [[String: Any]])
        let image = try XCTUnwrap(parts.last?["image_url"] as? [String: String])
        XCTAssertEqual(image["url"], "data:image/jpeg;base64,\(input.jpeg.base64EncodedString())")
        XCTAssertEqual(controller.pendingImage?.label, "旧图")
        XCTAssertEqual(controller.pendingQuote, sampleQuote)
        controller.regenerateMessage(try XCTUnwrap(controller.activeConversation?.messages.last?.id))
        XCTAssertFalse(controller.isStreaming)
        XCTAssertEqual(fixture.http.requests.count, 2, "重新生成不可重放整页 JPEG")
    }

    @MainActor
    func testUnsupportedUnknownAndChangedDestinationsCannotReceiveImages() async throws {
        let fixture = try makePageChat()
        let controller = fixture.controller
        let input = PageInput(jpeg: pageJPEG())
        controller.bindPageActions(input.callbacks)
        for (model, hasText) in [("gemini-pro", true), ("gemini-unknown", false)] {
            input.text = hasText ? "可用正文" : ""
            controller.switchModel(model)
            controller.requestPageQuickActionWithAttachment(.translatePage)
            try await waitUntil { controller.preparingPageAction == nil }
            XCTAssertEqual(controller.lastPageActionFailure?.failureReason,
                           .modelUnsupportedImage(model: model, provider: .gemini, hasTextFallback: hasText))
            XCTAssertNil(controller.pendingPageAttachmentConfirmation)
            XCTAssertEqual(input.captures.last, false)
        }
        XCTAssertTrue(fixture.http.requests.isEmpty)
        input.text = "正文"
        controller.switchModel(AIProviderPreset.gemini.defaultModel)
        controller.requestPageQuickActionWithAttachment(.translatePage)
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        controller.switchModel("gemini-unknown")
        controller.confirmPendingPageAttachment()
        XCTAssertTrue(fixture.http.requests.isEmpty)
        XCTAssertEqual(controller.lastPageActionFailure?.failureReason, .modelUnsupportedImage(
            model: "gemini-unknown", provider: .gemini, hasTextFallback: true
        ))
        controller.fallbackPendingPageActionToTextOnly()
        try await waitUntil { controller.preparingPageAction == nil && !controller.isStreaming }
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertFalse(try XCTUnwrap(controller.activeConversation?.messages.first).hasImageAttachment)

        controller.switchModel(AIProviderPreset.gemini.defaultModel)
        controller.requestPageQuickActionWithAttachment(.summarizePage)
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        controller.switchModel("gemini-4-neon")
        controller.confirmPendingPageAttachment()
        XCTAssertFalse(controller.isStreaming)
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertNil(controller.pendingPageAttachmentConfirmation)
    }

    @MainActor
    func testAllExtractionFailuresRetryOriginalFlashcardWithoutHistoryOrDraft() async throws {
        for hasHistory in [false, true] {
            let fixture = try makePageChat()
            let controller = fixture.controller
            let input = PageInput(jpeg: pageJPEG())
            let origin = input.id
            controller.bindPageActions(input.callbacks)
            if hasHistory {
                controller.draftInput = "old message"
                controller.sendDraft()
                try await waitUntil { !controller.isStreaming }
            }
            let previousCount = fixture.http.requests.count
            controller.pendingQuote = sampleQuote
            controller.pendingImage = AIImageAttachment(jpegData: pageJPEG(), label: "draft image")
            input.text = ""
            let reasons: [AIPageActionFailureReason] = [
                .pageUnreadable(detail: "页面丢失"), .ocrFailed(detail: "OCR 失败"),
                .screenshotFailed(detail: "截图失败"), .noUsableBodyText(pageNumber: 6)
            ]
            for reason in reasons {
                input.failure = reason
                if case .screenshotFailed = reason {
                    controller.requestPageQuickActionWithAttachment(.generateFlashcard)
                } else {
                    controller.triggerQuickAction(.generateFlashcard, quote: sampleQuote, pageContext: nil)
                }
                try await waitUntil { controller.preparingPageAction == nil }
                XCTAssertEqual(controller.lastPageActionFailure?.failureReason, reason)
                XCTAssertEqual(controller.lastPageActionFailure?.originPageID, origin)
                XCTAssertEqual(controller.lastPageActionFailure?.originPageNumber, 6)
                XCTAssertEqual(fixture.http.requests.count, previousCount)
            }

            input.id = UUID()
            var requestedJump: UUID?
            controller.retryPageQuickAction(currentPageID: input.id) { requestedJump = $0 }
            XCTAssertEqual(requestedJump, origin)
            XCTAssertEqual(input.captures.count, 4)
            XCTAssertEqual(fixture.http.requests.count, previousCount)
            input.id = origin
            input.failure = nil
            input.text = "重新提取的正文"
            controller.retryPageQuickAction(currentPageID: origin) { _ in XCTFail("已在原页") }
            try await waitUntil { controller.preparingPageAction == nil && !controller.isStreaming }
            XCTAssertNil(controller.lastPageActionFailure)
            XCTAssertEqual(input.captures, [false, false, true, false, false])
            XCTAssertEqual(fixture.http.requests.count, previousCount + 1)
            let request = try XCTUnwrap(fixture.http.requests.last)
            let turns = try XCTUnwrap(try request.json()["messages"] as? [[String: Any]])
            XCTAssertEqual(turns.count, 2)
            let text = try XCTUnwrap(turns.last?["content"] as? String)
            XCTAssertTrue(text.contains("Q:") && text.contains("重新提取的正文"))
            XCTAssertFalse(text.contains("old message") || text.contains(sampleQuote.text))
        }
    }

    @MainActor
    func testFailedImageRequestRetriesWithNewPreviewAndFreshMaterial() async throws {
        let fixture = try makePageChat { _, index in index == 0 ? .init(status: 429) : .stream("重试成功") }
        let controller = fixture.controller
        let input = PageInput(jpeg: pageJPEG())
        controller.bindPageActions(input.callbacks)
        input.text = ""
        controller.triggerQuickAction(.summarizePage, quote: nil, pageContext: nil)
        try await waitUntil { controller.preparingPageAction == nil }
        XCTAssertEqual(controller.lastPageActionFailure?.failureReason, .noUsableBodyText(pageNumber: 6))
        controller.requestPageQuickActionWithAttachment(.summarizePage)
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        let first = try XCTUnwrap(controller.pendingPageAttachmentConfirmation)
        XCTAssertFalse(first.hasTextFallback)
        controller.confirmPendingPageAttachment()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(controller.lastPageActionFailure?.failureReason, .requestFailed(.rateLimited("")))
        XCTAssertEqual(controller.lastPageActionFailure?.usedImageAttachment, true)
        input.text = "更新后的正文"
        controller.retryLastMessage()
        try await waitUntil { controller.pendingPageAttachmentConfirmation != nil }
        let second = try XCTUnwrap(controller.pendingPageAttachmentConfirmation)
        XCTAssertNotEqual(second.id, first.id)
        XCTAssertEqual(second.pageID, first.pageID)
        XCTAssertEqual(second.action, .summarizePage)
        XCTAssertTrue(second.hasTextFallback)
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertEqual(input.captures, [false, true, true])
        controller.confirmPendingPageAttachment()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(fixture.http.requests.count, 2)
        XCTAssertNil(controller.lastPageActionFailure)
        XCTAssertEqual(controller.activeConversation?.messages.last?.content, "重试成功")
        let user = try XCTUnwrap(controller.activeConversation?.messages.last { $0.role == .user })
        XCTAssertEqual(user.quote?.text, input.text)
    }

    @MainActor
    func testUnboundPageActionCannotRetryAnEarlierOrdinaryMessage() async throws {
        let fixture = try makePageChat()
        let controller = fixture.controller
        controller.draftInput = "之前的提问"
        controller.sendDraft()
        try await waitUntil { !controller.isStreaming }
        controller.triggerQuickAction(.generateFlashcard, quote: nil, pageContext: nil)
        XCTAssertNotNil(controller.lastErrorMessage)
        XCTAssertFalse(controller.canRetryLastMessage)
        controller.retryLastMessage()
        XCTAssertFalse(controller.isStreaming)
        XCTAssertEqual(fixture.http.requests.count, 1)
    }

    @MainActor
    func testManualFormulaScreenshotAlsoNeedsPreviewAndIsNotReplayable() async throws {
        let fixture = try makePageChat()
        let controller = fixture.controller
        let image = AIImageAttachment(jpegData: pageJPEG(), label: "公式截图", pageNumber: 3,
                                      pageID: UUID(), notebookName: "课本", mayContainAnnotations: true)
        controller.pendingImage = image
        controller.draftInput = "推导公式"
        controller.sendDraft()
        XCTAssertEqual(controller.pendingPageAttachmentConfirmation?.action, .ask)
        XCTAssertEqual(controller.pendingPageAttachmentConfirmation?.pageNumber, 3)
        XCTAssertEqual(controller.pendingPageAttachmentConfirmation?.mayContainAnnotations, true)
        XCTAssertTrue(fixture.http.requests.isEmpty)
        controller.cancelPendingPageAttachment()
        XCTAssertEqual(controller.pendingImage, image)
        XCTAssertEqual(controller.draftInput, "推导公式")
        controller.sendDraft()
        controller.confirmPendingPageAttachment()
        try await waitUntil { !controller.isStreaming }
        XCTAssertEqual(fixture.http.requests.count, 1)
        XCTAssertEqual(controller.activeConversation?.messages.first?.content, "推导公式")
        XCTAssertNil(controller.pendingImage)
        controller.retryLastMessage()
        XCTAssertFalse(controller.isStreaming)
        XCTAssertEqual(fixture.http.requests.count, 1)
    }

    @MainActor
    func testLateExtractionCannotSendAfterPageOrNotebookChanges() async throws {
        let fixture = try makePageChat()
        let controller = fixture.controller
        let input = PageInput(jpeg: pageJPEG())
        var resume: CheckedContinuation<Void, Never>?
        var finished = false
        let callbacks = AINotebookActionCallbacks(
            onRequestPageMaterial: { attach in
                let material = await input.callbacks.onRequestPageMaterial(attach)
                await withCheckedContinuation { resume = $0 }
                finished = true
                return material
            },
            currentPageIDProvider: { input.id }
        )
        controller.bindPageActions(callbacks)
        for switchNotebook in [false, true] {
            finished = false
            resume = nil
            controller.triggerQuickAction(.translatePage, quote: nil, pageContext: nil)
            try await waitUntil { resume != nil }
            if switchNotebook {
                controller.loadNotebook(id: UUID(), name: "另一本", isReadOnlyDocument: false)
            } else {
                input.id = UUID()
            }
            resume?.resume()
            try await waitUntil { finished && controller.preparingPageAction == nil }
            XCTAssertTrue(fixture.http.requests.isEmpty)
            XCTAssertNil(controller.pendingPageAttachmentConfirmation)
            XCTAssertNil(controller.activeConversation)
        }
        XCTAssertNil(controller.lastPageActionFailure)
    }

    @MainActor
    private func makePageChat(handler: @escaping HTTPFixture.Handler = { _, _ in .stream("结果") }) throws -> ChatFixture {
        let fixture = try ChatFixture(provider: .gemini, localGeminiAPIKeyProvider: { "test-key" }, handler: handler)
        fixture.controller.switchModel(AIProviderPreset.gemini.defaultModel)
        fixture.controller.loadNotebook(id: UUID(), name: "课本", isReadOnlyDocument: false)
        return fixture
    }

    private func pageJPEG() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 16, height: 24)).jpegData(withCompressionQuality: 0.8) {
            UIColor.blue.setFill()
            $0.fill(CGRect(x: 2, y: 4, width: 8, height: 12))
        }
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

@MainActor
private final class PageInput {
    var id = UUID()
    var text = "公式正文"
    var failure: AIPageActionFailureReason?
    var captures: [Bool] = []
    let jpeg: Data

    init(jpeg: Data) { self.jpeg = jpeg }

    var callbacks: AINotebookActionCallbacks {
        AINotebookActionCallbacks(onRequestPageMaterial: { [self] capture in
            captures.append(capture)
            if case .pageUnreadable(let detail) = failure { return .unreadable(detail) }
            let snapshot = AIPageContextSnapshot(
                notebookName: "课本", pageID: id, pageNumber: 6, extractedText: text,
                screenshotJPEGData: capture ? jpeg : nil
            )
            return AIPageMaterialExtractionResult(
                snapshot: snapshot, hasUsableBodyText: !text.isEmpty, usedPDFOCR: true,
                includesTextBoxes: true, includesHandwriting: false, failure: failure
            )
        }, currentPageIDProvider: { self.id }, currentPageNumberProvider: { 6 })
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
