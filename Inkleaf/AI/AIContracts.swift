import Foundation
import SwiftUI

// MARK: - API 协议与预设服务商

/// 模型接口协议类型。
enum AIAPIFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    /// OpenAI Chat Completions 兼容协议（覆盖 OpenRouter / OpenAI / DeepSeek / Gemini OpenAI 兼容 / Ollama）。
    case openAICompatible
    /// Anthropic Messages API 协议（/v1/messages）。
    case anthropic

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openAICompatible: return "OpenAI 兼容协议"
        case .anthropic: return "Anthropic Messages"
        }
    }
}

/// 预设大模型服务商；默认优先内置 Google Gemini（支持官方免费额度），同时兼容一站式与自建渠道。
enum AIProviderPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case gemini
    case openRouter
    case deepSeek
    case openAI
    case anthropic
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .gemini: return "Google Gemini"
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic Claude"
        case .custom: return "自定义 / Ollama"
        }
    }

    var shortTitle: String {
        switch self {
        case .openRouter: return "OpenRouter"
        case .deepSeek: return "DeepSeek"
        case .gemini: return "Gemini"
        case .openAI: return "OpenAI"
        case .anthropic: return "Claude"
        case .custom: return "自定义"
        }
    }

    var systemImage: String {
        switch self {
        case .openRouter: return "globe.americas.fill"
        case .deepSeek: return "sparkles"
        case .gemini: return "wand.and.stars"
        case .openAI: return "brain.head.profile"
        case .anthropic: return "text.bubble.fill"
        case .custom: return "server.rack"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .openRouter: return "https://openrouter.ai/api/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openAI: return "https://api.openai.com/v1"
        case .anthropic: return "https://api.anthropic.com/v1"
        case .custom: return "http://localhost:11434/v1"
        }
    }

    var defaultModel: String {
        recommendedModels[0]
    }

    var apiFormat: AIAPIFormat {
        switch self {
        case .anthropic: return .anthropic
        case .openRouter, .deepSeek, .gemini, .openAI, .custom: return .openAICompatible
        }
    }

    var requiresAPIKey: Bool {
        self != .custom
    }

    var recommendedModels: [String] {
        switch self {
        case .openRouter:
            return [
                "google/gemini-4-neon",
                "openai/gpt-6.2-astra",
                "anthropic/claude-opus-5.5",
                "deepseek/deepseek-v4-flash",
                "google/gemini-3.8-flash",
                "openai/gpt-6-luna"
            ]
        case .deepSeek:
            return [
                "deepseek-flash",
                "deepseek-v4-pro"
            ]
        case .gemini:
            return [
                "gemini-4-hydrogen",
                "gemini-4-neon",
                "gemini-4-carbon",
                "gemini-3.8-flash"
            ]
        case .openAI:
            return [
                "gpt-6.2-sol",
                "gpt-6.2-astra",
                "gpt-6.1-terra",
                "gpt-5.5"
            ]
        case .anthropic:
            return [
                "claude-sonnet-5-5",
                "claude-opus-5-5",
                "claude-fable-5-2",
                "claude-haiku-5-5"
            ]
        case .custom:
            return [
                "qwen3:8b",
                "deepseek-r1:8b",
                "llama3.3"
            ]
        }
    }

    var subtitle: String {
        switch self {
        case .openRouter: return "一个 Key 通吃 GPT / Claude / Gemini / DeepSeek"
        case .deepSeek: return "高性价比中文翻译与长文推导"
        case .gemini: return "多模态识图强、速度快，含官方免费额度"
        case .openAI: return "GPT 官方接口，兼容视觉与推理模型"
        case .anthropic: return "Claude 官方 Messages API，精读长文出色"
        case .custom: return "兼容任意 OpenAI 协议中转或本地 Ollama"
        }
    }

    /// 官方 API Key 获取页面地址（用于设置页直达引导）。
    var apiKeyURL: URL? {
        switch self {
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .openRouter: return URL(string: "https://openrouter.ai/keys")
        case .deepSeek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .openAI: return URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: return URL(string: "https://console.anthropic.com/settings/keys")
        case .custom: return nil
        }
    }

    /// API Key 获取门户展示名称。
    var apiKeyPortalTitle: String {
        switch self {
        case .gemini: return "Google AI Studio"
        case .openRouter: return "OpenRouter Keys"
        case .deepSeek: return "DeepSeek 开放平台"
        case .openAI: return "OpenAI API Keys"
        case .anthropic: return "Anthropic Console"
        case .custom: return "自定义服务端"
        }
    }
}

/// 当前生效 API Key 的来源，供设置页区分钥匙串手填与本机编译注入配置。
enum AIAPIKeySource: String, Equatable, Sendable {
    case none
    case keychain
    case localBuildConfig
}

/// 本机估算的 AI 调用次数与 Token 用量摘要（纯客户端统计，非服务商官方账单）。
struct AIUsageSummary: Codable, Equatable, Sendable {
    var requestsToday: Int
    var requestsThisWeek: Int
    var estimatedInputTokensWeek: Int
    var estimatedOutputTokensWeek: Int
    var lastUpdatedAt: Date?

    static let empty = AIUsageSummary(
        requestsToday: 0,
        requestsThisWeek: 0,
        estimatedInputTokensWeek: 0,
        estimatedOutputTokensWeek: 0,
        lastUpdatedAt: nil
    )

    var totalEstimatedTokensWeek: Int {
        estimatedInputTokensWeek + estimatedOutputTokensWeek
    }
}

// MARK: - AI 配置

/// 非敏感 AI 配置（API Key 仅保存在 Keychain，严禁写入此结构体）。
struct AIConfiguration: Codable, Equatable, Sendable {
    var provider: AIProviderPreset
    var baseURL: String
    var model: String
    var apiFormat: AIAPIFormat
    var targetLanguage: String
    var translationPrompt: String
    var explainPrompt: String
    var systemPrompt: String
    var temperature: Double
    var maxHistoryMessages: Int
    var customModels: [String]

    static let defaultTranslationPrompt =
        "请将以下内容翻译为自然流畅的{targetLanguage}，保留专业术语（关键术语可附原文括号说明），公式请用 LaTeX（$...$ 或 $$...$$）保持原意："

    static let defaultExplainPrompt =
        "请结合上下文用{targetLanguage}清晰解释这段内容的核心含义、专业概念与逻辑结构，必要时分点说明，公式用 LaTeX 表达："

    static let defaultSystemPrompt =
        "你是嵌入在 Inkleaf iPad 笔记与 PDF 阅读应用中的学术与学习助手。回答应结构清晰、简洁准确；翻译忠实流畅；数学公式统一使用 $...$（行内）与 $$...$$（块级）LaTeX 格式。"

    static let `default` = AIConfiguration(
        provider: .gemini,
        baseURL: AIProviderPreset.gemini.defaultBaseURL,
        model: AIProviderPreset.gemini.defaultModel,
        apiFormat: AIProviderPreset.gemini.apiFormat,
        targetLanguage: "简体中文",
        translationPrompt: defaultTranslationPrompt,
        explainPrompt: defaultExplainPrompt,
        systemPrompt: defaultSystemPrompt,
        temperature: 0.3,
        maxHistoryMessages: 16,
        customModels: []
    )

    /// 当前服务商可选模型列表（当前模型 + 在线拉取 + 推荐模型去重）。
    ///
    /// `customModels` 是历史遗留的跨服务商扁平数组，仅对自定义服务商生效，
    /// 避免切换内置服务商后残留其他服务商的裸模型（如 OpenRouter 下出现 `gemini-4-neon`）。
    func availableModels(including fetchedModels: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        var candidates = [model]
        if provider == .custom {
            candidates += customModels
        }
        candidates += fetchedModels
        candidates += provider.recommendedModels
        for item in candidates {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !seen.contains(trimmed) else { continue }
            if provider != .custom,
               !provider.recommendedModels.contains(trimmed),
               !AIConfigurationStore.modelBelongsToProvider(trimmed, provider: provider) {
                continue
            }
            seen.insert(trimmed)
            result.append(trimmed)
        }
        return result
    }

    /// 当前服务商可选模型列表（当前模型 + 自定义 + 推荐模型去重）。
    var availableModels: [String] {
        availableModels(including: [])
    }

    mutating func applyPreset(_ preset: AIProviderPreset) {
        provider = preset
        baseURL = preset.defaultBaseURL
        model = preset.defaultModel
        apiFormat = preset.apiFormat
        if preset != .custom {
            customModels.removeAll()
        }
    }
}

// MARK: - 快捷动作、上下文与会话模型

/// PDF 划词与页面快捷指令。
enum AIQuickAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case translate
    case explain
    case ask
    case summarizePage
    case translatePage
    case generateFlashcard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .translate: return "翻译"
        case .explain: return "解释"
        case .ask: return "问 AI"
        case .summarizePage: return "总结本页"
        case .translatePage: return "翻译本页"
        case .generateFlashcard: return "生成闪卡"
        }
    }

    var systemImage: String {
        switch self {
        case .translate: return "character.book.closed"
        case .explain: return "lightbulb"
        case .ask: return "bubble.left.and.text.bubble.right"
        case .summarizePage: return "doc.text.magnifyingglass"
        case .translatePage: return "globe"
        case .generateFlashcard: return "rectangle.stack.badge.plus"
        }
    }
}

/// 附着在用户输入上的引用上下文（PDF 划词、当前页文本等）。
struct AIQuoteContext: Codable, Equatable, Hashable, Sendable {
    enum SourceKind: String, Codable, Sendable {
        case pdfSelection
        case currentPage
        case handwriting
    }

    var text: String
    var notebookName: String
    var pageNumber: Int?
    var sourceKind: SourceKind
    var anchor: AIQuotedSelectionAnchor? = nil

    var compactPreview: String {
        let singleLine = text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if singleLine.count <= 96 { return singleLine }
        return String(singleLine.prefix(96)) + "…"
    }

    var sourceBadge: String {
        let pageLabel = pageNumber.map { "第 \($0) 页" } ?? ""
        switch sourceKind {
        case .pdfSelection:
            return pageLabel.isEmpty ? "PDF 选区" : "PDF 选区 · \(pageLabel)"
        case .currentPage:
            return pageLabel.isEmpty ? "当前页文本" : "当前页 · \(pageLabel)"
        case .handwriting:
            return pageLabel.isEmpty ? "手写内容" : "手写 · \(pageLabel)"
        }
    }
}

/// 待发送的多模态图片附件（不持久化原始大图，仅发送本轮请求）。
struct AIImageAttachment: Identifiable, Equatable, Sendable {
    let id: UUID
    let jpegData: Data
    let label: String
    let pageNumber: Int?

    let pageID: UUID?
    let notebookName: String?
    let mayContainAnnotations: Bool

    init(id: UUID = UUID(), jpegData: Data, label: String, pageNumber: Int? = nil,
         pageID: UUID? = nil, notebookName: String? = nil, mayContainAnnotations: Bool = false) {
        self.id = id
        self.jpegData = jpegData
        self.label = label
        self.pageNumber = pageNumber
        self.pageID = pageID
        self.notebookName = notebookName
        self.mayContainAnnotations = mayContainAnnotations
    }
}

enum AIMessageRole: String, Codable, Sendable {
    case user
    case assistant
    case system
}

/// 单条 AI 对话消息。
struct AIMessage: Identifiable, Codable, Equatable, Sendable {
    /// 只在页边提问的用户消息中保存。旧版会话没有此字段时仍可解码。
    struct MarginQuestion: Codable, Equatable, Sendable {
        let action: AIQuickAction
        let title: String
    }

    var id: UUID
    var role: AIMessageRole
    var content: String
    var quote: AIQuoteContext?
    var hasImageAttachment: Bool
    var createdAt: Date
    var modelName: String?
    var isError: Bool
    var marginQuestion: MarginQuestion?

    init(
        id: UUID = UUID(),
        role: AIMessageRole,
        content: String,
        quote: AIQuoteContext? = nil,
        hasImageAttachment: Bool = false,
        createdAt: Date = Date(),
        modelName: String? = nil,
        isError: Bool = false
    ) {
        self.id = id
        self.role = role
        self.content = content
        self.quote = quote
        self.hasImageAttachment = hasImageAttachment
        self.createdAt = createdAt
        self.modelName = modelName
        self.isError = isError
    }
}

/// 按笔记本保存的单个 AI 会话。
struct AIConversation: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var title: String
    var createdAt: Date
    var updatedAt: Date
    var messages: [AIMessage]

    init(
        id: UUID = UUID(),
        title: String = "新对话",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        messages: [AIMessage] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.messages = messages
    }
}

/// 编辑器提供的当前页文本与可选截图快照。
struct AIPageContextSnapshot: Equatable, Sendable {
    let notebookName: String
    let pageID: UUID
    let pageNumber: Int
    let extractedText: String
    let screenshotJPEGData: Data?
    var mayContainAnnotations = false
}

/// 可直接落盘到 Inkleaf 问答闪卡页的草稿。
struct AIFlashcardDraft: Equatable, Sendable {
    let question: String
    let answer: String
}

/// 连接测试结果。
enum AIConnectionTestResult: Equatable, Sendable {
    case success(latencyMs: Int, replyPreview: String)
    case failure(String)
}

/// 统一中文错误定义。
enum AIError: LocalizedError, Equatable, Sendable {
    case missingAPIKey(provider: AIProviderPreset)
    case invalidBaseURL(String)
    case unauthorized(String)
    case modelNotFound(String)
    case rateLimited(String)
    case httpError(statusCode: Int, message: String)
    case networkUnavailable(String)
    case timedOut
    case decodingFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "尚未配置 \(provider.title) 的 API Key，请先在 AI 设置中填写。"
        case .invalidBaseURL(let raw):
            return "接口地址格式无效：\(raw)"
        case .unauthorized(let detail):
            return detail.isEmpty ? "API Key 无效或权限不足（401），请检查设置。" : "API Key 鉴权失败：\(detail)"
        case .modelNotFound(let model):
            return "未找到模型「\(model)」（404），请确认模型名称拼写。"
        case .rateLimited(let detail):
            return detail.isEmpty ? "请求过于频繁或余额不足（429），请稍后再试。" : "触发限流或余额不足：\(detail)"
        case .httpError(let code, let message):
            return message.isEmpty ? "服务返回错误（HTTP \(code)）。" : "服务返回错误（HTTP \(code)）：\(message)"
        case .networkUnavailable(let detail):
            return detail.isEmpty ? "网络连接不可用，请检查网络或代理设置。" : "网络连接失败：\(detail)"
        case .timedOut:
            return "请求超时，请检查网络连通性后重试。"
        case .decodingFailed(let detail):
            return "无法解析模型响应：\(detail)"
        case .cancelled:
            return "已停止生成。"
        }
    }
}

// MARK: - 整页快捷操作

enum AIModelVisionCapability: Equatable, Sendable {
    case supported, unsupported, unknown

    var allowsImageInput: Bool { self == .supported }
}

enum AIPageActionFailureReason: Equatable, Sendable {
    case pageUnreadable(detail: String)
    case noUsableBodyText(pageNumber: Int)
    case ocrFailed(detail: String)
    case screenshotFailed(detail: String)
    case modelUnsupportedImage(model: String, provider: AIProviderPreset, hasTextFallback: Bool)
    case requestFailed(AIError)
}

struct AIPageAttachmentConfirmation: Identifiable, Equatable, Sendable {
    let id: UUID
    let action: AIQuickAction
    let pageID: UUID
    let pageNumber: Int
    let notebookName: String
    let screenshotJPEGData: Data
    let mayContainAnnotations: Bool
    let providerTitle: String
    let modelName: String
    let hasTextFallback: Bool
}

struct AIPageActionRetryContext: Equatable, Sendable {
    let action: AIQuickAction
    let originPageID: UUID
    let originPageNumber: Int
    let usedImageAttachment: Bool
    let failureReason: AIPageActionFailureReason
}

struct AIPageMaterialExtractionResult: Equatable, Sendable {
    let snapshot: AIPageContextSnapshot?
    let hasUsableBodyText: Bool
    let usedPDFOCR: Bool
    let includesTextBoxes: Bool
    let includesHandwriting: Bool
    let failure: AIPageActionFailureReason?

    static func unreadable(_ detail: String) -> Self {
        Self(snapshot: nil, hasUsableBodyText: false, usedPDFOCR: false, includesTextBoxes: false,
             includesHandwriting: false, failure: .pageUnreadable(detail: detail))
    }
}

// MARK: - 侧栏布局常量与模块协作协议

enum AISidebarMetrics {
    static let defaultWidth: CGFloat = 380
    static let minWidth: CGFloat = 310
    static let maxWidth: CGFloat = 540
    static let minCanvasWidth: CGFloat = 420
    static let storageWidthKey = "settings.aiSidebarWidth"
}

/// API Key 安全存储协议（真机/模拟器默认使用 Keychain，测试可注入内存实现）。
protocol AIKeychainStoring: Sendable {
    func saveAPIKey(_ key: String, for provider: AIProviderPreset) throws
    func loadAPIKey(for provider: AIProviderPreset) -> String?
    func deleteAPIKey(for provider: AIProviderPreset) throws
}

/// AI 侧边栏调用编辑器能力的回调集合。
struct AINotebookActionCallbacks {
    var onInsertTextNote: (_ text: String) -> Bool
    var onInsertFlashcard: (_ draft: AIFlashcardDraft) -> Bool
    var onRequestPageContext: (_ includeScreenshot: Bool) async -> AIPageContextSnapshot?
    var onCloseSidebar: () -> Void
    var onRequestPageMaterial: @MainActor (_ includeScreenshot: Bool) async -> AIPageMaterialExtractionResult
    var currentPageIDProvider: @MainActor () -> UUID?
    var currentPageNumberProvider: @MainActor () -> Int?
    var onJumpToPage: @MainActor (_ pageID: UUID) -> Void
    var onPinMarginNote: @MainActor (_ request: AIMarginNotePinRequest) -> Bool
    var isMessagePinnedAsMarginNote: @MainActor (_ assistantMessageID: UUID) -> Bool
    var onFocusMarginNoteInEditor: @MainActor (_ assistantMessageID: UUID) -> Void

    init(
        onInsertTextNote: @escaping (_ text: String) -> Bool = { _ in false },
        onInsertFlashcard: @escaping (_ draft: AIFlashcardDraft) -> Bool = { _ in false },
        onRequestPageContext: @escaping (_ includeScreenshot: Bool) async -> AIPageContextSnapshot? = { _ in nil },
        onCloseSidebar: @escaping () -> Void = {},
        onRequestPageMaterial: @escaping @MainActor (_ includeScreenshot: Bool) async -> AIPageMaterialExtractionResult = {
            _ in .unreadable("无法读取当前页，请重新打开笔记。")
        },
        currentPageIDProvider: @escaping @MainActor () -> UUID? = { nil },
        currentPageNumberProvider: @escaping @MainActor () -> Int? = { nil },
        onJumpToPage: @escaping @MainActor (_ pageID: UUID) -> Void = { _ in },
        onPinMarginNote: @escaping @MainActor (_ request: AIMarginNotePinRequest) -> Bool = { _ in false },
        isMessagePinnedAsMarginNote: @escaping @MainActor (_ assistantMessageID: UUID) -> Bool = { _ in false },
        onFocusMarginNoteInEditor: @escaping @MainActor (_ assistantMessageID: UUID) -> Void = { _ in }
    ) {
        self.onInsertTextNote = onInsertTextNote
        self.onInsertFlashcard = onInsertFlashcard
        self.onRequestPageContext = onRequestPageContext
        self.onCloseSidebar = onCloseSidebar
        self.onRequestPageMaterial = onRequestPageMaterial
        self.currentPageIDProvider = currentPageIDProvider
        self.currentPageNumberProvider = currentPageNumberProvider
        self.onJumpToPage = onJumpToPage
        self.onPinMarginNote = onPinMarginNote
        self.isMessagePinnedAsMarginNote = isMessagePinnedAsMarginNote
        self.onFocusMarginNoteInEditor = onFocusMarginNoteInEditor
    }
}

/// 供原生 AI 侧边栏与设置页消费的会话控制器契约。
/// 实现类应标记 `@Observable @MainActor`，以便 SwiftUI 自动追踪属性变化。
@MainActor
protocol AIChatSessionProviding: AnyObject {
    var configuration: AIConfiguration { get set }
    var hasActiveAPIKey: Bool { get }
    var conversations: [AIConversation] { get }
    var activeConversationID: UUID? { get }
    var activeConversation: AIConversation? { get }
    var highlightedMessageID: UUID? { get }
    var activeMarginSession: AIMarginLiveSession? { get }
    var isStreaming: Bool { get }
    var streamingContent: String { get }
    var lastErrorMessage: String? { get }
    var canRetryLastMessage: Bool { get }
    var draftInput: String { get set }
    var pendingQuote: AIQuoteContext? { get set }
    var pendingImage: AIImageAttachment? { get set }
    var isTestingConnection: Bool { get }
    var lastConnectionTest: AIConnectionTestResult? { get }
    var isFetchingModels: Bool { get }
    var usageSummary: AIUsageSummary { get }
    var modelVisionCapability: AIModelVisionCapability { get }
    var pendingPageAttachmentConfirmation: AIPageAttachmentConfirmation? { get }
    var lastPageActionFailure: AIPageActionRetryContext? { get }
    var preparingPageAction: AIQuickAction? { get }

    func apiKey(for provider: AIProviderPreset) -> String
    func hasAPIKey(for provider: AIProviderPreset) -> Bool
    func apiKeySource(for provider: AIProviderPreset) -> AIAPIKeySource
    func fetchedModels(for provider: AIProviderPreset) -> [String]
    func saveSettings(configuration: AIConfiguration, apiKey: String?)
    func clearAPIKey(for provider: AIProviderPreset)
    func switchModel(_ model: String)
    func switchProvider(_ preset: AIProviderPreset)
    func testConnection() async -> AIConnectionTestResult
    func refreshAvailableModels() async -> Result<[String], AIError>
    func resetUsageStats()

    func loadNotebook(id: UUID, name: String, isReadOnlyDocument: Bool)
    func createNewConversation()
    func selectConversation(_ id: UUID)
    func deleteConversation(_ id: UUID)
    func sourceQuote(forAssistantMessageID messageID: UUID) -> AIQuoteContext?
    func focusMessage(conversationID: UUID?, messageID: UUID)
    func startInlineMarginAction(_ action: AIQuickAction, quote: AIQuoteContext, customPrompt: String?)
    func openSavedMarginNote(_ note: AIMarginNote, on pageID: UUID)
    func markActiveMarginSessionSaved(noteID: UUID?)
    func dismissActiveMarginSession()

    func sendDraft()
    func triggerQuickAction(
        _ action: AIQuickAction,
        quote: AIQuoteContext?,
        pageContext: AIPageContextSnapshot?
    )
    func confirmPendingPageAttachment()
    func cancelPendingPageAttachment()
    func fallbackPendingPageActionToTextOnly()
    func retryPageQuickAction(currentPageID: UUID?, onNeedJumpToOrigin: (UUID) -> Void)
    func requestPageQuickActionWithAttachment(_ action: AIQuickAction)
    func stopStreaming()
    func retryLastMessage()
    func regenerateMessage(_ messageID: UUID)
    func clearError()
    func buildFlashcardDraft(from assistantMessage: AIMessage) -> AIFlashcardDraft
}

extension AIChatSessionProviding {
    var highlightedMessageID: UUID? { nil }
    var activeMarginSession: AIMarginLiveSession? { nil }
    func sourceQuote(forAssistantMessageID messageID: UUID) -> AIQuoteContext? { nil }
    func focusMessage(conversationID: UUID?, messageID: UUID) {}
    func startInlineMarginAction(_ action: AIQuickAction, quote: AIQuoteContext) {
        startInlineMarginAction(action, quote: quote, customPrompt: nil)
    }
    func startInlineMarginAction(_ action: AIQuickAction, quote: AIQuoteContext, customPrompt: String?) {}
    func openSavedMarginNote(_ note: AIMarginNote, on pageID: UUID) {}
    func markActiveMarginSessionSaved(noteID: UUID?) {}
    func dismissActiveMarginSession() {}

    var isFetchingModels: Bool { false }
    var canRetryLastMessage: Bool { false }
    var usageSummary: AIUsageSummary { .empty }
    var modelVisionCapability: AIModelVisionCapability { .unknown }
    var pendingPageAttachmentConfirmation: AIPageAttachmentConfirmation? { nil }
    var lastPageActionFailure: AIPageActionRetryContext? { nil }
    var preparingPageAction: AIQuickAction? { nil }

    func confirmPendingPageAttachment() {}
    func cancelPendingPageAttachment() {}
    func fallbackPendingPageActionToTextOnly() {}
    func retryPageQuickAction(currentPageID: UUID?, onNeedJumpToOrigin: (UUID) -> Void) {}
    func requestPageQuickActionWithAttachment(_ action: AIQuickAction) {}

    func apiKeySource(for provider: AIProviderPreset) -> AIAPIKeySource {
        hasAPIKey(for: provider) ? .keychain : .none
    }

    func fetchedModels(for provider: AIProviderPreset) -> [String] { [] }

    func refreshAvailableModels() async -> Result<[String], AIError> {
        .success(configuration.provider.recommendedModels)
    }

    func resetUsageStats() {}
}

/// 供编辑器与设置页解耦挂载 AI 模块；合并集成后由根入口统一绑定正式实现。
enum AIModuleHooks {
    @MainActor static var makeSidebarView: (
        _ notebookID: UUID,
        _ notebookName: String,
        _ isDocumentReadOnly: Bool,
        _ callbacks: AINotebookActionCallbacks
    ) -> AnyView = { _, _, _, callbacks in
        AnyView(
            VStack(spacing: 12) {
                HStack {
                    Label("AI 助手", systemImage: "sparkles")
                        .font(.headline)
                    Spacer()
                    Button(action: callbacks.onCloseSidebar) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(Color.primary.opacity(0.06), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭 AI 侧边栏")
                    .accessibilityIdentifier("aiSidebar.close")
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                Divider()
                Spacer()
                Text("AI 模块待集成")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .background(Color(uiColor: .systemBackground))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("aiSidebar.container")
        )
    }

    @MainActor static var makeSettingsView: () -> AnyView = {
        AnyView(
            NavigationStack {
                Text("AI 助手设置待集成")
                    .foregroundStyle(.secondary)
                    .navigationTitle("AI 助手设置")
            }
        )
    }

    @MainActor static var dispatchQuickAction: (
        _ notebookID: UUID,
        _ notebookName: String,
        _ isDocumentReadOnly: Bool,
        _ action: AIQuickAction,
        _ quote: AIQuoteContext?,
        _ pageContext: AIPageContextSnapshot?
    ) -> Void = { _, _, _, _, _, _ in }

    @MainActor static var focusMessage: (
        _ notebookID: UUID,
        _ notebookName: String,
        _ isDocumentReadOnly: Bool,
        _ conversationID: UUID?,
        _ messageID: UUID
    ) -> Void = { _, _, _, _, _ in }
}
