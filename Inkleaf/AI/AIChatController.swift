import Foundation
import Observation

@Observable @MainActor
final class AIChatController: AIChatSessionProviding {
    static let shared = AIChatController()

    var configuration: AIConfiguration {
        get { settings }
        set {
            let normalized = AIConfigurationStore.normalized(newValue)
            guard settings != normalized else { return }
            settings = normalized
            configurationStore.save(normalized)
            lastConnectionTest = nil
        }
    }

    private var settings: AIConfiguration
    private(set) var conversations: [AIConversation] = []
    private(set) var activeConversationID: UUID?
    private(set) var isStreaming = false
    private(set) var streamingContent = ""
    private(set) var lastErrorMessage: String?
    var draftInput = ""
    var pendingQuote: AIQuoteContext?
    var pendingImage: AIImageAttachment?
    private(set) var isTestingConnection = false
    private(set) var lastConnectionTest: AIConnectionTestResult?
    private(set) var isFetchingModels = false
    private var fetchedModelsByProvider: [AIProviderPreset: [String]] = [:]
    private(set) var usageSummary: AIUsageSummary
    private var credentialRevision = 0

    private let keychain: any AIKeychainStoring
    private let configurationStore: AIConfigurationStore
    private let client: AIStreamingClient
    private let conversationStore: AIConversationStore
    private let usageStore: AIUsageStore
    private let localGeminiAPIKeyProvider: @Sendable () -> String?
    @ObservationIgnored private var notebookID: UUID?
    @ObservationIgnored private var isReadOnlyDocument = false
    @ObservationIgnored private var hasUnsavedConversations = false
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var reply: Reply?
    // JPEG bytes are never encoded in a session; the latest image can be reused until the notebook changes.
    @ObservationIgnored private var recentImage: (userID: UUID, attachment: AIImageAttachment)?

    private struct Reply {
        let token = UUID()
        let conversationID: UUID
        let userID: UUID
        let replacementID: UUID?
        let model: String
        let estimatedInputTokens: Int
    }

    init(
        keychain: any AIKeychainStoring = KeychainAIKeyStore(),
        configurationStore: AIConfigurationStore = AIConfigurationStore(),
        client: AIStreamingClient = AIStreamingClient(),
        conversationStore: AIConversationStore = AIConversationStore(),
        usageStore: AIUsageStore = AIUsageStore(),
        localGeminiAPIKeyProvider: @escaping @Sendable () -> String? = { AILocalSecrets.geminiAPIKey() }
    ) {
        self.keychain = keychain
        self.configurationStore = configurationStore
        self.client = client
        self.conversationStore = conversationStore
        self.usageStore = usageStore
        self.localGeminiAPIKeyProvider = localGeminiAPIKeyProvider
        self.settings = configurationStore.load()
        self.usageSummary = usageStore.summary()
    }

    var activeConversation: AIConversation? {
        conversations.first { $0.id == activeConversationID }
    }

    var hasActiveAPIKey: Bool { hasAPIKey(for: configuration.provider) }

    func apiKey(for provider: AIProviderPreset) -> String {
        resolvedAPIKey(for: provider).value
    }

    func apiKeySource(for provider: AIProviderPreset) -> AIAPIKeySource {
        resolvedAPIKey(for: provider).source
    }

    func fetchedModels(for provider: AIProviderPreset) -> [String] {
        fetchedModelsByProvider[provider] ?? []
    }

    private func resolvedAPIKey(for provider: AIProviderPreset) -> (value: String, source: AIAPIKeySource) {
        _ = credentialRevision
        if let key = keychain.loadAPIKey(for: provider)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            return (key, .keychain)
        }
        if provider == .gemini, let key = AILocalSecrets.sanitize(localGeminiAPIKeyProvider()) {
            return (key, .localBuildConfig)
        }
        return ("", .none)
    }

    func hasAPIKey(for provider: AIProviderPreset) -> Bool {
        !apiKey(for: provider).isEmpty
    }

    func resetUsageStats() {
        usageStore.reset()
        usageSummary = .empty
    }

    func saveSettings(configuration: AIConfiguration, apiKey: String?) {
        lastErrorMessage = nil
        if let apiKey {
            do {
                try keychain.saveAPIKey(apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
                                        for: configuration.provider)
                credentialRevision += 1
            } catch {
                lastErrorMessage = error.localizedDescription
                return
            }
        }
        var cleaned = configuration
        // 为当前激活服务商新保存非空 Key 且尚未拉取过模型时，保持模型归属干净一致；
        // 仅做本地归一化，不触发网络请求，测试中也不会阻塞主流程。
        if let apiKey,
           !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           configuration.provider == self.configuration.provider,
           fetchedModels(for: configuration.provider).isEmpty,
           !cleaned.customModels.contains(cleaned.model),
           !AIConfigurationStore.modelBelongsToProvider(cleaned.model, provider: cleaned.provider) {
            cleaned.model = cleaned.provider.defaultModel
        }
        self.configuration = AIConfigurationStore.normalized(cleaned)
        lastConnectionTest = nil
    }

    func clearAPIKey(for provider: AIProviderPreset) {
        do {
            try keychain.deleteAPIKey(for: provider)
            credentialRevision += 1
            lastErrorMessage = nil
            if provider == configuration.provider { lastConnectionTest = nil }
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func switchModel(_ model: String) {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var settings = configuration
        settings.model = trimmed
        saveSettings(configuration: settings, apiKey: nil)
    }

    func switchProvider(_ preset: AIProviderPreset) {
        guard preset != configuration.provider else { return }
        var settings = configuration
        settings.applyPreset(preset)
        let cached = fetchedModels(for: preset)
        if !cached.isEmpty {
            let preferred = preset.defaultModel
            let usable = cached.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !cached.contains(preferred),
               !preset.recommendedModels.contains(preferred),
               let fallback = usable.first,
               AIConfigurationStore.modelBelongsToProvider(fallback, provider: preset) {
                settings.model = fallback
            }
        }
        saveSettings(configuration: settings, apiKey: nil)
    }

    func testConnection() async -> AIConnectionTestResult {
        guard !isTestingConnection else { return .failure("正在测试连接，请稍后。") }
        let settings = configuration
        let revision = credentialRevision
        isTestingConnection = true
        lastConnectionTest = nil
        defer { isTestingConnection = false }
        let result = await client.testConnection(configuration: settings, apiKey: apiKey(for: settings.provider))
        if configuration == settings, credentialRevision == revision { lastConnectionTest = result }
        return result
    }

    func refreshAvailableModels() async -> Result<[String], AIError> {
        guard !isFetchingModels else {
            return .failure(.httpError(statusCode: 0, message: "正在拉取模型列表，请稍候。"))
        }
        let settings = configuration
        let key = apiKey(for: settings.provider)
        isFetchingModels = true
        defer { isFetchingModels = false }
        do {
            let models = try await client.fetchAvailableModels(configuration: settings, apiKey: key)
            fetchedModelsByProvider[settings.provider] = models
            return .success(models)
        } catch let error as AIError {
            return .failure(error)
        } catch {
            return .failure(.networkUnavailable(error.localizedDescription))
        }
    }

    func loadNotebook(id: UUID, name _: String, isReadOnlyDocument: Bool) {
        guard notebookID != id || self.isReadOnlyDocument != isReadOnlyDocument else { return }
        // A failure reported for the notebook already open must stop writes immediately.
        if notebookID == id, isReadOnlyDocument { self.isReadOnlyDocument = true }
        stopStreaming()
        persistConversations()
        let saveError = hasUnsavedConversations && !self.isReadOnlyDocument ? lastErrorMessage : nil

        notebookID = id
        self.isReadOnlyDocument = isReadOnlyDocument
        conversations = conversationStore.load(notebookID: id).sorted { $0.updatedAt > $1.updatedAt }
        activeConversationID = conversations.first?.id
        hasUnsavedConversations = false
        recentImage = nil
        resetComposer()
        lastErrorMessage = saveError
    }

    func createNewConversation() {
        guard notebookID != nil else { return }
        stopStreaming()
        resetComposer()
        lastErrorMessage = nil
        _ = appendConversation()
        didChangeConversations()
    }

    func selectConversation(_ id: UUID) {
        guard id != activeConversationID, conversations.contains(where: { $0.id == id }) else { return }
        stopStreaming()
        activeConversationID = id
        resetComposer()
        lastErrorMessage = nil
    }

    func deleteConversation(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        if activeConversationID == id {
            stopStreaming()
            resetComposer()
            lastErrorMessage = nil
        }
        if let recentImage,
           conversations.first(where: { $0.id == id })?.messages.contains(where: { $0.id == recentImage.userID }) == true {
            self.recentImage = nil
        }
        conversations.removeAll { $0.id == id }
        if activeConversationID == id { activeConversationID = conversations.first?.id }
        didChangeConversations()
    }

    func sendDraft() {
        guard canSend else { return }
        let text = draftInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || pendingQuote != nil || pendingImage != nil else { return }
        let quote = pendingQuote
        let image = pendingImage
        resetComposer()
        send(text.isEmpty && image != nil ? "请分析这张图片。" : text, quote: quote, image: image)
    }

    func triggerQuickAction(
        _ action: AIQuickAction,
        quote: AIQuoteContext?,
        pageContext: AIPageContextSnapshot?
    ) {
        if action == .ask {
            pendingQuote = quote
            return
        }
        guard canSend else { return }
        switch action {
        case .translate, .explain:
            guard let quote else { return }
            let template = action == .translate ? configuration.translationPrompt : configuration.explainPrompt
            send(template.replacingOccurrences(of: "{targetLanguage}", with: configuration.targetLanguage), quote: quote)
        case .summarizePage, .translatePage, .generateFlashcard:
            let source = action == .generateFlashcard ? (quote ?? Self.pageQuote(pageContext)) : Self.pageQuote(pageContext)
            let image = (action == .generateFlashcard && quote != nil) ? nil : Self.pageImage(pageContext)
            let prompt: String
            switch action {
            case .summarizePage:
                prompt = "请用简体中文概括本页的核心观点、关键概念和结论，必要时分点。不要补写原文没有的信息。"
            case .translatePage:
                prompt = "请将本页内容翻译为\(configuration.targetLanguage)，保留原文的段落结构、专业术语和公式。"
            default:
                prompt = "请根据材料或上文对话生成一张精炼的复习闪卡，只输出两行：\nQ: 一个明确的复习问题\nA: 准确简洁的答案"
            }
            let hasHistory = activeConversation?.messages.contains { !$0.isError && $0.role == .assistant } ?? false
            guard source != nil || image != nil || (action == .generateFlashcard && hasHistory) else {
                lastErrorMessage = "未找到可用的文字或页面截图。"
                return
            }
            send(prompt, quote: source, image: image)
        case .ask:
            break
        }
    }

    func stopStreaming() {
        guard let reply else { return }
        streamTask?.cancel()
        finishReply(token: reply.token, error: nil)
    }

    func retryLastMessage() {
        stopStreaming()
        guard let current = activeConversation,
              let userIndex = current.messages.lastIndex(where: { $0.role == .user }) else { return }
        let replacement = current.messages.dropFirst(userIndex + 1).first { $0.role == .assistant }
        startReply(in: current, userIndex: userIndex, replacementID: replacement?.id)
    }

    func regenerateMessage(_ messageID: UUID) {
        guard let current = activeConversation,
              current.messages.contains(where: { $0.id == messageID && $0.role == .assistant }) else { return }
        stopStreaming()
        guard let conversation = activeConversation,
              let index = conversation.messages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }),
              let userIndex = conversation.messages[..<index].lastIndex(where: { $0.role == .user }) else { return }
        startReply(in: conversation, userIndex: userIndex, replacementID: messageID)
    }

    func clearError() { lastErrorMessage = nil }

    func buildFlashcardDraft(from assistantMessage: AIMessage) -> AIFlashcardDraft {
        if let draft = Self.structuredFlashcard(assistantMessage.content) { return draft }
        let conversation = conversations.first { $0.messages.contains(where: { $0.id == assistantMessage.id }) }
        let preceding: AIMessage?
        if let messages = conversation?.messages, let index = messages.firstIndex(where: { $0.id == assistantMessage.id }) {
            preceding = messages[..<index].last { $0.role == .user }
        } else {
            preceding = nil
        }
        let question = (preceding?.quote?.text ?? preceding?.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return AIFlashcardDraft(question: question.isEmpty ? "复习要点" : question,
                                answer: assistantMessage.content.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var canSend: Bool { notebookID != nil && !isStreaming }

    private func resetComposer() {
        draftInput = ""
        pendingQuote = nil
        pendingImage = nil
    }

    private func appendConversation() -> UUID {
        let conversation = AIConversation()
        conversations.insert(conversation, at: 0)
        activeConversationID = conversation.id
        return conversation.id
    }

    private func send(_ text: String, quote: AIQuoteContext? = nil, image: AIImageAttachment? = nil) {
        let id = activeConversationID ?? appendConversation()
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let message = AIMessage(role: .user, content: text, quote: quote, hasImageAttachment: image != nil)
        if let image { recentImage = (message.id, image) }
        if !conversations[index].messages.contains(where: { $0.role == .user }) {
            conversations[index].title = Self.title(for: message)
        }
        conversations[index].messages.append(message)
        conversations[index].updatedAt = Date()
        let conversation = conversations[index]
        didChangeConversations()
        startReply(in: conversation, userIndex: conversation.messages.count - 1, replacementID: nil)
    }

    private func startReply(in conversation: AIConversation, userIndex: Int, replacementID: UUID?) {
        let settings = configuration
        let key = apiKey(for: settings.provider)
        let user = conversation.messages[userIndex]
        let history = conversation.messages[...userIndex].filter { !$0.isError }.suffix(settings.maxHistoryMessages)
            .drop(while: { $0.role == .assistant })
        let image = recentImage?.userID == user.id ? recentImage?.attachment : nil
        if user.hasImageAttachment, image == nil {
            lastErrorMessage = "原图片没有保存，请重新附加图片后发送。"
            return
        }
        let messages = Array(history)
        let request = Reply(
            conversationID: conversation.id, userID: user.id, replacementID: replacementID, model: settings.model,
            estimatedInputTokens: AIUsageStore.estimateInputTokens(messages: messages, hasImage: image != nil)
        )
        reply = request
        streamingContent = ""
        isStreaming = true
        lastErrorMessage = nil

        let token = request.token
        let onDelta: @Sendable (String) async -> Void = { [weak self] text in
            await self?.receive(text, token: token)
        }
        streamTask = Task { [weak self, client] in
            do {
                try await client.streamChat(configuration: settings, apiKey: key, messages: messages,
                                            image: image, onDelta: onDelta)
                self?.finishReply(token: token, error: nil)
            } catch {
                self?.finishReply(token: token, error: error)
            }
        }
    }

    private func receive(_ text: String, token: UUID) {
        guard reply?.token == token else { return }
        streamingContent += text
    }

    private func finishReply(token: UUID, error: Error?) {
        guard let reply, reply.token == token else { return }
        let content = streamingContent
        self.reply = nil
        streamTask = nil
        isStreaming = false
        streamingContent = ""
        lastErrorMessage = error?.localizedDescription
        guard !content.isEmpty else { return }
        usageSummary = usageStore.record(
            inputTokens: reply.estimatedInputTokens,
            outputTokens: AIUsageStore.estimateTokens(for: content)
        )

        guard let index = conversations.firstIndex(where: { $0.id == reply.conversationID }),
              let userIndex = conversations[index].messages.firstIndex(where: { $0.id == reply.userID }) else { return }

        let message = AIMessage(id: reply.replacementID ?? UUID(), role: .assistant, content: content, modelName: reply.model)
        if let replacement = reply.replacementID,
           let position = conversations[index].messages.firstIndex(where: { $0.id == replacement }) {
            conversations[index].messages[position] = message
        } else {
            conversations[index].messages.insert(message, at: userIndex + 1)
        }
        conversations[index].updatedAt = Date()
        didChangeConversations()
    }

    private func didChangeConversations() {
        conversations.sort { $0.updatedAt > $1.updatedAt }
        hasUnsavedConversations = !isReadOnlyDocument
        persistConversations()
    }

    private func persistConversations() {
        guard let notebookID, !isReadOnlyDocument, hasUnsavedConversations else { return }
        do {
            try conversationStore.save(conversations, notebookID: notebookID, isReadOnlyDocument: isReadOnlyDocument)
            hasUnsavedConversations = false
        } catch {
            lastErrorMessage = "无法保存 AI 对话：\(error.localizedDescription)"
        }
    }

    private static func pageQuote(_ page: AIPageContextSnapshot?) -> AIQuoteContext? {
        guard let page else { return nil }
        let text = page.extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return AIQuoteContext(text: text, notebookName: page.notebookName, pageNumber: page.pageNumber, sourceKind: .currentPage)
    }

    private static func pageImage(_ page: AIPageContextSnapshot?) -> AIImageAttachment? {
        guard let page, let data = page.screenshotJPEGData, !data.isEmpty else { return nil }
        return AIImageAttachment(jpegData: data, label: "第 \(page.pageNumber) 页截图", pageNumber: page.pageNumber)
    }

    private static func title(for message: AIMessage) -> String {
        let sample = message.quote?.text ?? message.content
        let line = sample.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if line.isEmpty { return message.hasImageAttachment ? "图片提问" : "新对话" }
        return line.count > 24 ? String(line.prefix(23)) + "…" : line
    }

    private static func structuredFlashcard(_ text: String) -> AIFlashcardDraft? {
        let pattern = #"(?im)^[ \t]*(?:[-*][ \t]+)?(?:\*\*)?(Q|A|问题|答案)[ \t]*(?:\*\*)?[:：](?:\*\*)?[ \t]*"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let source = text as NSString
        let markers = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard let questionIndex = markers.firstIndex(where: {
            ["q", "问题"].contains(source.substring(with: $0.range(at: 1)).lowercased())
        }), questionIndex + 1 < markers.count else { return nil }
        let q = markers[questionIndex]
        let a = markers[questionIndex + 1]
        guard ["a", "答案"].contains(source.substring(with: a.range(at: 1)).lowercased()) else { return nil }
        let end = questionIndex + 2 < markers.count ? markers[questionIndex + 2].range.location : source.length
        let question = source.substring(with: NSRange(location: NSMaxRange(q.range), length: a.range.location - NSMaxRange(q.range)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let answer = source.substring(with: NSRange(location: NSMaxRange(a.range), length: end - NSMaxRange(a.range)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !answer.isEmpty else { return nil }
        return AIFlashcardDraft(question: question, answer: answer)
    }
}
