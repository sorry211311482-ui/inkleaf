import Combine
import Foundation
import Observation
import UIKit

/// 保留 Combine 的 $ 属性，在子类的访问器中同时接入 SwiftUI Observation。
/// 仅使用 @ObservationIgnored @Published 会让直接读取页边状态的视图漏掉流式更新。
@MainActor
class AIChatPublishedState {
    @Published fileprivate(set) var highlightedMessageID: UUID?
    @Published fileprivate(set) var activeMarginSession: AIMarginLiveSession?
}

@Observable @MainActor
final class AIChatController: AIChatPublishedState, AIChatSessionProviding {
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
    override fileprivate(set) var highlightedMessageID: UUID? {
        get {
            access(keyPath: \.highlightedMessageID)
            return super.highlightedMessageID
        }
        set { withMutation(keyPath: \.highlightedMessageID) { super.highlightedMessageID = newValue } }
    }
    override fileprivate(set) var activeMarginSession: AIMarginLiveSession? {
        get {
            access(keyPath: \.activeMarginSession)
            return super.activeMarginSession
        }
        set { withMutation(keyPath: \.activeMarginSession) { super.activeMarginSession = newValue } }
    }
    @ObservationIgnored private var marginTask: Task<Void, Never>?
    @ObservationIgnored private var clearHighlightTask: Task<Void, Never>?
    private(set) var isStreaming = false
    private(set) var streamingContent = ""
    private(set) var lastErrorMessage: String? {
        didSet { canRetryLastMessage = false }
    }
    private(set) var canRetryLastMessage = false
    var draftInput = ""
    var pendingQuote: AIQuoteContext?
    var pendingImage: AIImageAttachment?
    private(set) var isTestingConnection = false
    private(set) var lastConnectionTest: AIConnectionTestResult?
    private(set) var isFetchingModels = false
    private var fetchedModelsByProvider: [AIProviderPreset: [String]] = [:]
    private(set) var usageSummary: AIUsageSummary
    private var credentialRevision = 0
    private(set) var lastPageActionFailure: AIPageActionRetryContext?
    private(set) var preparingPageAction: AIQuickAction?
    private var pendingAttachment: PendingAttachment?

    var pendingPageAttachmentConfirmation: AIPageAttachmentConfirmation? { pendingAttachment?.preview }
    var modelVisionCapability: AIModelVisionCapability {
        AIConfigurationStore.visionCapability(for: configuration.model, provider: configuration.provider)
    }

    @ObservationIgnored private var pageCallbacks: AINotebookActionCallbacks?
    @ObservationIgnored private var extractionTask: Task<Void, Never>?

    private struct PageAction {
        let action: AIQuickAction
        let pageID: UUID
        let pageNumber: Int
        let withImage: Bool

        func failure(_ reason: AIPageActionFailureReason) -> AIPageActionRetryContext {
            AIPageActionRetryContext(action: action, originPageID: pageID, originPageNumber: pageNumber,
                                     usedImageAttachment: withImage, failureReason: reason)
        }
    }

    private struct PendingAttachment {
        let preview: AIPageAttachmentConfirmation
        let operation: PageAction
        let quote: AIQuoteContext?
        let destination: AIConfiguration
        let draftImageID: UUID?
    }

    private let keychain: any AIKeychainStoring
    private let configurationStore: AIConfigurationStore
    private let client: AIStreamingClient
    private let conversationStore: AIConversationStore
    private let usageStore: AIUsageStore
    private let localGeminiAPIKeyProvider: @Sendable () -> String?
    @ObservationIgnored private(set) var notebookID: UUID?
    @ObservationIgnored private var isReadOnlyDocument = false
    @ObservationIgnored private var hasUnsavedConversations = false
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var reply: Reply?
    // 仅保留普通对话图片用于会话内重试。页面截图不得缓存或持久化。
    @ObservationIgnored private var recentImage: (userID: UUID, attachment: AIImageAttachment)?

    private struct Reply {
        let token = UUID()
        let conversationID: UUID
        let userID: UUID
        let replacementID: UUID?
        let model: String
        let estimatedInputTokens: Int
        let pageAction: PageAction?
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
        dismissActiveMarginSession()
        stopStreaming()
        persistConversations()
        let saveError = hasUnsavedConversations && !self.isReadOnlyDocument ? lastErrorMessage : nil

        if notebookID != id { pageCallbacks = nil }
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

    func focusMessage(conversationID: UUID?, messageID: UUID) {
        // 旧批注可能仅有消息 ID。先验证目标，避免失效引用打断当前输入或流式生成。
        guard let target = conversations.first(where: { conversation in
            (conversationID == nil || conversation.id == conversationID)
                && conversation.messages.contains { $0.id == messageID }
        }) else { return }
        selectConversation(target.id)
        clearHighlightTask?.cancel()
        highlightedMessageID = messageID
        clearHighlightTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            self?.clearHighlight()
        }
    }

    private func clearHighlight() {
        clearHighlightTask?.cancel()
        clearHighlightTask = nil
        guard highlightedMessageID != nil else { return }
        highlightedMessageID = nil
    }

    func deleteConversation(_ id: UUID) {
        guard conversations.contains(where: { $0.id == id }) else { return }
        if activeMarginSession?.conversationID == id { dismissActiveMarginSession() }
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
        if let image {
            guard modelVisionCapability.allowsImageInput else {
                lastErrorMessage = "当前模型未确认支持图片，请切换模型或移除图片。"
                return
            }
            if let id = image.pageID, let number = image.pageNumber {
                guard UIImage(data: image.jpegData) != nil else {
                    lastErrorMessage = "截图无法预览，请重新捕获。"
                    return
                }
                // 用户从输入框手动附带的截图也必须预览。它与整页快捷操作互相隔离。
                let operation = PageAction(action: .ask, pageID: id, pageNumber: number, withImage: true)
                presentAttachment(operation, data: image.jpegData, name: image.notebookName ?? "",
                                  annotations: image.mayContainAnnotations, quote: quote, draftImageID: image.id)
                return
            }
        }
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
            send(selectionPrompt(for: action), quote: quote)
        case .summarizePage, .translatePage, .generateFlashcard:
            if let pageContext {
                // 兼容显式传入的快照。存在截图只表示请求预览，不能据此直接发送。
                let operation = PageAction(action: action, pageID: pageContext.pageID,
                                           pageNumber: pageContext.pageNumber, withImage: pageContext.screenshotJPEGData != nil)
                consume(.init(snapshot: pageContext, hasUsableBodyText: Self.pageQuote(pageContext) != nil,
                              usedPDFOCR: false, includesTextBoxes: false, includesHandwriting: false, failure: nil),
                        for: operation)
            } else {
                requestPageAction(action, withImage: false)
            }
        case .ask:
            break
        }
    }

    // MARK: - 划词就地问答

    private func selectionPrompt(for action: AIQuickAction) -> String {
        if action == .ask { return "请用\(configuration.targetLanguage)解答引用内容中的问题，并简要说明理由。" }
        let template = action == .translate ? configuration.translationPrompt : configuration.explainPrompt
        return template.replacingOccurrences(of: "{targetLanguage}", with: configuration.targetLanguage)
    }

    func startInlineMarginAction(_ action: AIQuickAction, quote: AIQuoteContext, customPrompt: String? = nil) {
        guard notebookID != nil, [.translate, .explain, .ask].contains(action) else { return }
        var quote = quote
        // 旧版划词回调仅有文字，只有编辑器能确定当前页时才可回退为该页的锚点。
        if quote.anchor == nil, let pageID = pageCallbacks?.currentPageIDProvider() {
            quote.anchor = AIQuotedSelectionAnchor(pageID: pageID, linePDFRects: [])
        }
        guard let anchor = quote.anchor else { return }
        cancelMarginRequest()
        let custom = customPrompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prompt = custom.isEmpty ? selectionPrompt(for: action) : custom
        var user = AIMessage(role: .user, content: prompt, quote: quote)
        let title = custom.isEmpty ? "\(action.title)：\(Self.title(for: user))" : custom
        user.marginQuestion = .init(action: action, title: title)
        // 正在生成或等待重试的侧栏问答保留其原有上下文，页边请求不占用其输入框和流。
        let conversation = isStreaming || canRetryLastMessage ? nil : activeConversation
        let sessionID = UUID()
        let empty = quote.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        activeMarginSession = AIMarginLiveSession(
            id: sessionID, pageID: anchor.pageID, action: action, questionTitle: title,
            quotedText: quote.text, anchor: anchor, isStreaming: !empty,
            errorMessage: empty ? "未读取到选中的文字，请重新划词。" : nil, conversationID: conversation?.id
        )
        guard !empty else { return }
        let settings = configuration
        let previousID = conversation?.messages.last?.id
        let messages = chatHistory((conversation?.messages ?? []) + [user])
        let tokens = AIUsageStore.estimateInputTokens(messages: messages, hasImage: false)
        marginTask = streamChat(settings: settings, messages: messages, image: nil) { [weak self] delta in
            await self?.receiveMarginDelta(delta, sessionID: sessionID)
        } onFinish: { [weak self] error in
            self?.finishMarginReply(sessionID: sessionID, user: user, previousID: previousID,
                                    model: settings.model, inputTokens: tokens, error: error)
        }
    }

    private func receiveMarginDelta(_ text: String, sessionID: UUID) {
        guard activeMarginSession?.id == sessionID, activeMarginSession?.isStreaming == true else { return }
        activeMarginSession?.contentMarkdown += text
    }

    private func finishMarginReply(sessionID: UUID, user: AIMessage, previousID: UUID?,
                                   model: String, inputTokens: Int, error: Error?) {
        guard var session = activeMarginSession, session.id == sessionID else { return }
        marginTask = nil
        session.isStreaming = false
        if error != nil || session.contentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            session.errorMessage = error?.localizedDescription ?? AIError.decodingFailed("模型没有返回文本。").localizedDescription
            activeMarginSession = session
            return
        }
        // 仅在成功后成对提交，避免取消、失败或迟到的回调给侧栏留下孤立提问。
        let answer = AIMessage(role: .assistant, content: session.contentMarkdown, modelName: model)
        if let index = conversations.firstIndex(where: { $0.id == session.conversationID }),
           conversations[index].messages.last?.id == previousID {
            if conversations[index].messages.isEmpty { conversations[index].title = Self.title(for: user) }
            conversations[index].messages += [user, answer]
            conversations[index].updatedAt = Date()
        } else {
            // 等待期间侧栏可能已开始另一轮对话，不能插入到用户问题和回复之间。
            let conversation = AIConversation(title: Self.title(for: user), messages: [user, answer])
            conversations.insert(conversation, at: 0)
            session.conversationID = conversation.id
            if activeConversationID == nil { activeConversationID = conversation.id }
        }
        session.assistantMessageID = answer.id
        session.modelName = model
        recordUsage(inputTokens: inputTokens, content: session.contentMarkdown)
        session.errorMessage = didChangeConversations(reportToSidebar: false)
        activeMarginSession = session
    }

    func openSavedMarginNote(_ note: AIMarginNote, on pageID: UUID) {
        // Legacy single-panel callers still read activeMarginSession after opening a note.
        guard activeMarginSession?.isStreaming != true else { return }
        activeMarginSession = savedMarginSnapshot(note, on: pageID)
    }

    /// A display-only snapshot. Opening or editing a saved card never owns the request slot.
    func savedMarginSnapshot(_ note: AIMarginNote, on pageID: UUID) -> AIMarginLiveSession {
        let user = note.assistantMessageID.flatMap { precedingUser(forAssistantMessageID: $0) }
        let source = user?.quote?.anchor
        let anchor = AIQuotedSelectionAnchor(
            pageID: pageID, pdfAssetID: source?.pdfAssetID, pdfPageIndex: source?.pdfPageIndex,
            linePDFRects: note.linePDFRects, textSource: note.textSource,
            normalizedFallbackRect: note.normalizedFallbackRect
        )
        let question: AIMessage.MarginQuestion
        if let original = user?.marginQuestion {
            question = original
        } else if let user, let action = [AIQuickAction.translate, .explain, .ask].first(where: {
            selectionPrompt(for: $0) == user.content
        }) {
            question = .init(action: action, title: "\(action.title)：\(Self.title(for: user))")
        } else {
            question = .init(action: .ask, title: user?.content ?? String(note.quotedText.prefix(24)))
        }
        return AIMarginLiveSession(
            id: note.id, pageID: pageID, action: question.action, questionTitle: question.title, quotedText: note.quotedText,
            anchor: anchor, contentMarkdown: note.contentMarkdown, isSavedAsNote: true, savedNoteID: note.id,
            conversationID: note.conversationID, assistantMessageID: note.assistantMessageID, modelName: note.modelName
        )
    }

    func markActiveMarginSessionSaved(noteID: UUID?) {
        guard var session = activeMarginSession, !session.isStreaming, session.errorMessage == nil else { return }
        session.savedNoteID = noteID
        session.isSavedAsNote = noteID != nil
        activeMarginSession = session
    }

    func dismissActiveMarginSession() {
        cancelMarginRequest()
        activeMarginSession = nil
    }

    private func cancelMarginRequest() {
        marginTask?.cancel()
        marginTask = nil
    }

    // MARK: - 整页快捷操作

    func bindPageActions(_ callbacks: AINotebookActionCallbacks) {
        pageCallbacks = callbacks
    }

    func unbindPageActions(notebookID: UUID) {
        guard self.notebookID == notebookID else { return }
        pageCallbacks = nil
        cancelPagePreparation()
    }

    func cancelPagePreparation() {
        extractionTask?.cancel()
        extractionTask = nil
        preparingPageAction = nil
        pendingAttachment = nil
    }

    func requestPageQuickActionWithAttachment(_ action: AIQuickAction) {
        requestPageAction(action, withImage: true)
    }

    private func requestPageAction(_ action: AIQuickAction, withImage: Bool) {
        guard canSend, [.summarizePage, .translatePage, .generateFlashcard].contains(action) else { return }
        clearError()
        guard let callbacks = pageCallbacks, let pageID = callbacks.currentPageIDProvider() else {
            lastErrorMessage = "无法读取当前页，请重新打开笔记。"
            return
        }
        let pageNumber = callbacks.currentPageNumberProvider() ?? 1
        let destination = configuration
        let capture = withImage && modelVisionCapability.allowsImageInput
        preparingPageAction = action
        extractionTask = Task { @MainActor [weak self] in
            guard !Task.isCancelled else { return }
            let material = await callbacks.onRequestPageMaterial(capture)
            guard !Task.isCancelled, let self else { return }
            self.preparingPageAction = nil
            self.extractionTask = nil
            let number = material.snapshot.flatMap { $0.pageID == pageID ? $0.pageNumber : nil } ?? pageNumber
            let operation = PageAction(action: action, pageID: pageID, pageNumber: number, withImage: withImage)
            guard callbacks.currentPageIDProvider() == pageID, self.configuration == destination else {
                self.lastPageActionFailure = operation.failure(.pageUnreadable(detail: "页面或接收服务已改变，请核对后重试。"))
                return
            }
            self.consume(material, for: operation)
        }
    }

    private func consume(_ result: AIPageMaterialExtractionResult, for operation: PageAction) {
        clearError()
        guard let page = result.snapshot, page.pageID == operation.pageID,
              pageCallbacks == nil || pageCallbacks?.currentPageIDProvider() == operation.pageID else {
            lastPageActionFailure = operation.failure(result.failure ?? .pageUnreadable(detail: "页面不可用，请返回原页重试。"))
            return
        }
        let quote = result.hasUsableBodyText ? Self.pageQuote(page) : nil
        if operation.withImage, !modelVisionCapability.allowsImageInput {
            failUnsupportedImage(operation, hasText: quote != nil)
        } else if let failure = result.failure {
            lastPageActionFailure = operation.failure(failure)
        } else if operation.withImage {
            guard let jpeg = page.screenshotJPEGData, UIImage(data: jpeg) != nil else {
                lastPageActionFailure = operation.failure(.screenshotFailed(detail: "无法预览本页截图，请重新捕获。"))
                return
            }
            presentAttachment(operation, data: jpeg, name: page.notebookName,
                              annotations: page.mayContainAnnotations || result.includesTextBoxes || result.includesHandwriting,
                              quote: quote)
        } else if let quote {
            sendPageAction(operation, quote: quote, image: nil)
        } else {
            lastPageActionFailure = operation.failure(.noUsableBodyText(pageNumber: page.pageNumber))
        }
    }

    private func failUnsupportedImage(_ operation: PageAction, hasText: Bool) {
        lastPageActionFailure = operation.failure(.modelUnsupportedImage(
            model: configuration.model, provider: configuration.provider, hasTextFallback: hasText
        ))
    }

    private func presentAttachment(
        _ operation: PageAction, data: Data, name: String, annotations: Bool,
        quote: AIQuoteContext?, draftImageID: UUID? = nil
    ) {
        let provider = configuration.provider
        let host = AIConfigurationStore.normalizedBaseURL(configuration.baseURL)?.host
        let title = configuration.baseURL == provider.defaultBaseURL ? provider.title
            : "\(provider.title) · \(host ?? "无效地址")"
        let preview = AIPageAttachmentConfirmation(
            id: UUID(), action: operation.action, pageID: operation.pageID, pageNumber: operation.pageNumber,
            notebookName: name, screenshotJPEGData: data, mayContainAnnotations: annotations,
            providerTitle: title, modelName: configuration.model, hasTextFallback: quote != nil && draftImageID == nil
        )
        pendingAttachment = PendingAttachment(preview: preview, operation: operation, quote: quote,
                                              destination: configuration, draftImageID: draftImageID)
    }

    func confirmPendingPageAttachment() {
        guard let pending = pendingAttachment else { return }
        pendingAttachment = nil
        guard canSend else { return }
        let operation = pending.operation
        if let draftID = pending.draftImageID {
            guard configuration == pending.destination, modelVisionCapability.allowsImageInput,
                  let image = pendingImage, image.id == draftID, image.jpegData == pending.preview.screenshotJPEGData else {
                lastErrorMessage = "接收服务或截图已改变，请重新预览。"
                return
            }
            let input = draftInput.trimmingCharacters(in: .whitespacesAndNewlines)
            resetComposer()
            send(input.isEmpty ? "请分析这张图片。" : input, quote: pending.quote, image: image)
            return
        }
        guard modelVisionCapability.allowsImageInput else {
            failUnsupportedImage(operation, hasText: pending.quote != nil)
            return
        }
        guard configuration == pending.destination else {
            lastPageActionFailure = operation.failure(.screenshotFailed(detail: "接收服务或模型已改变，请重新预览。"))
            return
        }
        let image = AIImageAttachment(jpegData: pending.preview.screenshotJPEGData,
                                      label: "第 \(operation.pageNumber) 页截图", pageNumber: operation.pageNumber,
                                      pageID: operation.pageID)
        sendPageAction(operation, quote: pending.quote, image: image)
    }

    func cancelPendingPageAttachment() {
        pendingAttachment = nil
    }

    func fallbackPendingPageActionToTextOnly() {
        if let pending = pendingAttachment {
            guard pending.preview.hasTextFallback, let quote = pending.quote else { return }
            pendingAttachment = nil
            guard pending.destination == configuration else {
                lastPageActionFailure = pending.operation.failure(.screenshotFailed(detail: "接收服务已改变，请重新核对。"))
                return
            }
            let preview = pending.preview
            sendPageAction(PageAction(action: preview.action, pageID: preview.pageID,
                                      pageNumber: preview.pageNumber, withImage: false), quote: quote, image: nil)
        } else if let last = lastPageActionFailure, let callbacks = pageCallbacks {
            guard callbacks.currentPageIDProvider() == last.originPageID else {
                callbacks.onJumpToPage(last.originPageID)
                return
            }
            requestPageAction(last.action, withImage: false)
        }
    }

    func retryPageQuickAction(currentPageID: UUID?, onNeedJumpToOrigin: (UUID) -> Void) {
        guard let last = lastPageActionFailure else { return }
        guard currentPageID == last.originPageID, pageCallbacks?.currentPageIDProvider() == last.originPageID else {
            onNeedJumpToOrigin(last.originPageID)
            return
        }
        requestPageAction(last.action, withImage: last.usedImageAttachment)
    }

    private func sendPageAction(_ operation: PageAction, quote: AIQuoteContext?, image: AIImageAttachment?) {
        guard canSend, quote != nil || image != nil else { return }
        guard pageCallbacks == nil || pageCallbacks?.currentPageIDProvider() == operation.pageID else {
            lastPageActionFailure = operation.failure(.pageUnreadable(detail: "当前页面已改变，请返回原页重试。"))
            return
        }
        let prompt: String
        switch operation.action {
        case .summarizePage:
            prompt = "请用简体中文概括本页的核心观点、关键概念和结论，必要时分点。不要补写原文没有的信息。"
        case .translatePage:
            prompt = "请将本页内容翻译为\(configuration.targetLanguage)，保留原文的段落结构、专业术语和公式。"
        case .generateFlashcard:
            prompt = "请仅根据本页材料生成一张精炼的复习闪卡，只输出两行：\nQ: 一个明确的复习问题\nA: 准确简洁的答案"
        default: return
        }
        send(prompt, quote: quote, image: image, pageAction: operation)
    }

    func stopStreaming() {
        guard let reply else { return }
        streamTask?.cancel()
        finishReply(token: reply.token, error: nil)
    }

    func retryLastMessage() {
        if lastPageActionFailure != nil {
            retryPageQuickAction(currentPageID: pageCallbacks?.currentPageIDProvider()) { pageCallbacks?.onJumpToPage($0) }
            return
        }
        // 本地取页或设置错误没有可重放的网络请求，不能回退到上一条聊天记录。
        guard preparingPageAction == nil, pendingAttachment == nil,
              lastErrorMessage == nil || canRetryLastMessage else { return }
        stopStreaming()
        guard let current = activeConversation,
              let userIndex = current.messages.lastIndex(where: { $0.role == .user }) else { return }
        let replacement = current.messages.dropFirst(userIndex + 1).first { $0.role == .assistant }
        startReply(in: current, userIndex: userIndex, replacementID: replacement?.id)
    }

    func regenerateMessage(_ messageID: UUID) {
        guard preparingPageAction == nil, pendingAttachment == nil, let current = activeConversation,
              current.messages.contains(where: { $0.id == messageID && $0.role == .assistant }) else { return }
        stopStreaming()
        guard let conversation = activeConversation,
              let index = conversation.messages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }),
              let userIndex = conversation.messages[..<index].lastIndex(where: { $0.role == .user }) else { return }
        startReply(in: conversation, userIndex: userIndex, replacementID: messageID)
    }

    func clearError() {
        lastErrorMessage = nil
        lastPageActionFailure = nil
    }

    private func precedingUser(forAssistantMessageID messageID: UUID) -> AIMessage? {
        for conversation in conversations {
            let messages = conversation.messages
            guard let index = messages.firstIndex(where: { $0.id == messageID && $0.role == .assistant }) else {
                continue
            }
            // 最近一轮没有引用时即返回 nil，不能沿用更早轮次的选区。
            return messages[..<index].last { $0.role == .user }
        }
        return nil
    }

    func sourceQuote(forAssistantMessageID messageID: UUID) -> AIQuoteContext? {
        precedingUser(forAssistantMessageID: messageID)?.quote
    }

    func buildFlashcardDraft(from assistantMessage: AIMessage) -> AIFlashcardDraft {
        if let draft = Self.structuredFlashcard(assistantMessage.content) { return draft }
        let preceding = precedingUser(forAssistantMessageID: assistantMessage.id)
        let question = (preceding?.quote?.text ?? preceding?.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return AIFlashcardDraft(question: question.isEmpty ? "复习要点" : question,
                                answer: assistantMessage.content.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private var canSend: Bool {
        notebookID != nil && !isStreaming && preparingPageAction == nil && pendingAttachment == nil
    }

    private func resetComposer() {
        clearHighlight()
        cancelPagePreparation()
        lastPageActionFailure = nil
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

    private func send(_ text: String, quote: AIQuoteContext? = nil, image: AIImageAttachment? = nil,
                      pageAction: PageAction? = nil) {
        let id = activeConversationID ?? appendConversation()
        guard let index = conversations.firstIndex(where: { $0.id == id }) else { return }
        let message = AIMessage(role: .user, content: text, quote: quote, hasImageAttachment: image != nil)
        // 本页截图只在本次已确认的请求中使用，不能通过重新生成绕过确认。
        if let image, image.pageID == nil { recentImage = (message.id, image) }
        if !conversations[index].messages.contains(where: { $0.role == .user }) {
            conversations[index].title = Self.title(for: message)
        }
        conversations[index].messages.append(message)
        conversations[index].updatedAt = Date()
        let conversation = conversations[index]
        didChangeConversations()
        startReply(in: conversation, userIndex: conversation.messages.count - 1, replacementID: nil,
                   outgoingImage: image, pageAction: pageAction)
    }

    private func startReply(in conversation: AIConversation, userIndex: Int, replacementID: UUID?,
                            outgoingImage: AIImageAttachment? = nil, pageAction: PageAction? = nil) {
        let settings = configuration
        let user = conversation.messages[userIndex]
        let image = outgoingImage ?? (recentImage?.userID == user.id ? recentImage?.attachment : nil)
        if image != nil, !modelVisionCapability.allowsImageInput {
            lastErrorMessage = "当前模型未确认支持图片，请切换模型后重试。"
            return
        }
        if user.hasImageAttachment, image == nil {
            lastErrorMessage = "原图片没有保存，请重新附加图片后发送。"
            return
        }
        lastPageActionFailure = nil
        let messages: [AIMessage]
        if pageAction != nil {
            messages = [user]
        } else {
            messages = chatHistory(conversation.messages[...userIndex])
        }
        let request = Reply(
            conversationID: conversation.id, userID: user.id, replacementID: replacementID, model: settings.model,
            estimatedInputTokens: AIUsageStore.estimateInputTokens(messages: messages, hasImage: image != nil),
            pageAction: pageAction
        )
        reply = request
        streamingContent = ""
        isStreaming = true
        lastErrorMessage = nil

        let token = request.token
        streamTask = streamChat(settings: settings, messages: messages, image: image) { [weak self] text in
            await self?.receive(text, token: token)
        } onFinish: { [weak self] error in
            self?.finishReply(token: token, error: error)
        }
    }

    private func chatHistory(_ messages: some Sequence<AIMessage>) -> [AIMessage] {
        Array(messages.filter { !$0.isError }
            .suffix(configuration.maxHistoryMessages).drop(while: { $0.role == .assistant }))
    }

    private func streamChat(
        settings: AIConfiguration, messages: [AIMessage], image: AIImageAttachment?,
        onDelta: @escaping @Sendable (String) async -> Void,
        onFinish: @escaping @MainActor (Error?) -> Void
    ) -> Task<Void, Never> {
        let key = apiKey(for: settings.provider)
        return Task { [client] in
            guard !Task.isCancelled else { return }
            do {
                try await client.streamChat(configuration: settings, apiKey: key, messages: messages,
                                            image: image, onDelta: onDelta)
                onFinish(nil)
            } catch {
                onFinish(error)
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
        if let operation = reply.pageAction, let error {
            let reason = (error as? AIError) ?? .networkUnavailable(error.localizedDescription)
            lastPageActionFailure = operation.failure(.requestFailed(reason))
        } else {
            lastErrorMessage = error?.localizedDescription
            canRetryLastMessage = error != nil
        }
        guard !content.isEmpty else { return }
        recordUsage(inputTokens: reply.estimatedInputTokens, content: content)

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

    private func recordUsage(inputTokens: Int, content: String) {
        usageSummary = usageStore.record(
            inputTokens: inputTokens, outputTokens: AIUsageStore.estimateTokens(for: content)
        )
    }

    @discardableResult
    private func didChangeConversations(reportToSidebar: Bool = true) -> String? {
        conversations.sort { $0.updatedAt > $1.updatedAt }
        hasUnsavedConversations = !isReadOnlyDocument
        return persistConversations(reportToSidebar: reportToSidebar)
    }

    @discardableResult
    private func persistConversations(reportToSidebar: Bool = true) -> String? {
        guard let notebookID, !isReadOnlyDocument, hasUnsavedConversations else { return nil }
        do {
            try conversationStore.save(conversations, notebookID: notebookID, isReadOnlyDocument: isReadOnlyDocument)
            hasUnsavedConversations = false
            return nil
        } catch {
            let message = "无法保存 AI 对话：\(error.localizedDescription)"
            if reportToSidebar { lastErrorMessage = message }
            return message
        }
    }

    private static func pageQuote(_ page: AIPageContextSnapshot?) -> AIQuoteContext? {
        guard let page else { return nil }
        let text = page.extractedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return AIQuoteContext(text: text, notebookName: page.notebookName, pageNumber: page.pageNumber, sourceKind: .currentPage)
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
