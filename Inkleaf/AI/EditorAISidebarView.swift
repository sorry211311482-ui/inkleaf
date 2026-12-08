import SwiftUI
import UIKit

/// 100% 原生 SwiftUI 右侧停靠 AI 侧边栏（视觉与质感对齐 `EditorSidebarView`）。
struct EditorAISidebarView: View {
    let controller: any AIChatSessionProviding
    let callbacks: AINotebookActionCallbacks

    @Environment(\.colorScheme) private var colorScheme

    @State private var isPresentingSettings = false
    @State private var isCapturingScreenshot = false
    @State private var activeQuickAction: AIQuickAction?
    @State private var transientNotice: String?
    @State private var noticeTask: Task<Void, Never>?

    private static let bottomAnchorID = "aiSidebar.bottomAnchor"

    init(
        controller: any AIChatSessionProviding,
        callbacks: AINotebookActionCallbacks
    ) {
        self.controller = controller
        self.callbacks = callbacks
    }

    // MARK: - 计算属性

    private var messages: [AIMessage] {
        (controller.activeConversation?.messages ?? []).filter { $0.role != .system }
    }

    private var needsAPIKeySetup: Bool {
        controller.configuration.provider.requiresAPIKey && !controller.hasActiveAPIKey
    }

    private var draftBinding: Binding<String> {
        Binding(
            get: { controller.draftInput },
            set: { controller.draftInput = $0 }
        )
    }

    private var canSend: Bool {
        !controller.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || controller.pendingQuote != nil
            || controller.pendingImage != nil
    }

    private var sidebarBackground: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.098, green: 0.106, blue: 0.122, alpha: 1)
                : UIColor(red: 0.965, green: 0.967, blue: 0.974, alpha: 1)
        })
    }

    private var cardSurface: Color {
        colorScheme == .dark
            ? Color(uiColor: UIColor(red: 0.137, green: 0.149, blue: 0.172, alpha: 1))
            : Color(uiColor: .systemBackground)
    }

    /// 自适应强调色：深色模式下使用与顶栏皇家蓝呼应的高对比柔和天蓝，浅色模式下使用沉稳蓝青。
    private var sidebarAccent: Color {
        colorScheme == .dark
            ? Color(red: 0.45, green: 0.74, blue: 0.99)
            : Color(red: 0.15, green: 0.42, blue: 0.72)
    }

    /// 实心强调按钮背景色（搭配纯白前景保持高对比度）。
    private var primaryButtonFill: Color {
        colorScheme == .dark
            ? Color(red: 0.25, green: 0.55, blue: 0.92)
            : Color(red: 0.15, green: 0.42, blue: 0.72)
    }

    private var hairlineDivider: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private var primaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.92) : Color.primary
    }

    private var headerIconBackground: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)
    }

    private var headerIconBorder: Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            header
            quickActionBar
                .padding(.bottom, 8)

            Rectangle()
                .fill(hairlineDivider)
                .frame(height: 0.5)

            messageArea

            if let notice = transientNotice {
                transientNoticeBanner(notice)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }

            Rectangle()
                .fill(hairlineDivider)
                .frame(height: 0.5)

            composerArea
        }
        .background(sidebarBackground)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.10))
                .frame(width: 0.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
            LinearGradient(
                colors: [Color.black.opacity(colorScheme == .dark ? 0.14 : 0.05), Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 5)
            .allowsHitTesting(false)
        }
        .sheet(isPresented: $isPresentingSettings) {
            AISettingsSheet(controller: controller)
        }
        .onDisappear {
            noticeTask?.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSidebar.container")
    }

    // MARK: - 顶部控制栏

    private var header: some View {
        HStack(spacing: 7) {
            modelQuickSwitchMenu

            Spacer(minLength: 4)

            sessionsMenu

            Button {
                isPresentingSettings = true
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .frame(width: 29, height: 29)
                    .background(headerIconBackground, in: Circle())
                    .overlay(Circle().strokeBorder(headerIconBorder, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("AI 助手设置")
            .accessibilityIdentifier("aiSidebar.settingsButton")

            Button(action: callbacks.onCloseSidebar) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(primaryText)
                    .frame(width: 29, height: 29)
                    .background(headerIconBackground, in: Circle())
                    .overlay(Circle().strokeBorder(headerIconBorder, lineWidth: 0.6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭 AI 侧边栏")
            .accessibilityHint("收起右侧 AI 停靠边栏")
            .accessibilityIdentifier("aiSidebar.close")
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    private var modelQuickSwitchMenu: some View {
        Menu {
            Section("当前服务商模型 · \(controller.configuration.provider.shortTitle)") {
                ForEach(controller.configuration.availableModels, id: \.self) { modelName in
                    Button {
                        controller.switchModel(modelName)
                    } label: {
                        if modelName == controller.configuration.model {
                            Label(modelName, systemImage: "checkmark")
                        } else {
                            Text(modelName)
                        }
                    }
                }
            }

            Menu {
                ForEach(AIProviderPreset.allCases) { preset in
                    Button {
                        controller.switchProvider(preset)
                    } label: {
                        let suffix = preset.requiresAPIKey && !controller.hasAPIKey(for: preset) ? "（未配 Key）" : ""
                        if preset == controller.configuration.provider {
                            Label("\(preset.title)\(suffix)", systemImage: "checkmark")
                        } else {
                            Label("\(preset.title)\(suffix)", systemImage: preset.systemImage)
                        }
                    }
                }
            } label: {
                Label("切换服务商", systemImage: "arrow.triangle.2.circlepath")
            }

            Divider()

            Button {
                isPresentingSettings = true
            } label: {
                Label("AI 助手设置…", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(needsAPIKeySetup
                          ? Color.orange
                          : Color(red: 0.30, green: 0.84, blue: 0.58))
                    .frame(width: 7, height: 7)

                Text(Self.compactModelName(controller.configuration.model))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.62) : Color.secondary)
            }
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.09),
                        lineWidth: 0.75
                    )
            }
        }
        .buttonStyle(.plain)
        .tint(primaryText)
        .accessibilityLabel("切换模型，当前为 \(Self.compactModelName(controller.configuration.model))")
        .accessibilityIdentifier("aiSidebar.modelMenu")
    }

    private var sessionsMenu: some View {
        Menu {
            Button {
                controller.createNewConversation()
            } label: {
                Label("新建对话", systemImage: "plus.bubble")
            }
            .accessibilityIdentifier("aiSidebar.newConversation")

            if !controller.conversations.isEmpty {
                Divider()

                Section("当前笔记本会话") {
                    ForEach(controller.conversations) { conversation in
                        Button {
                            controller.selectConversation(conversation.id)
                        } label: {
                            let title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "新对话"
                                : conversation.title
                            if conversation.id == controller.activeConversationID {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                }

                if let active = controller.activeConversation {
                    Divider()
                    Button(role: .destructive) {
                        controller.deleteConversation(active.id)
                    } label: {
                        Label("删除当前会话", systemImage: "trash")
                    }
                }

                if controller.conversations.count > 1 {
                    Menu {
                        ForEach(controller.conversations) { conversation in
                            Button(role: .destructive) {
                                controller.deleteConversation(conversation.id)
                            } label: {
                                Text("删除「\(conversation.title)」")
                            }
                        }
                    } label: {
                        Label("删除其他会话", systemImage: "trash.slash")
                    }
                }
            }
        } label: {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(primaryText)
                .frame(width: 29, height: 29)
                .background(headerIconBackground, in: Circle())
                .overlay(Circle().strokeBorder(headerIconBorder, lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .tint(primaryText)
        .accessibilityLabel("会话管理")
        .accessibilityIdentifier("aiSidebar.sessionsMenu")
    }

    // MARK: - 页面快捷操作条

    private var quickActionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5.5) {
                quickChip(
                    title: "翻译本页",
                    systemImage: AIQuickAction.translatePage.systemImage,
                    isLoading: activeQuickAction == .translatePage,
                    isDisabled: controller.isStreaming || activeQuickAction != nil,
                    identifier: "aiSidebar.quick.translatePage"
                ) {
                    runPageQuickAction(.translatePage)
                }

                quickChip(
                    title: "总结本页",
                    systemImage: AIQuickAction.summarizePage.systemImage,
                    isLoading: activeQuickAction == .summarizePage,
                    isDisabled: controller.isStreaming || activeQuickAction != nil,
                    identifier: "aiSidebar.quick.summarizePage"
                ) {
                    runPageQuickAction(.summarizePage)
                }

                quickChip(
                    title: "附带本页截图",
                    systemImage: "camera.viewfinder",
                    isLoading: isCapturingScreenshot,
                    isDisabled: isCapturingScreenshot,
                    isHighlighted: controller.pendingImage != nil,
                    identifier: "aiSidebar.quick.attachScreenshot"
                ) {
                    attachPageScreenshot()
                }

                quickChip(
                    title: "生成闪卡",
                    systemImage: AIQuickAction.generateFlashcard.systemImage,
                    isLoading: activeQuickAction == .generateFlashcard,
                    isDisabled: controller.isStreaming || activeQuickAction != nil,
                    identifier: "aiSidebar.quick.flashcard"
                ) {
                    runPageQuickAction(.generateFlashcard)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
        }
        .defaultScrollAnchor(.leading)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func quickChip(
        title: String,
        systemImage: String,
        isLoading: Bool,
        isDisabled: Bool,
        isHighlighted: Bool = false,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isLoading {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .fixedSize()
            .foregroundStyle(isHighlighted ? sidebarAccent : (colorScheme == .dark ? Color.white.opacity(0.88) : Color.primary))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 6)
            .background(
                isHighlighted
                    ? sidebarAccent.opacity(colorScheme == .dark ? 0.18 : 0.12)
                    : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(
                        isHighlighted
                            ? sidebarAccent.opacity(0.45)
                            : (colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07)),
                        lineWidth: 0.65
                    )
            }
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled && !isLoading ? 0.55 : 1)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 消息流区

    private var messageArea: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if messages.isEmpty && !controller.isStreaming {
                        if needsAPIKeySetup {
                            onboardingCard
                        } else {
                            welcomeEmptyState
                        }
                    } else {
                        ForEach(messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }

                        if controller.isStreaming {
                            streamingAssistantCard
                                .id("aiSidebar.streamingCard")
                        }
                    }

                    if let errorMessage = controller.lastErrorMessage,
                       !errorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        inlineErrorBanner(errorMessage)
                            .id("aiSidebar.errorBanner")
                    }

                    Color.clear
                        .frame(height: 1)
                        .id(Self.bottomAnchorID)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: messages.count) { _, _ in
                scrollToBottom(proxy: proxy, animated: true)
            }
            .onChange(of: controller.streamingContent) { _, _ in
                scrollToBottom(proxy: proxy, animated: false)
            }
            .onChange(of: controller.isStreaming) { _, _ in
                scrollToBottom(proxy: proxy, animated: true)
            }
            .onChange(of: controller.lastErrorMessage) { _, newValue in
                if newValue != nil {
                    scrollToBottom(proxy: proxy, animated: true)
                }
            }
        }
    }

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
        }
    }

    // MARK: - 空状态：未配置 API Key 引导卡

    private var onboardingCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(sidebarAccent.opacity(0.16))
                        .frame(width: 42, height: 42)
                    Image(systemName: "sparkles")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(sidebarAccent)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("配置你的专属 AI 助手")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("自带 Key，按量付费、低成本直连")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Text("支持 OpenRouter、DeepSeek、Google Gemini、OpenAI、Anthropic Claude 及本地 Ollama。密钥仅保存在本机钥匙串，可在阅读 PDF 和做笔记时划词翻译、推导公式并一键生成闪卡。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    providerPill("OpenRouter")
                    providerPill("DeepSeek")
                    providerPill("Gemini")
                    providerPill("Claude")
                }
            }

            Button {
                isPresentingSettings = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("前往配置 API Key")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(primaryButtonFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aiSidebar.openSettings")
        }
        .padding(16)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.18 : 0.04), radius: 6, y: 2)
        .padding(.top, 8)
    }

    private func providerPill(_ name: String) -> some View {
        Text(name)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }

    // MARK: - 空状态：已配置 Key 欢迎态

    private var welcomeEmptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(sidebarAccent.opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: "sparkles")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(sidebarAccent)
                }

                Text("随时为你解答与整理笔记")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("\(controller.configuration.provider.shortTitle) · \(Self.compactModelName(controller.configuration.model))")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .padding(.bottom, 4)

            VStack(spacing: 8) {
                suggestionCard(
                    icon: "doc.text.magnifyingglass",
                    title: "总结这一页的核心知识点",
                    subtitle: "提炼概念框架与关键结论"
                ) {
                    runPageQuickAction(.summarizePage)
                }

                suggestionCard(
                    icon: "globe",
                    title: "将当前页专业内容翻译为\(controller.configuration.targetLanguage)",
                    subtitle: "保留专业术语与 LaTeX 公式"
                ) {
                    runPageQuickAction(.translatePage)
                }

                suggestionCard(
                    icon: "rectangle.stack.badge.plus",
                    title: "根据本页内容生成问答闪卡",
                    subtitle: "一键插入闪卡页进行遮盖复习"
                ) {
                    runPageQuickAction(.generateFlashcard)
                }

                suggestionCard(
                    icon: "function",
                    title: "附带本页截图，帮我推导公式",
                    subtitle: "支持多模态识别手写与图表"
                ) {
                    attachPageScreenshotAndPrefill("请结合本页截图，逐步推导并解释其中的核心公式与关键步骤。")
                }
            }
        }
    }

    private func suggestionCard(
        icon: String,
        title: String,
        subtitle: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(sidebarAccent)
                    .frame(width: 30, height: 30)
                    .background(sidebarAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(10)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 消息渲染行

    @ViewBuilder
    private func messageRow(_ message: AIMessage) -> some View {
        switch message.role {
        case .user:
            userMessageBubble(message)
        case .assistant:
            AIAssistantMessageCard(
                message: message,
                fallbackModelName: controller.configuration.model,
                cardSurface: cardSurface,
                accentColor: sidebarAccent,
                isStreaming: controller.isStreaming,
                onInsertNote: { callbacks.onInsertTextNote(message.content) },
                onInsertFlashcard: {
                    let draft = controller.buildFlashcardDraft(from: message)
                    return callbacks.onInsertFlashcard(draft)
                },
                onRegenerate: { controller.regenerateMessage(message.id) }
            )
        case .system:
            EmptyView()
        }
    }

    private func userMessageBubble(_ message: AIMessage) -> some View {
        HStack {
            Spacer(minLength: 28)

            VStack(alignment: .leading, spacing: 8) {
                if let quote = message.quote {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .fill(sidebarAccent)
                            .frame(width: 2.5)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(quote.sourceBadge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.84) : sidebarAccent)
                            Text(quote.compactPreview)
                                .font(.caption2)
                                .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.76) : Color.secondary)
                                .lineLimit(2)
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06),
                                lineWidth: 0.5
                            )
                    }
                }

                if message.hasImageAttachment {
                    Label("已附带页面截图", systemImage: "photo.fill")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(sidebarAccent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(sidebarAccent.opacity(colorScheme == .dark ? 0.16 : 0.12), in: Capsule())
                }

                if !message.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(message.content)
                        .font(.subheadline)
                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.94) : Color.primary)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                colorScheme == .dark
                    ? Color(red: 0.19, green: 0.25, blue: 0.36).opacity(0.54)
                    : Color(red: 0.15, green: 0.42, blue: 0.72).opacity(0.09),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        colorScheme == .dark
                            ? Color(red: 0.45, green: 0.72, blue: 1.0).opacity(0.24)
                            : Color(red: 0.15, green: 0.42, blue: 0.72).opacity(0.18),
                        lineWidth: 0.75
                    )
            }
        }
    }

    // MARK: - 流式输出卡片

    private var streamingAssistantCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(sidebarAccent)
                Text(Self.compactModelName(controller.configuration.model))
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.68) : Color.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                AIStreamingDotsView(accentColor: sidebarAccent)
            }

            if controller.streamingContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                AIStreamingSkeletonView()
            } else {
                AIMarkdownMathView(controller.streamingContent, fontSize: 14.5)
                AIStreamingCursorView(accentColor: sidebarAccent)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(sidebarAccent.opacity(0.32), lineWidth: 0.9)
        }
    }

    // MARK: - 错误条与提示条

    private func inlineErrorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.red)
                    .padding(.top, 1)

                Text(message)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Button {
                    controller.clearError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭错误提示")
            }

            HStack(spacing: 8) {
                Button {
                    controller.retryLastMessage()
                } label: {
                    Label("重试", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.88), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.retry")

                if needsAPIKeySetup {
                    Button {
                        isPresentingSettings = true
                    } label: {
                        Text("检查设置")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(11)
        .background(
            Color.red.opacity(colorScheme == .dark ? 0.16 : 0.08),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.red.opacity(0.28), lineWidth: 0.75)
        }
    }

    private func transientNoticeBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(sidebarAccent)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - 底部输入区

    private var composerArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let quote = controller.pendingQuote {
                pendingQuoteCard(quote)
            }

            if let image = controller.pendingImage {
                pendingImageCard(image)
            }

            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    attachPageScreenshot()
                } label: {
                    Group {
                        if isCapturingScreenshot {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: controller.pendingImage != nil ? "photo.fill" : "camera.viewfinder")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(controller.pendingImage != nil
                                                 ? sidebarAccent
                                                 : (colorScheme == .dark ? Color.white.opacity(0.62) : Color.secondary))
                        }
                    }
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isCapturingScreenshot)
                .accessibilityLabel("附带本页截图")
                .accessibilityIdentifier("aiSidebar.composer.attachScreenshot")

                TextField("输入问题、翻译或公式推导…", text: draftBinding, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...5)
                    .padding(.vertical, 6)
                    .accessibilityLabel("AI 对话输入框")
                    .accessibilityIdentifier("aiSidebar.input")

                if controller.isStreaming {
                    Button {
                        controller.stopStreaming()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Color.red, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止生成")
                    .accessibilityIdentifier("aiSidebar.stop")
                } else {
                    Button {
                        controller.sendDraft()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(canSend ? Color.white : (colorScheme == .dark ? Color.white.opacity(0.42) : Color.secondary))
                            .frame(width: 32, height: 32)
                            .background(
                                canSend
                                    ? primaryButtonFill
                                    : (colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSend)
                    .accessibilityLabel("发送消息")
                    .accessibilityIdentifier("aiSidebar.send")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.75)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func pendingQuoteCard(_ quote: AIQuoteContext) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(sidebarAccent)
                .frame(width: 2.5)

            VStack(alignment: .leading, spacing: 2) {
                Text(quote.sourceBadge)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.84) : sidebarAccent)
                Text(quote.compactPreview)
                    .font(.caption)
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.74) : Color.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 4)

            Button {
                controller.pendingQuote = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.72) : Color.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除引用")
            .accessibilityIdentifier("aiSidebar.removePendingQuote")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(sidebarAccent.opacity(0.30), lineWidth: 0.75)
        }
    }

    private func pendingImageCard(_ attachment: AIImageAttachment) -> some View {
        HStack(spacing: 10) {
            if let uiImage = UIImage(data: attachment.jpegData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                    }
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(sidebarAccent.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: "photo")
                        .foregroundStyle(sidebarAccent)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("JPEG · \(max(1, attachment.jpegData.count / 1024)) KB")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                controller.pendingImage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除页面截图")
            .accessibilityIdentifier("aiSidebar.removePendingImage")
        }
        .padding(8)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(sidebarAccent.opacity(0.30), lineWidth: 0.75)
        }
    }

    // MARK: - 交互动作

    private func runPageQuickAction(_ action: AIQuickAction) {
        guard !controller.isStreaming, activeQuickAction == nil else { return }
        activeQuickAction = action
        Task { @MainActor in
            let context = await callbacks.onRequestPageContext(false)
            activeQuickAction = nil
            controller.triggerQuickAction(action, quote: nil, pageContext: context)
        }
    }

    private func attachPageScreenshot() {
        guard !isCapturingScreenshot else { return }
        isCapturingScreenshot = true
        Task { @MainActor in
            let snapshot = await callbacks.onRequestPageContext(true)
            isCapturingScreenshot = false
            if let snapshot, let jpegData = snapshot.screenshotJPEGData, !jpegData.isEmpty {
                controller.pendingImage = AIImageAttachment(
                    jpegData: jpegData,
                    label: "第 \(snapshot.pageNumber) 页截图",
                    pageNumber: snapshot.pageNumber
                )
            } else {
                showTransientNotice("暂未能捕获当前页截图")
            }
        }
    }

    private func attachPageScreenshotAndPrefill(_ prompt: String) {
        if controller.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            controller.draftInput = prompt
        }
        attachPageScreenshot()
    }

    private func showTransientNotice(_ text: String) {
        noticeTask?.cancel()
        withAnimation(.easeInOut(duration: 0.16)) {
            transientNotice = text
        }
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) {
                transientNotice = nil
            }
        }
    }

    static func compactModelName(_ rawModel: String) -> String {
        let trimmed = rawModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "选择模型" }
        if let slashIndex = trimmed.lastIndex(of: "/") {
            let tail = String(trimmed[trimmed.index(after: slashIndex)...])
            if !tail.isEmpty { return tail }
        }
        return trimmed
    }
}

// MARK: - AI 回复卡片（Markdown/LaTeX 正文 + 原生操作栏）

private struct AIAssistantMessageCard: View {
    let message: AIMessage
    let fallbackModelName: String
    let cardSurface: Color
    let accentColor: Color
    let isStreaming: Bool
    let onInsertNote: () -> Bool
    let onInsertFlashcard: () -> Bool
    let onRegenerate: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var copyFeedback = false
    @State private var noteFeedback: ActionFeedback = .idle
    @State private var flashcardFeedback: ActionFeedback = .idle

    private enum ActionFeedback {
        case idle
        case success
        case unavailable
    }

    private var modelBadgeText: String {
        EditorAISidebarView.compactModelName(message.modelName ?? fallbackModelName)
    }

    private var neutralActionTint: Color {
        colorScheme == .dark ? Color.white.opacity(0.76) : Color.secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: message.isError ? "exclamationmark.circle.fill" : "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(message.isError ? Color.red : accentColor)

                Text(modelBadgeText)
                    .font(.caption2.weight(.semibold).monospaced())
                    .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.68) : Color.secondary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }

            if message.isError {
                Text(message.content)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            } else {
                AIMarkdownMathView(message.content, fontSize: 14.5)
            }

            Rectangle()
                .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                .frame(height: 0.5)

            actionBar
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(
                    message.isError
                        ? Color.red.opacity(0.28)
                        : (colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)),
                    lineWidth: 0.75
                )
        }
    }

    private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                messageActionButton(
                    title: copyFeedback ? "已复制" : "复制",
                    systemImage: copyFeedback ? "checkmark" : "doc.on.doc",
                    tint: copyFeedback ? .green : neutralActionTint,
                    identifier: "aiMessage.copy"
                ) {
                    UIPasteboard.general.string = message.content
                    flashCopyFeedback()
                }

                messageActionButton(
                    title: noteFeedbackTitle,
                    systemImage: noteFeedbackIcon,
                    tint: feedbackTint(noteFeedback),
                    identifier: "aiMessage.insertNote"
                ) {
                    let inserted = onInsertNote()
                    flashActionFeedback(inserted ? .success : .unavailable) { noteFeedback = $0 }
                }

                messageActionButton(
                    title: flashcardFeedbackTitle,
                    systemImage: flashcardFeedbackIcon,
                    tint: feedbackTint(flashcardFeedback),
                    identifier: "aiMessage.insertFlashcard"
                ) {
                    let inserted = onInsertFlashcard()
                    flashActionFeedback(inserted ? .success : .unavailable) { flashcardFeedback = $0 }
                }

                messageActionButton(
                    title: "重新生成",
                    systemImage: "arrow.clockwise",
                    tint: neutralActionTint,
                    identifier: "aiMessage.regenerate"
                ) {
                    onRegenerate()
                }
                .disabled(isStreaming)
                .opacity(isStreaming ? 0.45 : 1)
            }
        }
    }

    private var noteFeedbackTitle: String {
        switch noteFeedback {
        case .idle: return "插为批注"
        case .success: return "已插入"
        case .unavailable: return "只读不可写"
        }
    }

    private var noteFeedbackIcon: String {
        switch noteFeedback {
        case .idle: return "note.text.badge.plus"
        case .success: return "checkmark"
        case .unavailable: return "lock.fill"
        }
    }

    private var flashcardFeedbackTitle: String {
        switch flashcardFeedback {
        case .idle: return "生成闪卡"
        case .success: return "已建闪卡"
        case .unavailable: return "无法写入"
        }
    }

    private var flashcardFeedbackIcon: String {
        switch flashcardFeedback {
        case .idle: return "rectangle.stack.badge.plus"
        case .success: return "checkmark"
        case .unavailable: return "lock.fill"
        }
    }

    private func feedbackTint(_ state: ActionFeedback) -> Color {
        switch state {
        case .idle: return neutralActionTint
        case .success: return .green
        case .unavailable: return .orange
        }
    }

    private func messageActionButton(
        title: String,
        systemImage: String,
        tint: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05),
                in: Capsule()
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func flashCopyFeedback() {
        withAnimation(.easeInOut(duration: 0.15)) {
            copyFeedback = true
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeInOut(duration: 0.15)) {
                copyFeedback = false
            }
        }
    }

    private func flashActionFeedback(
        _ target: ActionFeedback,
        update: @escaping (ActionFeedback) -> Void
    ) {
        withAnimation(.easeInOut(duration: 0.15)) {
            update(target)
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            withAnimation(.easeInOut(duration: 0.15)) {
                update(.idle)
            }
        }
    }
}

// MARK: - 流式微光指示器

private struct AIStreamingDotsView: View {
    let accentColor: Color
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(accentColor)
                    .frame(width: 5, height: 5)
                    .opacity(pulse ? 0.95 : 0.25)
                    .scaleEffect(pulse ? 1.0 : 0.72)
                    .animation(
                        .easeInOut(duration: 0.7)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.18),
                        value: pulse
                    )
            }
        }
        .onAppear { pulse = true }
        .accessibilityLabel("正在生成回复")
    }
}

private struct AIStreamingSkeletonView: View {
    @State private var shimmer = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            shimmerBar(widthRatio: 0.92)
            shimmerBar(widthRatio: 0.76)
            shimmerBar(widthRatio: 0.54)
        }
        .padding(.vertical, 2)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                shimmer = true
            }
        }
    }

    private func shimmerBar(widthRatio: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule()
                .fill(Color.primary.opacity(shimmer ? 0.14 : 0.055))
                .frame(width: max(48, proxy.size.width * widthRatio), height: 10)
        }
        .frame(height: 10)
    }
}

private struct AIStreamingCursorView: View {
    let accentColor: Color
    @State private var visible = true

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(accentColor)
            .frame(width: 6, height: 14)
            .opacity(visible ? 0.9 : 0.18)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    visible = false
                }
            }
    }
}
