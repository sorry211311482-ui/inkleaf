import SwiftUI

/// 原生 AI 助手设置页（极简 iPadOS 卡片美学，默认聚焦 Google Gemini API Key 与本机用量统计）。
struct AISettingsSheet: View {
    let controller: any AIChatSessionProviding

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    @State private var draftConfig: AIConfiguration = .default
    @State private var apiKeyInput: String = ""
    @State private var apiKeySource: AIAPIKeySource = .none
    @State private var isAPIKeyVisible: Bool = false
    @State private var isAPIKeyDirty: Bool = false
    @State private var isProgrammaticKeyUpdate: Bool = false
    @State private var isAdvancedExpanded: Bool = false
    @State private var hasLoadedInitialState: Bool = false
    @State private var isRunningLocalTest: Bool = false
    @State private var localTestResult: AIConnectionTestResult?
    @State private var isRefreshingModels: Bool = false
    @State private var modelRefreshFeedback: String?
    @State private var modelRefreshIsError: Bool = false
    @State private var didShowSavedBanner: Bool = false
    @State private var savedBannerTask: Task<Void, Never>?

    private static let targetLanguagePresets: [String] = [
        "简体中文",
        "繁體中文",
        "English",
        "日本語"
    ]

    /// 本机环形进度指示器的参考刻度（仅作可视化比例，非服务商官方配额）。
    private static let dailyRequestReferenceCount: Double = 50
    private static let weeklyTokenReferenceCount: Double = 200_000

    init(controller: any AIChatSessionProviding) {
        self.controller = controller
    }

    // MARK: - 格式化辅助

    /// 将估算 Token 数量格式化为紧凑可读字符串（如 `0`、`850`、`12.4K`、`1.5M`）。
    static func formattedTokenCount(_ count: Int) -> String {
        let safeCount = max(0, count)
        if safeCount < 1_000 {
            return "\(safeCount)"
        }
        if safeCount < 1_000_000 {
            if safeCount >= 100_000 {
                let roundedK = Int((Double(safeCount) / 1_000.0).rounded())
                if roundedK >= 1_000 {
                    return "1M"
                }
                return "\(roundedK)K"
            }
            let tenths = Int((Double(safeCount) / 100.0).rounded())
            if tenths % 10 == 0 {
                return "\(tenths / 10)K"
            }
            return "\(tenths / 10).\(tenths % 10)K"
        }
        let tenthsM = Int((Double(safeCount) / 100_000.0).rounded())
        if tenthsM % 10 == 0 {
            return "\(tenthsM / 10)M"
        }
        return "\(tenthsM / 10).\(tenthsM % 10)M"
    }

    // MARK: - 自适应视觉色板

    private var pageBackground: Color {
        Color(uiColor: .systemGroupedBackground)
    }

    private var cardBackground: Color {
        colorScheme == .dark
            ? Color(uiColor: .secondarySystemGroupedBackground)
            : Color.white
    }

    private var cardStrokeColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.10)
            : Color.black.opacity(0.08)
    }

    private var inputBackground: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color(uiColor: .systemBackground)
    }

    private var inputStrokeColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.13)
    }

    private var hairlineDivider: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.07)
    }

    private var primaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.94) : Color(uiColor: .label)
    }

    private var secondaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.62) : Color(uiColor: .secondaryLabel)
    }

    private var tertiaryText: Color {
        colorScheme == .dark ? Color.white.opacity(0.42) : Color(uiColor: .tertiaryLabel)
    }

    private var linkTint: Color {
        colorScheme == .dark
            ? Color(red: 0.44, green: 0.72, blue: 1.0)
            : Color(red: 0.11, green: 0.44, blue: 0.85)
    }

    private var usageRingTrack: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.11)
    }

    private var usageRingTint: Color {
        colorScheme == .dark
            ? Color(red: 0.38, green: 0.78, blue: 0.45)
            : Color(red: 0.34, green: 0.65, blue: 0.36)
    }

    private var pillSelectedBackground: Color {
        colorScheme == .dark
            ? Color(red: 0.27, green: 0.56, blue: 0.94)
            : Color(red: 0.13, green: 0.43, blue: 0.82)
    }

    private var pillUnselectedBackground: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color.black.opacity(0.055)
    }

    // MARK: - 计算属性

    private var isTesting: Bool {
        controller.isTestingConnection || isRunningLocalTest
    }

    private var activeTestResult: AIConnectionTestResult? {
        localTestResult
    }

    private var providerSelectionBinding: Binding<AIProviderPreset> {
        Binding(
            get: { draftConfig.provider },
            set: { newPreset in
                guard newPreset != draftConfig.provider else { return }
                draftConfig.applyPreset(newPreset)
                localTestResult = nil
                modelRefreshFeedback = nil
                modelRefreshIsError = false
                loadKeyState(for: newPreset)
            }
        )
    }

    private var apiKeyPlaceholder: String {
        if apiKeySource == .localBuildConfig {
            return "已加载本机编译配置（输入可覆盖）"
        }
        if !draftConfig.provider.requiresAPIKey {
            return "可选（本地服务可留空）"
        }
        return "输入 \(draftConfig.provider.shortTitle) API Key"
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if didShowSavedBanner {
                        savedConfirmationBanner
                    }

                    apiKeysSection
                    usageSection
                    advancedSection
                }
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 28)
            }
            .background(pageBackground.ignoresSafeArea())
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("AI 助手设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("保存") {
                        persistDraftSettings(showFeedback: true)
                    }
                    .accessibilityIdentifier("aiSettings.save")

                    Button("完成") {
                        persistDraftSettings(showFeedback: false)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("aiSettings.done")
                }
            }
        }
        .accessibilityIdentifier("aiSettings.sheet")
        .onAppear {
            guard !hasLoadedInitialState else { return }
            hasLoadedInitialState = true
            draftConfig = controller.configuration
            localTestResult = controller.lastConnectionTest
            isAdvancedExpanded = (draftConfig.provider != .gemini)
            loadKeyState(for: draftConfig.provider)
        }
        .onDisappear {
            savedBannerTask?.cancel()
        }
    }

    // MARK: - 已保存反馈条

    private var savedConfirmationBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("AI 配置已保存")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(primaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.green.opacity(colorScheme == .dark ? 0.35 : 0.28), lineWidth: 1)
        }
        .accessibilityIdentifier("aiSettings.savedBanner")
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: - 卡片一：服务商直切与 API Keys

    private var topProviderQuickBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([AIProviderPreset.openAI, .gemini, .deepSeek, .anthropic, .openRouter, .custom]) { preset in
                    let selected = draftConfig.provider == preset
                    let configured = !preset.requiresAPIKey || controller.hasAPIKey(for: preset)
                    Button {
                        providerSelectionBinding.wrappedValue = preset
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(configured ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            Text(preset.shortTitle)
                                .font(.subheadline.weight(selected ? .semibold : .medium))
                        }
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(
                            selected ? pillSelectedBackground : pillUnselectedBackground,
                            in: Capsule()
                        )
                        .foregroundStyle(selected ? Color.white : primaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSettings.providerPill.\(preset.rawValue)")
                }
            }
        }
    }

    private var apiKeysSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("服务商与 API 配置")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(primaryText)

            topProviderQuickBar

            apiKeySubtitleRow

            VStack(spacing: 0) {
                apiKeyInputRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 13)

                cardDivider

                baseURLBlock
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                cardDivider

                apiKeyStatusRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)

                cardDivider

                recommendedModelsRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)

                cardDivider

                connectionTestRow
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(cardStrokeColor, lineWidth: 1)
            }

            Text("密钥仅保存在本机系统钥匙串（Keychain）中，不写入笔记文件或明文配置。")
                .font(.caption)
                .foregroundStyle(secondaryText)
                .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var apiKeySubtitleRow: some View {
        if let portalURL = draftConfig.provider.apiKeyURL {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("添加你的")
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: true, vertical: false)

                    apiKeyPortalLink(url: portalURL, label: "\(draftConfig.provider.apiKeyPortalTitle) API Key")
                        .fixedSize(horizontal: true, vertical: false)

                    Text("，即可在 Inkleaf 中直接使用 \(draftConfig.provider.shortTitle) 模型。")
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .font(.subheadline)

                VStack(alignment: .leading, spacing: 4) {
                    Text("添加你的 \(draftConfig.provider.apiKeyPortalTitle) API Key，即可在 Inkleaf 中直接使用 \(draftConfig.provider.shortTitle) 模型。")
                        .font(.subheadline)
                        .foregroundStyle(secondaryText)
                        .fixedSize(horizontal: false, vertical: true)

                    apiKeyPortalLink(url: portalURL, label: "前往 \(draftConfig.provider.apiKeyPortalTitle) 获取 API Key")
                }
            }
        } else {
            Text("配置自定义服务地址（例如本地 Ollama 或 OpenAI 兼容网关），通常无需 API Key。")
                .font(.subheadline)
                .foregroundStyle(secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func apiKeyPortalLink(url: URL, label: String) -> some View {
        Link(destination: url) {
            HStack(spacing: 3) {
                Text(label)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(linkTint)
        }
        .accessibilityIdentifier("aiSettings.apiKeyPortalLink")
    }

    private var apiKeyInputRow: some View {
        HStack(spacing: 14) {
            Text("\(draftConfig.provider.shortTitle) API Key")
                .font(.body.weight(.medium))
                .foregroundStyle(primaryText)
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Group {
                    if isAPIKeyVisible {
                        TextField(apiKeyPlaceholder, text: $apiKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(primaryText)
                            .accessibilityLabel("API Key")
                            .accessibilityIdentifier("aiSettings.apiKey")
                    } else {
                        SecureField(apiKeyPlaceholder, text: $apiKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.subheadline, design: .monospaced))
                            .foregroundStyle(primaryText)
                            .accessibilityLabel("API Key")
                            .accessibilityIdentifier("aiSettings.apiKey")
                    }
                }
                .onChange(of: apiKeyInput) { _, _ in
                    guard !isProgrammaticKeyUpdate else { return }
                    isAPIKeyDirty = true
                }

                Button {
                    isAPIKeyVisible.toggle()
                } label: {
                    Image(systemName: isAPIKeyVisible ? "eye.slash" : "eye")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(secondaryText)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isAPIKeyVisible ? "隐藏密钥" : "显示密钥")
                .accessibilityIdentifier("aiSettings.apiKeyVisibility")
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .padding(.vertical, 8)
            .frame(minWidth: 170, maxWidth: 320)
            .background(inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(inputStrokeColor, lineWidth: 1)
            }
        }
    }

    private var apiKeyStatusRow: some View {
        HStack(spacing: 8) {
            switch apiKeySource {
            case .keychain:
                Label("已在 Keychain 安全保存", systemImage: "checkmark.shield.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    .accessibilityIdentifier("aiSettings.apiKeySavedBadge")

                Spacer(minLength: 8)

                Button("清除密钥", role: .destructive) {
                    clearCurrentAPIKey()
                }
                .font(.caption.weight(.semibold))
                .accessibilityIdentifier("aiSettings.clearApiKey")

            case .localBuildConfig:
                Label("来自本机编译配置（输入新密钥可覆盖）", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(linkTint)
                    .accessibilityIdentifier("aiSettings.apiKeyLocalConfigBadge")
                Spacer(minLength: 0)

            case .none:
                if !draftConfig.provider.requiresAPIKey {
                    Label("本地 / 自定义服务可留空", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                } else {
                    Label("尚未配置 \(draftConfig.provider.shortTitle) API Key", systemImage: "key")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var displayedModelOptions: [String] {
        var seen: Set<String> = []
        var result: [String] = []
        let candidates = controller.fetchedModels(for: draftConfig.provider) + draftConfig.provider.recommendedModels
        for item in candidates {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    private var recommendedModelsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("推荐模型")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(secondaryText)

                Spacer(minLength: 8)

                Button {
                    runRefreshModels()
                } label: {
                    HStack(spacing: 4) {
                        if isRefreshingModels || controller.isFetchingModels {
                            ProgressView()
                                .controlSize(.mini)
                            Text("拉取中…")
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("拉取最新")
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(linkTint)
                }
                .buttonStyle(.plain)
                .disabled(isRefreshingModels || controller.isFetchingModels)
                .accessibilityIdentifier("aiSettings.refreshModels")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(displayedModelOptions, id: \.self) { modelName in
                        let isSelected = draftConfig.model
                            .trimmingCharacters(in: .whitespacesAndNewlines) == modelName
                        Button {
                            draftConfig.model = modelName
                        } label: {
                            Text(modelName)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .foregroundStyle(isSelected ? Color.white : primaryText)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? pillSelectedBackground : pillUnselectedBackground,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("aiSettings.modelPreset.\(modelName)")
                    }
                }
                .padding(.vertical, 1)
            }

            if let feedback = modelRefreshFeedback {
                Text(feedback)
                    .font(.caption2)
                    .foregroundStyle(modelRefreshIsError ? Color.red : secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("aiSettings.refreshModelsFeedback")
            }
        }
    }

    private var connectionTestRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    runConnectionTest()
                } label: {
                    HStack(spacing: 7) {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                            Text("正在测试连接…")
                                .font(.subheadline.weight(.semibold))
                        } else {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 13, weight: .semibold))
                            Text("测试连接")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .foregroundStyle(linkTint)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        linkTint.opacity(colorScheme == .dark ? 0.16 : 0.10),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(isTesting)
                .accessibilityIdentifier("aiSettings.testConnection")

                Spacer(minLength: 0)

                Text(draftConfig.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                     ? draftConfig.provider.defaultModel
                     : draftConfig.model)
                    .font(.caption.monospaced())
                    .foregroundStyle(tertiaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if let result = activeTestResult {
                connectionResultRow(result)
            }
        }
    }

    @ViewBuilder
    private func connectionResultRow(_ result: AIConnectionTestResult) -> some View {
        switch result {
        case .success(let latencyMs, let replyPreview):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("连接成功 · \(latencyMs) ms")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                }
                let trimmedPreview = replyPreview.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedPreview.isEmpty {
                    Text(trimmedPreview)
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                        .lineLimit(3)
                }
            }
            .padding(.top, 2)
            .accessibilityIdentifier("aiSettings.testResult.success")

        case .failure(let message):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text("连接失败")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Text(message)
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
            .accessibilityIdentifier("aiSettings.testResult.failure")
        }
    }

    // MARK: - 卡片二：本机用量统计

    private var usageSection: some View {
        let summary = controller.usageSummary
        let todayProgress = ringProgress(
            value: Double(summary.requestsToday),
            reference: Self.dailyRequestReferenceCount
        )
        let weeklyProgress = ringProgress(
            value: Double(summary.totalEstimatedTokensWeek),
            reference: Self.weeklyTokenReferenceCount
        )

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("本机用量统计")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(primaryText)

                    Image(systemName: "info.circle")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(secondaryText)

                    Spacer(minLength: 8)

                    Button("重置统计") {
                        controller.resetUsageStats()
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(secondaryText)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSettings.resetUsage")
                }

                Text("本机估算统计，非官方配额")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
            }

            VStack(spacing: 0) {
                usageMetricRow(
                    title: "今日请求",
                    subtitle: summary.requestsToday == 0
                        ? "今日暂无请求记录"
                        : "今日已完成 \(summary.requestsToday) 次对话请求",
                    valueText: "\(summary.requestsToday) 次",
                    progress: todayProgress
                )

                cardDivider

                usageMetricRow(
                    title: "近 7 天估算用量",
                    subtitle: "共 \(summary.requestsThisWeek) 次请求 · 输入 \(Self.formattedTokenCount(summary.estimatedInputTokensWeek)) / 输出 \(Self.formattedTokenCount(summary.estimatedOutputTokensWeek)) tokens",
                    valueText: Self.formattedTokenCount(summary.totalEstimatedTokensWeek),
                    progress: weeklyProgress
                )
            }
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(cardStrokeColor, lineWidth: 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("aiSettings.usageCard")
        }
    }

    private func usageMetricRow(
        title: String,
        subtitle: String,
        valueText: String,
        progress: Double
    ) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body.weight(.medium))
                    .foregroundStyle(primaryText)

                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 12) {
                Text(valueText)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(primaryText)

                usageRing(progress: progress)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    private func usageRing(progress: Double) -> some View {
        ZStack {
            Circle()
                .stroke(usageRingTrack, lineWidth: 3.5)

            if progress > 0 {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        usageRingTint,
                        style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }

    private func ringProgress(value: Double, reference: Double) -> Double {
        guard value > 0, reference > 0 else { return 0 }
        let ratio = value / reference
        return min(1.0, max(0.06, ratio))
    }

    // MARK: - 卡片三：其他服务商与高级设置（默认折叠）

    private var advancedSection: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    isAdvancedExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("其他服务商与高级设置")
                            .font(.body.weight(.medium))
                            .foregroundStyle(primaryText)
                        if !isAdvancedExpanded {
                            Text("当前：\(draftConfig.provider.title) · \(draftConfig.targetLanguage) · 温度 \(String(format: "%.1f", draftConfig.temperature))")
                                .font(.caption)
                                .foregroundStyle(secondaryText)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    Image(systemName: isAdvancedExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(secondaryText)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("aiSettings.advancedToggle")

            if isAdvancedExpanded {
                cardDivider

                VStack(alignment: .leading, spacing: 16) {
                    providerPickerBlock
                    cardDivider
                    apiFormatBlock
                    modelNameBlock
                    cardDivider
                    targetLanguageBlock
                    temperatureBlock
                    promptEditorRow(
                        title: "翻译提示词",
                        hint: "支持 {targetLanguage} 占位符",
                        text: $draftConfig.translationPrompt,
                        identifier: "aiSettings.translationPrompt"
                    )
                    promptEditorRow(
                        title: "解释提示词",
                        hint: "支持 {targetLanguage} 占位符",
                        text: $draftConfig.explainPrompt,
                        identifier: "aiSettings.explainPrompt"
                    )

                    Button {
                        resetDefaultPrompts()
                    } label: {
                        Label("恢复默认提示词", systemImage: "arrow.counterclockwise")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(linkTint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("aiSettings.resetPrompts")
                }
                .padding(16)
            }
        }
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(cardStrokeColor, lineWidth: 1)
        }
    }

    private var providerPickerBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("服务商")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(primaryText)

                Spacer(minLength: 8)

                Picker("服务商", selection: providerSelectionBinding) {
                    ForEach(AIProviderPreset.allCases) { preset in
                        Text(preset.title).tag(preset)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("aiSettings.providerPicker")
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: draftConfig.provider.systemImage)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(linkTint)
                    .frame(width: 18, height: 18)
                Text(draftConfig.provider.subtitle)
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var baseURLBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Base URL")
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
            TextField(draftConfig.provider.defaultBaseURL, text: $draftConfig.baseURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(inputStrokeColor, lineWidth: 1)
                }
                .accessibilityLabel("接口地址 Base URL")
                .accessibilityIdentifier("aiSettings.baseURL")
        }
    }

    private var apiFormatBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("接口协议")
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
            Picker("接口协议", selection: $draftConfig.apiFormat) {
                ForEach(AIAPIFormat.allCases) { format in
                    Text(format.title).tag(format)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("aiSettings.apiFormat")
        }
    }

    private var modelNameBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("模型名称")
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)
            TextField(draftConfig.provider.defaultModel, text: $draftConfig.model)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.system(.subheadline, design: .monospaced))
                .foregroundStyle(primaryText)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(inputStrokeColor, lineWidth: 1)
                }
                .accessibilityLabel("模型名称")
                .accessibilityIdentifier("aiSettings.model")
        }
    }

    private var targetLanguageBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("目标语言")
                .font(.caption.weight(.medium))
                .foregroundStyle(secondaryText)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.targetLanguagePresets, id: \.self) { language in
                        let isSelected = draftConfig.targetLanguage == language
                        Button {
                            draftConfig.targetLanguage = language
                        } label: {
                            Text(language)
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? Color.white : primaryText)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    isSelected ? pillSelectedBackground : pillUnselectedBackground,
                                    in: Capsule()
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("aiSettings.targetLanguage.\(language)")
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private var temperatureBlock: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Temperature")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(primaryText)
                Spacer(minLength: 0)
                Text(String(format: "%.1f", draftConfig.temperature))
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(secondaryText)
            }
            Slider(value: $draftConfig.temperature, in: 0.0...1.5, step: 0.1)
                .accessibilityLabel("Temperature 随机度")
                .accessibilityIdentifier("aiSettings.temperature")
            HStack {
                Text("严谨准确")
                    .font(.caption2)
                    .foregroundStyle(tertiaryText)
                Spacer()
                Text("更具发散")
                    .font(.caption2)
                    .foregroundStyle(tertiaryText)
            }
        }
    }

    private func promptEditorRow(
        title: String,
        hint: String,
        text: Binding<String>,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(secondaryText)
                Spacer(minLength: 0)
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(tertiaryText)
            }

            TextEditor(text: text)
                .font(.footnote)
                .foregroundStyle(primaryText)
                .frame(minHeight: 74, maxHeight: 110)
                .padding(6)
                .scrollContentBackground(.hidden)
                .background(inputBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(inputStrokeColor, lineWidth: 1)
                }
                .accessibilityIdentifier(identifier)
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(hairlineDivider)
            .frame(height: 0.75)
    }

    // MARK: - 状态操作

    private func loadKeyState(for provider: AIProviderPreset) {
        let source = controller.apiKeySource(for: provider)
        isProgrammaticKeyUpdate = true
        apiKeySource = source
        switch source {
        case .keychain:
            apiKeyInput = controller.apiKey(for: provider)
        case .localBuildConfig, .none:
            apiKeyInput = ""
        }
        isAPIKeyDirty = false
        isProgrammaticKeyUpdate = false
    }

    private func clearCurrentAPIKey() {
        controller.clearAPIKey(for: draftConfig.provider)
        let refreshedSource = controller.apiKeySource(for: draftConfig.provider)
        isProgrammaticKeyUpdate = true
        apiKeySource = refreshedSource
        apiKeyInput = ""
        isAPIKeyDirty = false
        isProgrammaticKeyUpdate = false
        localTestResult = nil
    }

    private func resetDefaultPrompts() {
        draftConfig.translationPrompt = AIConfiguration.defaultTranslationPrompt
        draftConfig.explainPrompt = AIConfiguration.defaultExplainPrompt
        draftConfig.systemPrompt = AIConfiguration.defaultSystemPrompt
        draftConfig.temperature = AIConfiguration.default.temperature
    }

    private func persistDraftSettings(showFeedback: Bool) {
        var cleaned = draftConfig
        let trimmedURL = cleaned.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.baseURL = trimmedURL.isEmpty ? cleaned.provider.defaultBaseURL : trimmedURL

        let trimmedModel = cleaned.model.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.model = trimmedModel.isEmpty ? cleaned.provider.defaultModel : trimmedModel

        if cleaned.provider == .custom,
           !cleaned.provider.recommendedModels.contains(cleaned.model),
           !cleaned.customModels.contains(cleaned.model) {
            cleaned.customModels.insert(cleaned.model, at: 0)
            if cleaned.customModels.count > 8 {
                cleaned.customModels = Array(cleaned.customModels.prefix(8))
            }
        }

        draftConfig = cleaned

        let trimmedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if isAPIKeyDirty {
            if trimmedKey.isEmpty {
                controller.clearAPIKey(for: cleaned.provider)
                controller.saveSettings(configuration: cleaned, apiKey: nil)
            } else {
                controller.saveSettings(configuration: cleaned, apiKey: trimmedKey)
            }
        } else {
            controller.saveSettings(configuration: cleaned, apiKey: nil)
        }

        let updatedSource = controller.apiKeySource(for: cleaned.provider)
        isProgrammaticKeyUpdate = true
        apiKeySource = updatedSource
        if updatedSource == .localBuildConfig || updatedSource == .none {
            apiKeyInput = ""
        }
        isAPIKeyDirty = false
        isProgrammaticKeyUpdate = false

        if showFeedback {
            savedBannerTask?.cancel()
            withAnimation(.easeInOut(duration: 0.18)) {
                didShowSavedBanner = true
            }
            savedBannerTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.0))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    didShowSavedBanner = false
                }
            }
        }
    }

    private func runConnectionTest() {
        persistDraftSettings(showFeedback: false)
        isRunningLocalTest = true
        Task { @MainActor in
            let result = await controller.testConnection()
            localTestResult = result
            isRunningLocalTest = false
        }
    }

    private func runRefreshModels() {
        persistDraftSettings(showFeedback: false)
        isRefreshingModels = true
        modelRefreshFeedback = nil
        modelRefreshIsError = false
        Task { @MainActor in
            let result = await controller.refreshAvailableModels()
            switch result {
            case .success(let models):
                modelRefreshIsError = false
                modelRefreshFeedback = "已同步 \(models.count) 个在线可用模型"
            case .failure(let error):
                modelRefreshIsError = true
                modelRefreshFeedback = error.localizedDescription
            }
            isRefreshingModels = false
        }
    }
}
