import SwiftUI
import UIKit

/// 100% 原生 SwiftUI 右侧停靠 AI 侧边栏（极简文档流风格：去多重嵌套边框与重复入口）。
struct EditorAISidebarView: View {
    let controller: any AIChatSessionProviding
    let callbacks: AINotebookActionCallbacks

    @Environment(\.colorScheme) private var colorScheme

    @State private var isPresentingSettings = false
    @State private var isEditingInlineAPI = false
    @State private var inlineAPIKeyInput = ""
    @State private var inlineBaseURLInput = ""
    @State private var inlineAPIFormat: AIAPIFormat = .openAICompatible
    @State private var isInlineKeyVisible = false
    @State private var isInlineKeyDirty = false
    @State private var inlineTestResult: AIConnectionTestResult?
    @State private var isRunningInlineTest = false
    @State private var isCapturingScreenshot = false
    @State private var screenshotTask: Task<Void, Never>?
    private var activeQuickAction: AIQuickAction? { controller.preparingPageAction }
    @State private var transientNotice: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var showingVisionUnsupportedHint = false
    @State private var pulsingMessageID: UUID?
    @State private var highlightPulseTask: Task<Void, Never>?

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

    private var allowsImageAttachment: Bool {
        controller.modelVisionCapability.allowsImageInput
    }

    private var pendingAttachmentConfirmationBinding: Binding<AIPageAttachmentConfirmation?> {
        Binding(
            get: { controller.pendingPageAttachmentConfirmation },
            set: { newValue in
                if newValue == nil, controller.pendingPageAttachmentConfirmation != nil {
                    controller.cancelPendingPageAttachment()
                }
            }
        )
    }

    private var canSend: Bool {
        let hasContent = !controller.draftInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || controller.pendingQuote != nil
            || controller.pendingImage != nil
        if controller.pendingImage != nil && !allowsImageAttachment {
            return false
        }
        return hasContent && activeQuickAction == nil && !isCapturingScreenshot
    }

    private var sidebarBackground: Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.094, green: 0.102, blue: 0.118, alpha: 1)
                : UIColor(red: 0.976, green: 0.978, blue: 0.984, alpha: 1)
        })
    }

    private var elevatedSurface: Color {
        colorScheme == .dark
            ? Color(uiColor: UIColor(red: 0.145, green: 0.157, blue: 0.180, alpha: 1))
            : Color(uiColor: .systemBackground)
    }

    private var userBubbleFill: Color {
        colorScheme == .dark
            ? Color(red: 0.18, green: 0.22, blue: 0.30).opacity(0.72)
            : Color(red: 0.15, green: 0.42, blue: 0.72).opacity(0.085)
    }

    /// 自适应强调色：深色模式下使用与顶栏呼应的柔和天蓝，浅色模式下使用沉稳蓝青。
    private var sidebarAccent: Color {
        colorScheme == .dark
            ? Color(red: 0.46, green: 0.75, blue: 0.99)
            : Color(red: 0.15, green: 0.42, blue: 0.72)
    }

    private var primaryButtonFill: Color {
        colorScheme == .dark
            ? Color(red: 0.25, green: 0.55, blue: 0.92)
            : Color(red: 0.15, green: 0.42, blue: 0.72)
    }

    private var hairlineDivider: Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.07)
    }

    private var primaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.92) : Color.primary
    }

    private var secondaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.56) : Color.secondary
    }

    private var tertiaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.38) : Color.secondary.opacity(0.72)
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle()
                .fill(hairlineDivider)
                .frame(height: 0.5)

            messageArea

            if showingVisionUnsupportedHint && !allowsImageAttachment {
                visionCapabilityBanner
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let notice = transientNotice {
                transientNoticeBanner(notice)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
            }

            composerArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(sidebarBackground)
        .clipped()
        .sheet(isPresented: $isPresentingSettings) {
            AISettingsSheet(controller: controller)
        }
        .sheet(item: pendingAttachmentConfirmationBinding) { confirmation in
            AIPageAttachmentConfirmationSheet(
                confirmation: confirmation,
                accentColor: sidebarAccent,
                primaryButtonFill: primaryButtonFill,
                onConfirm: {
                    guard confirmation.id == controller.pendingPageAttachmentConfirmation?.id else { return }
                    controller.confirmPendingPageAttachment()
                },
                onFallbackTextOnly: {
                    guard confirmation.id == controller.pendingPageAttachmentConfirmation?.id else { return }
                    controller.fallbackPendingPageActionToTextOnly()
                },
                onCancel: {
                    guard confirmation.id == controller.pendingPageAttachmentConfirmation?.id else { return }
                    controller.cancelPendingPageAttachment()
                }
            )
            .presentationDetents([.large])
        }
        .onChange(of: controller.modelVisionCapability) { _, newValue in
            if newValue.allowsImageInput {
                showingVisionUnsupportedHint = false
            }
        }
        .onChange(of: callbacks.currentPageIDProvider()) { _, _ in
            screenshotTask?.cancel()
            isCapturingScreenshot = false
        }
        .onDisappear {
            screenshotTask?.cancel()
            noticeTask?.cancel()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSidebar.container")
    }

    // MARK: - 极简单行顶栏（服务商直切 + 页面内嵌 API 开关）

    private var header: some View {
        HStack(spacing: 6) {
            providerQuickSwitchMenu

            Spacer(minLength: 6)

            Button {
                withAnimation(.spring(duration: 0.22)) {
                    if isEditingInlineAPI {
                        isEditingInlineAPI = false
                    } else {
                        openInlineAPIConfig()
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "key.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("API")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(isEditingInlineAPI || needsAPIKeySetup ? sidebarAccent : secondaryText)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(
                    (isEditingInlineAPI || needsAPIKeySetup ? sidebarAccent.opacity(0.14) : Color.primary.opacity(0.05)),
                    in: Capsule()
                )
                .fixedSize(horizontal: true, vertical: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("在当前页面配置 API")
            .accessibilityIdentifier("aiSidebar.inlineConfigToggle")

            sessionsMenu

            Button {
                isPresentingSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("AI 助手高级设置")
            .accessibilityIdentifier("aiSidebar.settingsButton")

            Button(action: callbacks.onCloseSidebar) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭 AI 侧边栏")
            .accessibilityHint("收起右侧 AI 停靠边栏")
            .accessibilityIdentifier("aiSidebar.close")
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
    }

    private var providerQuickSwitchMenu: some View {
        Menu {
            Section("选择 AI 服务商") {
                ForEach(AIProviderPreset.allCases) { preset in
                    Button {
                        selectProviderOnPage(preset)
                    } label: {
                        let ready = !preset.requiresAPIKey || controller.hasAPIKey(for: preset)
                        let status = ready ? "" : "（未配 API）"
                        if preset == controller.configuration.provider {
                            Label("\(preset.title)\(status)", systemImage: "checkmark")
                        } else {
                            Label("\(preset.title)\(status)", systemImage: preset.systemImage)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(needsAPIKeySetup
                          ? Color.orange
                          : Color(red: 0.30, green: 0.84, blue: 0.58))
                    .frame(width: 6.5, height: 6.5)

                Text(controller.configuration.provider.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tertiaryText)
            }
            .padding(.horizontal, 4)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(primaryText)
        .accessibilityLabel("切换服务商，当前为 \(controller.configuration.provider.title)")
        .accessibilityIdentifier("aiSidebar.providerMenu")
    }

    private var sessionsMenu: some View {
        Menu {
            Button {
                controller.createNewConversation()
            } label: {
                Label("新建对话", systemImage: "square.and.pencil")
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
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(secondaryText)
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(primaryText)
        .accessibilityLabel("会话管理")
        .accessibilityIdentifier("aiSidebar.sessionsMenu")
    }

    // MARK: - 消息流区

    private var messageArea: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if isEditingInlineAPI {
                        inlineAPIConfigCard
                            .id("aiSidebar.inlineAPICard")
                    }

                    if messages.isEmpty && !controller.isStreaming {
                        if !isEditingInlineAPI {
                            if needsAPIKeySetup {
                                onboardingCard
                            } else {
                                welcomeEmptyState
                            }
                        }
                    } else {
                        ForEach(messages) { message in
                            messageRow(message)
                                .id(message.id)
                        }

                        if controller.isStreaming {
                            streamingAssistantBlock
                                .id("aiSidebar.streamingCard")
                        }
                    }

                    if let pageFailure = controller.lastPageActionFailure {
                        pageActionFailureBanner(pageFailure)
                            .id("aiSidebar.pageActionFailureBanner")
                    } else if let errorMessage = controller.lastErrorMessage,
                              !errorMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        inlineErrorBanner(errorMessage)
                            .id("aiSidebar.errorBanner")
                    }

                    Color.clear
                        .frame(height: 4)
                        .id(Self.bottomAnchorID)
                }
                .padding(.horizontal, 14)
                .padding(.top, 14)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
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
            .onChange(of: controller.lastPageActionFailure) { _, newValue in
                if newValue != nil {
                    scrollToBottom(proxy: proxy, animated: true)
                }
            }
            .onAppear {
                if let targetID = controller.highlightedMessageID {
                    scrollToHighlightedMessage(targetID, proxy: proxy)
                }
            }
            .onChange(of: controller.highlightedMessageID) { _, newValue in
                if let targetID = newValue {
                    scrollToHighlightedMessage(targetID, proxy: proxy)
                }
            }
            .onDisappear {
                highlightPulseTask?.cancel()
            }
        }
    }

    private func scrollToHighlightedMessage(_ id: UUID, proxy: ScrollViewProxy) {
        highlightPulseTask?.cancel()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            proxy.scrollTo(id, anchor: .center)
            pulsingMessageID = id
        }
        highlightPulseTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) {
                if pulsingMessageID == id {
                    pulsingMessageID = nil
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

    // MARK: - 主体框未配置态与页面内嵌 API 配置卡片

    private var inlineProviderStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach([AIProviderPreset.openAI, .gemini, .deepSeek, .anthropic, .openRouter, .custom]) { preset in
                    let selected = controller.configuration.provider == preset
                    let configured = !preset.requiresAPIKey || controller.hasAPIKey(for: preset)
                    Button {
                        selectProviderOnPage(preset)
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(configured ? Color(red: 0.30, green: 0.84, blue: 0.58) : Color.orange.opacity(0.85))
                                .frame(width: 5.5, height: 5.5)
                            Text(preset.shortTitle)
                                .font(.caption.weight(selected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            selected ? primaryButtonFill : (colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05)),
                            in: Capsule()
                        )
                        .foregroundStyle(selected ? Color.white : primaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSidebar.providerPill.\(preset.rawValue)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var onboardingCard: some View {
        let provider = controller.configuration.provider
        return VStack(alignment: .leading, spacing: 14) {
            inlineProviderStrip

            VStack(spacing: 14) {
                Image(systemName: provider.systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(sidebarAccent)
                    .frame(width: 48, height: 48)
                    .background(sidebarAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 13, style: .continuous))

                VStack(spacing: 5) {
                    Text("尚未配置 \(provider.title) API")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundStyle(primaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("无需跳转深层设置，直接在当前页面填入 \(provider.shortTitle) API Key（及可选 Base URL）即可开始对话。")
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    withAnimation(.spring(duration: 0.22)) {
                        openInlineAPIConfig()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text("配置 API")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10.5)
                    .background(primaryButtonFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.configureAPIButton")

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        if let portalURL = provider.apiKeyURL {
                            portalKeyLink(provider: provider, url: portalURL, font: .caption.weight(.medium))
                                .fixedSize(horizontal: true, vertical: false)
                        }

                        onboardingAdvancedSettingsButton
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    VStack(spacing: 8) {
                        if let portalURL = provider.apiKeyURL {
                            portalKeyLink(provider: provider, url: portalURL, font: .caption.weight(.medium))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                        onboardingAdvancedSettingsButton
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(hairlineDivider, lineWidth: 0.8)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("aiSidebar.unconfiguredCard")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }

    private func portalKeyLink(provider: AIProviderPreset, url: URL, font: Font) -> some View {
        Link(destination: url) {
            HStack(spacing: 3) {
                Text("获取 \(provider.apiKeyPortalTitle) Key")
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .font(font)
            .foregroundStyle(sidebarAccent)
        }
        .accessibilityIdentifier(provider == .gemini ? "aiSidebar.getGeminiKeyLink" : "aiSidebar.getPortalKeyLink")
    }

    private var onboardingAdvancedSettingsButton: some View {
        Button {
            isPresentingSettings = true
        } label: {
            Text("高级设置…")
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("aiSidebar.openSettings")
    }

    private var inlineAPIConfigCard: some View {
        let provider = controller.configuration.provider
        let keySource = controller.apiKeySource(for: provider)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("配置 \(provider.title) API", systemImage: "key.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isEditingInlineAPI = false
                    }
                } label: {
                    Text("收起")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryText)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.inlineCloseConfig")
            }

            inlineProviderStrip

            // 1. API Key 输入
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("API Key")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if keySource == .keychain {
                        Label("已保存至钥匙串", systemImage: "checkmark.shield.fill")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.green)
                            .lineLimit(1)
                    } else if keySource == .localBuildConfig {
                        Text("已加载本机配置")
                            .font(.caption2)
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                }

                HStack(spacing: 6) {
                    Group {
                        if isInlineKeyVisible {
                            TextField(
                                provider.requiresAPIKey ? "粘贴 \(provider.shortTitle) API Key（如 sk-...）" : "可选（本地服务可留空）",
                                text: $inlineAPIKeyInput
                            )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                            .accessibilityLabel("API Key")
                            .accessibilityIdentifier("aiSidebar.inlineAPIKey")
                        } else {
                            SecureField(
                                provider.requiresAPIKey ? "粘贴 \(provider.shortTitle) API Key（如 sk-...）" : "可选（本地服务可留空）",
                                text: $inlineAPIKeyInput
                            )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.footnote, design: .monospaced))
                            .accessibilityLabel("API Key")
                            .accessibilityIdentifier("aiSidebar.inlineAPIKey")
                        }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .onChange(of: inlineAPIKeyInput) { _, _ in
                        isInlineKeyDirty = true
                    }

                    Button {
                        isInlineKeyVisible.toggle()
                    } label: {
                        Image(systemName: isInlineKeyVisible ? "eye.slash" : "eye")
                            .font(.system(size: 12.5))
                            .foregroundStyle(secondaryText)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isInlineKeyVisible ? "隐藏密钥" : "显示密钥")

                    Button {
                        if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !clip.isEmpty {
                            inlineAPIKeyInput = clip
                            isInlineKeyDirty = true
                        }
                    } label: {
                        Text("粘贴")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(sidebarAccent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(sidebarAccent.opacity(0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSidebar.inlinePasteKey")
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(sidebarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(hairlineDivider, lineWidth: 0.9)
                }
            }

            // 2. Base URL 输入（直摆明面，方便中转与自定义网关）
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Base URL")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if inlineBaseURLInput.trimmingCharacters(in: .whitespacesAndNewlines) != provider.defaultBaseURL {
                        Button("恢复默认") {
                            inlineBaseURLInput = provider.defaultBaseURL
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(sidebarAccent)
                        .buttonStyle(.plain)
                        .fixedSize(horizontal: true, vertical: false)
                    }
                }

                TextField(provider.defaultBaseURL, text: $inlineBaseURLInput)
                    .font(.system(.caption, design: .monospaced))
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .frame(minWidth: 0, maxWidth: .infinity)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(sidebarBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(hairlineDivider, lineWidth: 0.9)
                    }
                    .accessibilityIdentifier("aiSidebar.inlineBaseURL")
            }

            if provider == .custom {
                Picker("协议", selection: $inlineAPIFormat) {
                    ForEach(AIAPIFormat.allCases) { fmt in
                        Text(fmt.title).tag(fmt)
                    }
                }
                .pickerStyle(.segmented)
            }

            if let result = inlineTestResult {
                switch result {
                case .success(let ms, _):
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text("连接成功 · \(ms) ms")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    }
                    .accessibilityIdentifier("aiSidebar.inlineTestResult.success")
                case .failure(let msg):
                    HStack(alignment: .top, spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(msg)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityIdentifier("aiSidebar.inlineTestResult.failure")
                }
            }

            HStack(spacing: 8) {
                Button {
                    runInlineConnectionTest()
                } label: {
                    HStack(spacing: 5) {
                        if isRunningInlineTest || controller.isTestingConnection {
                            ProgressView().controlSize(.mini)
                            Text("测试中…")
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                            Text("测试连接")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .foregroundStyle(sidebarAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(sidebarAccent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .disabled(isRunningInlineTest || controller.isTestingConnection)
                .accessibilityIdentifier("aiSidebar.inlineTestConnection")

                Button {
                    saveInlineAPISettings(closeOnSuccess: true)
                } label: {
                    Text("保存并启用")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(primaryButtonFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.inlineSaveAPI")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    if let portalURL = provider.apiKeyURL {
                        portalKeyLink(provider: provider, url: portalURL, font: .caption2.weight(.medium))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Spacer(minLength: 6)
                    inlineConfigFooterActions(provider: provider, keySource: keySource)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 8) {
                    if let portalURL = provider.apiKeyURL {
                        portalKeyLink(provider: provider, url: portalURL, font: .caption2.weight(.medium))
                    }
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        inlineConfigFooterActions(provider: provider, keySource: keySource)
                    }
                }
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(sidebarAccent.opacity(0.28), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSidebar.inlineAPICard")
    }

    private func inlineConfigFooterActions(provider: AIProviderPreset, keySource: AIAPIKeySource) -> some View {
        HStack(spacing: 12) {
            if keySource == .keychain {
                Button("清除 Key", role: .destructive) {
                    controller.clearAPIKey(for: provider)
                    inlineAPIKeyInput = ""
                    isInlineKeyDirty = false
                    inlineTestResult = nil
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.red)
                .buttonStyle(.plain)
            }

            Button {
                isPresentingSettings = true
            } label: {
                Text("高级设置…")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(secondaryText)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aiSidebar.openSettings")
        }
    }

    // MARK: - 空状态：克制欢迎态

    private var welcomeEmptyState: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(sidebarAccent)
                    .frame(width: 40, height: 40)
                    .background(sidebarAccent.opacity(0.12), in: Circle())

                Text("有什么可以帮你的？")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(primaryText)

                Text("选中 PDF 文字可直接翻译或解释，也可针对当前页提问")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 20)

            VStack(spacing: 0) {
                welcomeActionRow(
                    icon: "doc.text.magnifyingglass",
                    title: "总结本页核心要点",
                    isLoading: activeQuickAction == .summarizePage,
                    identifier: "aiSidebar.quick.summarizePage"
                ) {
                    runPageQuickAction(.summarizePage)
                }

                Divider().padding(.leading, 38).opacity(0.5)

                welcomeActionRow(
                    icon: "globe",
                    title: "翻译本页为\(controller.configuration.targetLanguage)",
                    isLoading: activeQuickAction == .translatePage,
                    identifier: "aiSidebar.quick.translatePage"
                ) {
                    runPageQuickAction(.translatePage)
                }

                Divider().padding(.leading, 38).opacity(0.5)

                welcomeActionRow(
                    icon: "rectangle.stack.badge.plus",
                    title: "根据本页生成复习闪卡",
                    isLoading: activeQuickAction == .generateFlashcard,
                    identifier: "aiSidebar.quick.flashcard"
                ) {
                    runPageQuickAction(.generateFlashcard)
                }

                Divider().padding(.leading, 38).opacity(0.5)

                welcomeActionRow(
                    icon: "camera.viewfinder",
                    title: "附带本页截图推导公式",
                    subtitle: allowsImageAttachment ? nil : visionUnsupportedShortReason,
                    isLoading: isCapturingScreenshot,
                    identifier: "aiSidebar.quick.attachScreenshot"
                ) {
                    if allowsImageAttachment {
                        attachPageScreenshotAndPrefill("请结合本页截图，逐步推导并解释其中的核心公式与关键步骤。")
                    } else {
                        presentVisionUnsupportedHint()
                    }
                }
            }
            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(hairlineDivider, lineWidth: 0.75)
            }
        }
    }

    private func welcomeActionRow(
        icon: String,
        title: String,
        subtitle: String? = nil,
        isLoading: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if isLoading {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(subtitle == nil ? sidebarAccent : secondaryText)
                    }
                }
                .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(subtitle == nil ? primaryText : secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    if let subtitle {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(Color.orange)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tertiaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(controller.isStreaming || activeQuickAction != nil || isCapturingScreenshot)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 消息渲染行

    @ViewBuilder
    private func messageRow(_ message: AIMessage) -> some View {
        switch message.role {
        case .user:
            userMessageBubble(message)
        case .assistant:
            AIAssistantMessageView(
                message: message,
                fallbackModelName: controller.configuration.model,
                accentColor: sidebarAccent,
                isStreaming: controller.isStreaming,
                isPinnedAsMarginNote: callbacks.isMessagePinnedAsMarginNote(message.id),
                isHighlighted: pulsingMessageID == message.id,
                onPinMarginNote: {
                    let sourceQuote = controller.sourceQuote(forAssistantMessageID: message.id)
                    let request = AIMarginNotePinRequest(
                        conversationID: controller.activeConversationID,
                        assistantMessageID: message.id,
                        quotedText: sourceQuote?.text ?? "",
                        contentMarkdown: message.content,
                        modelName: message.modelName ?? controller.configuration.model,
                        anchor: sourceQuote?.anchor
                    )
                    return callbacks.onPinMarginNote(request)
                },
                onFocusMarginNote: {
                    callbacks.onFocusMarginNoteInEditor(message.id)
                },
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

    /// 将内置快捷指令长模板折叠为简洁可读标签，避免用户气泡堆满系统提示词模板；
    /// 实际发送给模型的完整提示词保持不变。
    static func displayContent(for message: AIMessage) -> String {
        let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("请将以下内容翻译为") {
            return "翻译选中内容"
        }
        if trimmed.hasPrefix("请结合上下文用") && trimmed.contains("清晰解释这段内容") {
            return "解释选中内容"
        }
        if trimmed.hasPrefix("请用简体中文概括本页的核心观点") {
            return "总结本页要点"
        }
        if trimmed.hasPrefix("请将本页内容翻译为") {
            return "翻译本页内容"
        }
        if trimmed.hasPrefix("请仅根据本页材料生成一张精炼的复习闪卡")
            || trimmed.hasPrefix("请根据材料或上文对话生成一张精炼的复习闪卡") {
            return "生成复习闪卡"
        }
        return trimmed
    }

    private func userMessageBubble(_ message: AIMessage) -> some View {
        let displayText = Self.displayContent(for: message)
        return HStack {
            Spacer(minLength: 32)

            VStack(alignment: .leading, spacing: 6) {
                if let quote = message.quote {
                    HStack(alignment: .top, spacing: 7) {
                        Capsule()
                            .fill(sidebarAccent.opacity(0.85))
                            .frame(width: 2)

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(quote.sourceBadge)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(secondaryText)
                            Text(quote.compactPreview)
                                .font(.caption)
                                .foregroundStyle(primaryText.opacity(0.84))
                                .lineLimit(2)
                        }
                    }
                    .padding(.vertical, 1)
                }

                if message.hasImageAttachment {
                    Label("附带本页截图", systemImage: "photo")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(sidebarAccent)
                }

                if !displayText.isEmpty {
                    Text(displayText)
                        .font(.subheadline)
                        .foregroundStyle(primaryText)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 10)
            .background(userBubbleFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: - 无边框流式输出区

    private var streamingAssistantBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(sidebarAccent)
                Text(Self.compactModelName(controller.configuration.model))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(tertiaryText)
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 整页操作分类错误条、视觉能力提示与轻提示

    private var visionUnsupportedShortReason: String {
        switch controller.modelVisionCapability {
        case .supported:
            return ""
        case .unsupported:
            return "当前模型不支持图片输入"
        case .unknown:
            return "当前模型识图能力未知"
        }
    }

    private var visionCapabilityBanner: some View {
        let modelLabel = Self.compactModelName(controller.configuration.model)
        let titleText = controller.modelVisionCapability == .unsupported
            ? "当前模型不支持图片输入"
            : "无法确认当前模型是否支持图片"
        let detailText = "「\(controller.configuration.provider.shortTitle) · \(modelLabel)」暂未确认支持识图。请切换支持多模态图片的模型，或仅用纯文本提问。"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "eye.slash.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.orange)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(titleText)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(primaryText)
                    Text(detailText)
                        .font(.caption2)
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        showingVisionUnsupportedHint = false
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭识图提示")
            }

            HStack(spacing: 8) {
                Button {
                    showingVisionUnsupportedHint = false
                    isPresentingSettings = true
                } label: {
                    Label("切换支持图片的模型", systemImage: "slider.horizontal.3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(primaryButtonFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.vision.switchModel")

                if controller.pendingImage != nil {
                    Button {
                        controller.pendingImage = nil
                        showingVisionUnsupportedHint = false
                    } label: {
                        Text("移除截图改用纯文本")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(sidebarAccent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5.5)
                            .background(sidebarAccent.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSidebar.vision.useTextOnly")
                }
            }
        }
        .padding(11)
        .background(
            Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSidebar.visionCapabilityBanner")
    }

    private func pageActionFailureBanner(_ context: AIPageActionRetryContext) -> some View {
        let presentation = AIPageActionFailurePresentation.make(
            context: context,
            currentPageID: callbacks.currentPageIDProvider(),
            visionCapability: controller.modelVisionCapability,
            needsAPIKeySetup: needsAPIKeySetup
        )
        let accentTint: Color = presentation.isWarning ? .orange : .red

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: presentation.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accentTint)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(presentation.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(primaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(presentation.detail)
                        .font(.caption2)
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                Button {
                    controller.clearError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭错误提示")
                .accessibilityIdentifier("aiSidebar.pageFailure.dismiss")
            }

            // 切页提醒与快捷返回原页按钮
            if presentation.isOnDifferentPage {
                Button {
                    callbacks.onJumpToPage(context.originPageID)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("返回原页（第 \(context.originPageNumber) 页）")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(sidebarAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(sidebarAccent.opacity(0.13), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.pageFailure.jumpOrigin")
            }

            // 针对 6 类错误的精准处理入口
            HStack(spacing: 8) {
                ForEach(presentation.actions) { option in
                    pageFailureActionButton(option, context: context, tint: accentTint)
                }
            }
        }
        .padding(12)
        .background(
            accentTint.opacity(colorScheme == .dark ? 0.14 : 0.075),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accentTint.opacity(0.24), lineWidth: 0.8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSidebar.pageFailureBanner")
    }

    @ViewBuilder
    private func pageFailureActionButton(
        _ option: AIPageActionFailurePresentation.ActionOption,
        context: AIPageActionRetryContext,
        tint: Color
    ) -> some View {
        switch option.kind {
        case .retry:
            Button {
                controller.retryPageQuickAction(currentPageID: callbacks.currentPageIDProvider()) { originPageID in
                    callbacks.onJumpToPage(originPageID)
                }
            } label: {
                Label(option.title, systemImage: option.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(tint.opacity(0.88), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(controller.isStreaming)
            .accessibilityIdentifier("aiSidebar.retry")

        case .attachScreenshot:
            Button {
                if callbacks.currentPageIDProvider() != context.originPageID {
                    callbacks.onJumpToPage(context.originPageID)
                } else if allowsImageAttachment {
                    controller.requestPageQuickActionWithAttachment(context.action)
                } else {
                    presentVisionUnsupportedHint()
                }
            } label: {
                Label(option.title, systemImage: option.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(option.isPrimary ? .white : sidebarAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        option.isPrimary ? primaryButtonFill : sidebarAccent.opacity(0.13),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .disabled(controller.isStreaming)
            .accessibilityIdentifier("aiSidebar.pageFailure.attachScreenshot")

        case .fallbackTextOnly:
            Button {
                controller.fallbackPendingPageActionToTextOnly()
            } label: {
                Label(option.title, systemImage: option.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(sidebarAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(sidebarAccent.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(controller.isStreaming)
            .accessibilityIdentifier("aiSidebar.pageFailure.textOnly")

        case .switchModel:
            Button {
                isPresentingSettings = true
            } label: {
                Label(option.title, systemImage: option.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(option.isPrimary ? .white : sidebarAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        option.isPrimary ? primaryButtonFill : sidebarAccent.opacity(0.13),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aiSidebar.pageFailure.switchModel")

        case .configureAPI:
            Button {
                withAnimation(.spring(duration: 0.22)) {
                    openInlineAPIConfig()
                }
            } label: {
                Label(option.title, systemImage: option.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(sidebarAccent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(sidebarAccent.opacity(0.13), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aiSidebar.pageFailure.configureAPI")
        }
    }

    private func inlineErrorBanner(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.red)
                    .padding(.top, 1)

                Text(message)
                    .font(.caption)
                    .foregroundStyle(primaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                Button {
                    controller.clearError()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭错误提示")
            }

            HStack(spacing: 10) {
                if controller.canRetryLastMessage {
                    Button {
                        controller.retryLastMessage()
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.86), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSidebar.retry")
                }

                if needsAPIKeySetup {
                    Button {
                        withAnimation(.spring(duration: 0.22)) {
                            openInlineAPIConfig()
                        }
                    } label: {
                        Text("配置 API")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(sidebarAccent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(12)
        .background(
            Color.red.opacity(colorScheme == .dark ? 0.14 : 0.07),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
    }

    private func transientNoticeBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundStyle(sidebarAccent)
            Text(text)
                .font(.caption)
                .foregroundStyle(secondaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Codex 风格双层悬浮对话框（输入框 + 对话框内嵌模型选择器）

    private var composerArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let quote = controller.pendingQuote {
                pendingQuoteCard(quote)
            }

            if let image = controller.pendingImage {
                pendingImageCard(image)
            }

            VStack(alignment: .leading, spacing: 8) {
                TextField("向 \(controller.configuration.provider.shortTitle) 提问…", text: draftBinding, axis: .vertical)
                    .font(.subheadline)
                    .lineLimit(1...6)
                    .padding(.horizontal, 4)
                    .padding(.top, 4)
                    .accessibilityLabel("AI 对话输入框")
                    .accessibilityIdentifier("aiSidebar.input")

                HStack(alignment: .center, spacing: 6) {
                    composerQuickMenu

                    composerModelMenu

                    if needsAPIKeySetup {
                        Button {
                            withAnimation(.spring(duration: 0.22)) {
                                openInlineAPIConfig()
                            }
                        } label: {
                            HStack(spacing: 3.5) {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 5.5, height: 5.5)
                                Text("未配 API")
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Color.orange)
                            .padding(.horizontal, 8)
                            .frame(height: 26)
                            .background(Color.orange.opacity(0.13), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("aiSidebar.composer.configureAPI")
                    }

                    Spacer(minLength: 4)

                    if controller.isStreaming {
                        Button {
                            controller.stopStreaming()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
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
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(canSend ? Color.white : tertiaryText)
                                .frame(width: 28, height: 28)
                                .background(
                                    canSend
                                        ? primaryButtonFill
                                        : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)),
                                    in: Circle()
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSend)
                        .accessibilityLabel("发送消息")
                        .accessibilityIdentifier("aiSidebar.send")
                    }
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(hairlineDivider, lineWidth: 0.85)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("aiSidebar.composerCard")
        }
        .padding(.horizontal, 14)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    /// Codex 风格对话框内嵌模型选择胶囊。
    private var composerModelMenu: some View {
        Menu {
            Section("\(controller.configuration.provider.shortTitle) 模型") {
                ForEach(
                    controller.configuration.availableModels(
                        including: controller.fetchedModels(for: controller.configuration.provider)
                    ),
                    id: \.self
                ) { modelName in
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

            Divider()

            Button {
                refreshModelsFromMenu()
            } label: {
                Label(
                    controller.isFetchingModels ? "正在刷新模型列表…" : "从接口刷新可用模型",
                    systemImage: "arrow.clockwise"
                )
            }
            .disabled(controller.isFetchingModels)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(sidebarAccent)

                Text(Self.compactModelName(controller.configuration.model))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(tertiaryText)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .tint(primaryText)
        .accessibilityLabel("选择模型，当前为 \(Self.compactModelName(controller.configuration.model))")
        .accessibilityIdentifier("aiSidebar.modelMenu")
    }

    /// 底部输入框左侧统一「+」菜单：收纳本页快捷指令与附带截图，保持顶部零杂乱。
    private var composerQuickMenu: some View {
        Menu {
            Button {
                if allowsImageAttachment {
                    attachPageScreenshot()
                } else {
                    presentVisionUnsupportedHint()
                }
            } label: {
                if allowsImageAttachment {
                    Label(
                        controller.pendingImage != nil ? "重新捕获本页截图" : "附带本页截图",
                        systemImage: "camera.viewfinder"
                    )
                } else {
                    Label(
                        "附带本页截图（\(visionUnsupportedShortReason)）",
                        systemImage: "eye.slash"
                    )
                }
            }

            if !allowsImageAttachment {
                Button {
                    isPresentingSettings = true
                } label: {
                    Label("切换支持图片的模型…", systemImage: "slider.horizontal.3")
                }
            }

            Divider()

            Button {
                runPageQuickAction(.summarizePage)
            } label: {
                Label("总结本页", systemImage: AIQuickAction.summarizePage.systemImage)
            }
            .accessibilityIdentifier("aiSidebar.menu.summarizePage")
            .disabled(controller.isStreaming || activeQuickAction != nil)

            Button {
                runPageQuickAction(.translatePage)
            } label: {
                Label("翻译本页", systemImage: AIQuickAction.translatePage.systemImage)
            }
            .accessibilityIdentifier("aiSidebar.menu.translatePage")
            .disabled(controller.isStreaming || activeQuickAction != nil)

            Button {
                runPageQuickAction(.generateFlashcard)
            } label: {
                Label("生成闪卡", systemImage: AIQuickAction.generateFlashcard.systemImage)
            }
            .accessibilityIdentifier("aiSidebar.menu.flashcard")
            .disabled(controller.isStreaming || activeQuickAction != nil)

            Menu {
                ForEach([AIQuickAction.summarizePage, .translatePage, .generateFlashcard]) { action in
                    Button {
                        controller.requestPageQuickActionWithAttachment(action)
                    } label: {
                        Label(action.title, systemImage: action.systemImage)
                    }
                    .accessibilityIdentifier("aiSidebar.attach.\(action.rawValue)")
                }
            } label: {
                Label("附图处理本页…", systemImage: "doc.text.image")
            }
            .accessibilityIdentifier("aiSidebar.menu.withAttachment")
            .disabled(controller.isStreaming || activeQuickAction != nil)
        } label: {
            Group {
                if isCapturingScreenshot || activeQuickAction != nil {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: controller.pendingImage != nil ? "photo.fill" : "plus")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(controller.pendingImage != nil ? sidebarAccent : secondaryText)
                }
            }
            .frame(width: 30, height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .tint(primaryText)
        .disabled(isCapturingScreenshot)
        .accessibilityLabel("页面快捷操作与截图")
        .accessibilityIdentifier("aiSidebar.composer.actions")
    }

    private func pendingQuoteCard(_ quote: AIQuoteContext) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Capsule()
                .fill(sidebarAccent)
                .frame(width: 2.5, height: 26)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(quote.sourceBadge)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(secondaryText)
                Text(quote.compactPreview)
                    .font(.caption)
                    .foregroundStyle(primaryText.opacity(0.85))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                controller.pendingQuote = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除引用")
            .accessibilityIdentifier("aiSidebar.removePendingQuote")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func pendingImageCard(_ attachment: AIImageAttachment) -> some View {
        HStack(spacing: 10) {
            if let uiImage = UIImage(data: attachment.jpegData) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 36, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                Image(systemName: "photo")
                    .foregroundStyle(sidebarAccent)
                    .frame(width: 36, height: 36)
                    .background(sidebarAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 1.5) {
                Text(attachment.label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                if allowsImageAttachment {
                    Text("\(max(1, attachment.jpegData.count / 1024)) KB")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(tertiaryText)
                } else {
                    Text("\(visionUnsupportedShortReason)，请切换模型或移除")
                        .font(.caption2)
                        .foregroundStyle(Color.orange)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            if !allowsImageAttachment {
                Button {
                    isPresentingSettings = true
                } label: {
                    Text("切模型")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(sidebarAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3.5)
                        .background(sidebarAccent.opacity(0.13), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("aiSidebar.pendingImage.switchModel")
            }

            Button {
                controller.pendingImage = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除页面截图")
            .accessibilityIdentifier("aiSidebar.removePendingImage")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(elevatedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 交互动作

    private func selectProviderOnPage(_ preset: AIProviderPreset) {
        if preset != controller.configuration.provider {
            controller.switchProvider(preset)
        }
        inlineTestResult = nil
        if isEditingInlineAPI {
            syncInlineDraftFromController()
        }
    }

    private func openInlineAPIConfig() {
        syncInlineDraftFromController()
        inlineTestResult = nil
        isEditingInlineAPI = true
    }

    private func syncInlineDraftFromController() {
        let cfg = controller.configuration
        inlineBaseURLInput = cfg.baseURL
        inlineAPIFormat = cfg.apiFormat
        let source = controller.apiKeySource(for: cfg.provider)
        inlineAPIKeyInput = source == .keychain ? controller.apiKey(for: cfg.provider) : ""
        isInlineKeyDirty = false
    }

    private func saveInlineAPISettings(closeOnSuccess: Bool) {
        var cfg = controller.configuration
        let trimmedURL = inlineBaseURLInput.trimmingCharacters(in: .whitespacesAndNewlines)
        cfg.baseURL = trimmedURL.isEmpty ? cfg.provider.defaultBaseURL : trimmedURL
        if cfg.provider == .custom {
            cfg.apiFormat = inlineAPIFormat
        }
        let keyToSave: String? = isInlineKeyDirty ? inlineAPIKeyInput : nil
        controller.saveSettings(configuration: cfg, apiKey: keyToSave)
        isInlineKeyDirty = false
        if closeOnSuccess {
            withAnimation(.easeInOut(duration: 0.18)) {
                isEditingInlineAPI = false
            }
            showTransientNotice("\(cfg.provider.shortTitle) API 配置已保存")
        }
    }

    private func runInlineConnectionTest() {
        guard !isRunningInlineTest, !controller.isTestingConnection else { return }
        saveInlineAPISettings(closeOnSuccess: false)
        isRunningInlineTest = true
        inlineTestResult = nil
        Task { @MainActor in
            let res = await controller.testConnection()
            inlineTestResult = res
            if case .success = res {
                _ = await controller.refreshAvailableModels()
            }
            isRunningInlineTest = false
        }
    }

    private func refreshModelsFromMenu() {
        Task { @MainActor in
            let result = await controller.refreshAvailableModels()
            switch result {
            case .success(let models):
                showTransientNotice("已刷新 \(models.count) 个可用模型")
            case .failure(let err):
                showTransientNotice(err.localizedDescription)
            }
        }
    }

    private func runPageQuickAction(_ action: AIQuickAction) {
        guard !controller.isStreaming, activeQuickAction == nil else { return }
        controller.triggerQuickAction(action, quote: nil, pageContext: nil)
    }

    private func presentVisionUnsupportedHint() {
        withAnimation(.spring(duration: 0.22)) {
            showingVisionUnsupportedHint = true
        }
    }

    private func attachPageScreenshot() {
        guard allowsImageAttachment else {
            presentVisionUnsupportedHint()
            return
        }
        guard !isCapturingScreenshot else { return }
        isCapturingScreenshot = true
        let pageID = callbacks.currentPageIDProvider()
        let conversationID = controller.activeConversationID
        screenshotTask = Task { @MainActor in
            let material = await callbacks.onRequestPageMaterial(true)
            guard !Task.isCancelled else { return }
            isCapturingScreenshot = false
            guard conversationID == controller.activeConversationID, pageID == callbacks.currentPageIDProvider() else { return }
            if let snapshot = material.snapshot, snapshot.pageID == pageID,
               let jpegData = snapshot.screenshotJPEGData, UIImage(data: jpegData) != nil {
                controller.pendingImage = AIImageAttachment(
                    jpegData: jpegData, label: "第 \(snapshot.pageNumber) 页截图", pageNumber: snapshot.pageNumber,
                    pageID: snapshot.pageID, notebookName: snapshot.notebookName,
                    mayContainAnnotations: snapshot.mayContainAnnotations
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

// MARK: - 无边框文档流 AI 回复视图（Markdown/LaTeX 正文 + 轻量化操作行）

private struct AIAssistantMessageView: View {
    let message: AIMessage
    let fallbackModelName: String
    let accentColor: Color
    let isStreaming: Bool
    let isPinnedAsMarginNote: Bool
    let isHighlighted: Bool
    let onPinMarginNote: () -> Bool
    let onFocusMarginNote: () -> Void
    let onInsertNote: () -> Bool
    let onInsertFlashcard: () -> Bool
    let onRegenerate: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var copyFeedback = false
    @State private var pinFeedback: ActionFeedback = .idle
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

    private var subtleInk: Color {
        colorScheme == .dark ? Color.white.opacity(0.48) : Color.secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 5) {
                Image(systemName: message.isError ? "exclamationmark.circle.fill" : "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(message.isError ? Color.red : accentColor.opacity(0.85))

                Text(modelBadgeText)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(subtleInk)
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

            actionRow
                .padding(.top, 2)
        }
        .padding(.horizontal, isHighlighted ? 8 : 0)
        .padding(.vertical, isHighlighted ? 8 : 0)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isHighlighted ? accentColor.opacity(colorScheme == .dark ? 0.16 : 0.09) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isHighlighted ? accentColor.opacity(colorScheme == .dark ? 0.55 : 0.40) : .clear,
                    lineWidth: 1
                )
        )
        .animation(.easeInOut(duration: 0.25), value: isHighlighted)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionRow: some View {
        HStack(spacing: 9) {
            ghostActionButton(
                title: copyFeedback ? "已复制" : "复制",
                systemImage: copyFeedback ? "checkmark" : "doc.on.doc",
                tint: copyFeedback ? .green : subtleInk,
                identifier: "aiMessage.copy"
            ) {
                UIPasteboard.general.string = message.content
                flashCopyFeedback()
            }

            ghostActionButton(
                title: pinFeedbackTitle,
                systemImage: pinFeedbackIcon,
                tint: pinButtonTint,
                identifier: "aiMessage.pinMarginNote"
            ) {
                if isPinnedAsMarginNote {
                    onFocusMarginNote()
                } else {
                    let pinned = onPinMarginNote()
                    flashActionFeedback(pinned ? .success : .unavailable) { pinFeedback = $0 }
                }
            }

            ghostActionButton(
                title: noteFeedbackTitle,
                systemImage: noteFeedbackIcon,
                tint: feedbackTint(noteFeedback),
                identifier: "aiMessage.insertNote"
            ) {
                let inserted = onInsertNote()
                flashActionFeedback(inserted ? .success : .unavailable) { noteFeedback = $0 }
            }

            ghostActionButton(
                title: flashcardFeedbackTitle,
                systemImage: flashcardFeedbackIcon,
                tint: feedbackTint(flashcardFeedback),
                identifier: "aiMessage.insertFlashcard"
            ) {
                let inserted = onInsertFlashcard()
                flashActionFeedback(inserted ? .success : .unavailable) { flashcardFeedback = $0 }
            }

            Spacer(minLength: 0)

            Button(action: onRegenerate) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(subtleInk)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isStreaming)
            .opacity(isStreaming ? 0.35 : 1)
            .accessibilityLabel("重新生成")
            .accessibilityIdentifier("aiMessage.regenerate")
        }
    }

    private var pinFeedbackTitle: String {
        if isPinnedAsMarginNote { return "已固定" }
        switch pinFeedback {
        case .idle: return "固定页边"
        case .success: return "已固定"
        case .unavailable: return "不可固定"
        }
    }

    private var pinFeedbackIcon: String {
        if isPinnedAsMarginNote { return "pin.fill" }
        switch pinFeedback {
        case .idle: return "pin"
        case .success: return "pin.fill"
        case .unavailable: return "lock.fill"
        }
    }

    private var pinButtonTint: Color {
        if isPinnedAsMarginNote { return accentColor }
        return feedbackTint(pinFeedback)
    }

    private var noteFeedbackTitle: String {
        switch noteFeedback {
        case .idle: return "插为批注"
        case .success: return "已插入"
        case .unavailable: return "只读"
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
        case .unavailable: return "不可写"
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
        case .idle: return subtleInk
        case .success: return .green
        case .unavailable: return .orange
        }
    }

    private func ghostActionButton(
        title: String,
        systemImage: String,
        tint: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .fixedSize(horizontal: true, vertical: false)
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
                    .frame(width: 4.5, height: 4.5)
                    .opacity(pulse ? 0.9 : 0.22)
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
                .fill(Color.primary.opacity(shimmer ? 0.12 : 0.05))
                .frame(width: max(48, proxy.size.width * widthRatio), height: 9)
        }
        .frame(height: 9)
    }
}

private struct AIStreamingCursorView: View {
    let accentColor: Color
    @State private var visible = true

    var body: some View {
        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
            .fill(accentColor)
            .frame(width: 5, height: 14)
            .opacity(visible ? 0.88 : 0.18)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.55).repeatForever(autoreverses: true)) {
                    visible = false
                }
            }
    }
}

// MARK: - 整页快捷操作 6 类错误展示模型（纯逻辑，便于单元测试覆盖）

struct AIPageActionFailurePresentation: Equatable {
    enum ActionKind: Equatable {
        case retry
        case attachScreenshot
        case fallbackTextOnly
        case switchModel
        case configureAPI
    }

    struct ActionOption: Identifiable, Equatable {
        let id: String
        let kind: ActionKind
        let title: String
        let systemImage: String
        let isPrimary: Bool
    }

    let title: String
    let detail: String
    let icon: String
    let isWarning: Bool
    let isOnDifferentPage: Bool
    let actions: [ActionOption]

    static func make(
        context: AIPageActionRetryContext,
        currentPageID: UUID?,
        visionCapability: AIModelVisionCapability,
        needsAPIKeySetup: Bool
    ) -> AIPageActionFailurePresentation {
        let isOnDifferentPage = currentPageID != nil && currentPageID != context.originPageID
        switch context.failureReason {
        case .pageUnreadable(let detail):
            let resolvedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "当前页面暂不可读取，请确认文档状态后重试。"
                : detail
            return AIPageActionFailurePresentation(
                title: "无法读取第 \(context.originPageNumber) 页",
                detail: resolvedDetail,
                icon: "doc.questionmark.fill",
                isWarning: false,
                isOnDifferentPage: isOnDifferentPage,
                actions: [
                    ActionOption(id: "retry", kind: .retry, title: "重试", systemImage: "arrow.clockwise", isPrimary: true)
                ]
            )

        case .noUsableBodyText(let pageNumber):
            var actions: [ActionOption] = []
            if visionCapability.allowsImageInput {
                actions.append(
                    ActionOption(
                        id: "attach",
                        kind: .attachScreenshot,
                        title: "附带本页截图",
                        systemImage: "camera.viewfinder",
                        isPrimary: true
                    )
                )
            } else {
                actions.append(
                    ActionOption(
                        id: "switchModel",
                        kind: .switchModel,
                        title: "切换支持图片的模型",
                        systemImage: "slider.horizontal.3",
                        isPrimary: true
                    )
                )
            }
            actions.append(
                ActionOption(id: "retry", kind: .retry, title: "重试", systemImage: "arrow.clockwise", isPrimary: false)
            )
            return AIPageActionFailurePresentation(
                title: "第 \(pageNumber) 页未提取到可用正文",
                detail: "该页可能为纯图像、手绘或空白页。您可以附带页面截图交由多模态模型处理，或切换页面后再试。",
                icon: "text.magnifyingglass",
                isWarning: true,
                isOnDifferentPage: isOnDifferentPage,
                actions: actions
            )

        case .ocrFailed(let detail):
            let resolvedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "扫描页文字识别未能完成，您可以重试识别，或改用页面截图发送给视觉模型。"
                : detail
            var actions: [ActionOption] = [
                ActionOption(id: "retry", kind: .retry, title: "重试识别", systemImage: "arrow.clockwise", isPrimary: true)
            ]
            if visionCapability.allowsImageInput {
                actions.append(
                    ActionOption(
                        id: "attach",
                        kind: .attachScreenshot,
                        title: "附带截图继续",
                        systemImage: "camera.viewfinder",
                        isPrimary: false
                    )
                )
            } else {
                actions.append(
                    ActionOption(
                        id: "switchModel",
                        kind: .switchModel,
                        title: "切换视觉模型",
                        systemImage: "slider.horizontal.3",
                        isPrimary: false
                    )
                )
            }
            return AIPageActionFailurePresentation(
                title: "页面文字识别（OCR）失败",
                detail: resolvedDetail,
                icon: "doc.viewfinder.fill",
                isWarning: false,
                isOnDifferentPage: isOnDifferentPage,
                actions: actions
            )

        case .screenshotFailed(let detail):
            let resolvedDetail = detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "未能生成当前页截图，您可以重试截图，或改用纯文本继续。"
                : detail
            return AIPageActionFailurePresentation(
                title: "页面截图生成失败",
                detail: resolvedDetail,
                icon: "camera.badge.ellipsis",
                isWarning: false,
                isOnDifferentPage: isOnDifferentPage,
                actions: [
                    ActionOption(id: "retry", kind: .retry, title: "重试截图", systemImage: "arrow.clockwise", isPrimary: true),
                    ActionOption(id: "textOnly", kind: .fallbackTextOnly, title: "改用纯文本", systemImage: "doc.plaintext", isPrimary: false)
                ]
            )

        case .modelUnsupportedImage(let model, let provider, let hasTextFallback):
            var actions: [ActionOption] = [
                ActionOption(
                    id: "switchModel",
                    kind: .switchModel,
                    title: "切换模型",
                    systemImage: "slider.horizontal.3",
                    isPrimary: true
                )
            ]
            if hasTextFallback {
                actions.append(
                    ActionOption(
                        id: "textOnly",
                        kind: .fallbackTextOnly,
                        title: "改用纯文本",
                        systemImage: "doc.plaintext",
                        isPrimary: false
                    )
                )
            }
            if visionCapability.allowsImageInput {
                actions[0] = ActionOption(id: "retry", kind: .retry, title: "重新预览", systemImage: "arrow.clockwise", isPrimary: true)
            }
            let modelLabel = EditorAISidebarView.compactModelName(model)
            let unknown = AIConfigurationStore.visionCapability(for: model, provider: provider) == .unknown
            let reason = unknown ? "识图能力未知" : "不支持图片输入"
            return AIPageActionFailurePresentation(
                title: "未发送截图",
                detail: "「\(provider.title) · \(modelLabel)」\(reason)，请切换支持图片的模型\(hasTextFallback ? "，或改用纯文本继续" : "")。",
                icon: "eye.slash.fill",
                isWarning: true,
                isOnDifferentPage: isOnDifferentPage,
                actions: actions
            )

        case .requestFailed(let aiError):
            var actions: [ActionOption] = [
                ActionOption(id: "retry", kind: .retry, title: "重试", systemImage: "arrow.clockwise", isPrimary: true)
            ]
            let needsAuthFix: Bool
            switch aiError {
            case .missingAPIKey, .unauthorized:
                needsAuthFix = true
            default:
                needsAuthFix = needsAPIKeySetup
            }
            if needsAuthFix {
                actions.append(
                    ActionOption(
                        id: "configAPI",
                        kind: .configureAPI,
                        title: "配置 API",
                        systemImage: "key.fill",
                        isPrimary: false
                    )
                )
            }
            return AIPageActionFailurePresentation(
                title: "「\(context.action.title)」请求失败",
                detail: aiError.localizedDescription,
                icon: "exclamationmark.triangle.fill",
                isWarning: false,
                isOnDifferentPage: isOnDifferentPage,
                actions: actions
            )
        }
    }
}

// MARK: - 附图发送前预览确认弹窗

struct AIPageAttachmentConfirmationSheet: View {
    let confirmation: AIPageAttachmentConfirmation
    let accentColor: Color
    let primaryButtonFill: Color
    let onConfirm: () -> Void
    let onFallbackTextOnly: () -> Void
    let onCancel: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var surfaceFill: Color {
        colorScheme == .dark
            ? Color(uiColor: UIColor(red: 0.145, green: 0.157, blue: 0.180, alpha: 1))
            : Color(uiColor: .secondarySystemBackground)
    }

    private var borderStroke: Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08)
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 16) {
                    // 页码与来源摘要
                    HStack(spacing: 8) {
                        Label("第 \(confirmation.pageNumber) 页", systemImage: "doc.text.image")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(accentColor.opacity(0.13), in: Capsule())

                        Text(confirmation.notebookName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 0)

                        Text("\(max(1, confirmation.screenshotJPEGData.count / 1024)) KB")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("aiSidebar.attachmentConfirm.pageInfo")

                    // 真实页面截图预览
                    Group {
                        if let uiImage = UIImage(data: confirmation.screenshotJPEGData) {
                            Image(uiImage: uiImage)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: 260)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "photo")
                                    .font(.system(size: 26))
                                    .foregroundStyle(.secondary)
                                Text("无法解码截图预览")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 160)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity)
                    .background(surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(borderStroke, lineWidth: 0.8)
                    }
                    .accessibilityIdentifier("aiSidebar.attachmentConfirm.preview")

                    // 批注隐私提示
                    if confirmation.mayContainAnnotations {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "pencil.tip.crop.circle.badge.exclamationmark")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.orange)
                                .padding(.top, 1)

                            Text("此截图可能包含当前页上的手写笔迹或文本框批注，请确认不含敏感内容后再发送。")
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.26), lineWidth: 0.8)
                        }
                        .accessibilityIdentifier("aiSidebar.attachmentConfirm.annotationNotice")
                    }

                    // 接收服务商与模型明示
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("接收服务商")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(confirmation.providerTitle)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        Divider().opacity(0.5)
                        HStack {
                            Text("使用模型")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(confirmation.modelName)
                                .font(.system(.caption, design: .monospaced).weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .padding(12)
                    .background(surfaceFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(borderStroke, lineWidth: 0.8)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("aiSidebar.attachmentConfirm.providerInfo")

                    // 操作按钮区
                    VStack(spacing: 10) {
                        Button {
                            onConfirm()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "paperplane.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text("确认并发送")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(primaryButtonFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("aiSidebar.attachmentConfirm.send")

                        if confirmation.hasTextFallback {
                            Button {
                                onFallbackTextOnly()
                            } label: {
                                Text("仅用纯文本继续")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(accentColor)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("aiSidebar.attachmentConfirm.textOnly")
                        }

                        Button(role: .cancel) {
                            onCancel()
                        } label: {
                            Text("取消")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("aiSidebar.attachmentConfirm.cancel")
                    }
                    .padding(.top, 2)
                }
                .padding(18)
            }
            .navigationTitle("发送前确认 · \(confirmation.action.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        onCancel()
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("aiSidebar.attachmentConfirmSheet")
    }
}
