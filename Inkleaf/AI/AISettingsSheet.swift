import SwiftUI

/// 原生 AI 助手设置表单（视觉与交互对齐 `SettingsView`）。
struct AISettingsSheet: View {
    let controller: any AIChatSessionProviding

    @Environment(\.dismiss) private var dismiss

    @State private var draftConfig: AIConfiguration = .default
    @State private var apiKeyInput: String = ""
    @State private var isAPIKeyVisible: Bool = false
    @State private var isAPIKeySaved: Bool = false
    @State private var isAPIKeyDirty: Bool = false
    @State private var isProgrammaticKeyUpdate: Bool = false
    @State private var hasLoadedInitialState: Bool = false
    @State private var isRunningLocalTest: Bool = false
    @State private var localTestResult: AIConnectionTestResult?
    @State private var didShowSavedBanner: Bool = false
    @State private var savedBannerTask: Task<Void, Never>?

    private static let targetLanguagePresets: [String] = [
        "简体中文",
        "繁體中文",
        "English",
        "日本語"
    ]

    init(controller: any AIChatSessionProviding) {
        self.controller = controller
    }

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
                loadKeyState(for: newPreset)
            }
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                if didShowSavedBanner {
                    savedConfirmationBanner
                }

                providerAndModelSection
                apiKeySection
                connectionTestSection
                translationAndPromptsSection
            }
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
            loadKeyState(for: draftConfig.provider)
        }
        .onDisappear {
            savedBannerTask?.cancel()
        }
    }

    // MARK: - 已保存提示

    private var savedConfirmationBanner: some View {
        Section {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("AI 配置已保存")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .accessibilityIdentifier("aiSettings.savedBanner")
        }
    }

    // MARK: - 服务商与模型

    private var providerAndModelSection: some View {
        Section {
            Picker("服务商", selection: providerSelectionBinding) {
                ForEach(AIProviderPreset.allCases) { preset in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.title)
                        Text(preset.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tag(preset)
                }
            }
            .accessibilityIdentifier("aiSettings.providerPicker")

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: draftConfig.provider.systemImage)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 20, height: 20)
                Text(draftConfig.provider.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)

            VStack(alignment: .leading, spacing: 6) {
                Text("Base URL")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(draftConfig.provider.defaultBaseURL, text: $draftConfig.baseURL)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.subheadline, design: .monospaced))
                    .accessibilityLabel("接口地址 Base URL")
                    .accessibilityIdentifier("aiSettings.baseURL")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("接口协议")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Picker("接口协议", selection: $draftConfig.apiFormat) {
                    ForEach(AIAPIFormat.allCases) { format in
                        Text(format.title).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("aiSettings.apiFormat")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("模型名称")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(draftConfig.provider.defaultModel, text: $draftConfig.model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.subheadline, design: .monospaced))
                    .accessibilityLabel("模型名称")
                    .accessibilityIdentifier("aiSettings.model")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("推荐模型快选")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(draftConfig.provider.recommendedModels, id: \.self) { modelName in
                            let isSelected = draftConfig.model
                                .trimmingCharacters(in: .whitespacesAndNewlines) == modelName
                            Button {
                                draftConfig.model = modelName
                            } label: {
                                Text(modelName)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? Color.accentColor : Color.primary.opacity(0.07),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityIdentifier("aiSettings.modelPreset.\(modelName)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("服务商与模型")
        }
    }

    // MARK: - API Key

    private var apiKeySection: some View {
        Section {
            HStack(spacing: 8) {
                Group {
                    if isAPIKeyVisible {
                        TextField(apiKeyPlaceholder, text: $apiKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.subheadline, design: .monospaced))
                            .accessibilityLabel("API Key")
                            .accessibilityIdentifier("aiSettings.apiKey")
                    } else {
                        SecureField(apiKeyPlaceholder, text: $apiKeyInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(.subheadline, design: .monospaced))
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
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isAPIKeyVisible ? "隐藏密钥" : "显示密钥")
                .accessibilityIdentifier("aiSettings.apiKeyVisibility")
            }

            HStack(spacing: 8) {
                if isAPIKeySaved {
                    Label("已在 Keychain 安全保存", systemImage: "checkmark.shield.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("aiSettings.apiKeySavedBadge")

                    Spacer(minLength: 0)

                    Button("清除密钥", role: .destructive) {
                        clearCurrentAPIKey()
                    }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("aiSettings.clearApiKey")
                } else if !draftConfig.provider.requiresAPIKey {
                    Label("自定义 / 本地 Ollama 可留空（可选）", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("尚未保存 \(draftConfig.provider.shortTitle) API Key", systemImage: "key")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
        } header: {
            Text(draftConfig.provider.requiresAPIKey ? "API Key" : "API Key（可选）")
        } footer: {
            Text("密钥仅保存在本机系统钥匙串（Keychain）中，不写入笔记文件或明文配置。")
        }
    }

    private var apiKeyPlaceholder: String {
        if draftConfig.provider.requiresAPIKey {
            return "粘贴 \(draftConfig.provider.shortTitle) API Key"
        }
        return "可选（本地 Ollama 等无需鉴权可留空）"
    }

    // MARK: - 连接测试

    private var connectionTestSection: some View {
        Section("连接测试") {
            Button {
                runConnectionTest()
            } label: {
                HStack(spacing: 10) {
                    if isTesting {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在测试连接…")
                            .font(.subheadline.weight(.semibold))
                    } else {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.subheadline.weight(.semibold))
                        Text("测试连接")
                            .font(.subheadline.weight(.semibold))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .disabled(isTesting)
            .accessibilityIdentifier("aiSettings.testConnection")

            if let result = activeTestResult {
                connectionResultRow(result)
            }
        }
    }

    @ViewBuilder
    private func connectionResultRow(_ result: AIConnectionTestResult) -> some View {
        switch result {
        case .success(let latencyMs, let replyPreview):
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("连接成功 · \(latencyMs) ms")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                }
                let trimmedPreview = replyPreview.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedPreview.isEmpty {
                    Text(trimmedPreview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .padding(.vertical, 2)
            .accessibilityIdentifier("aiSettings.testResult.success")

        case .failure(let message):
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text("连接失败")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                }
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
            .accessibilityIdentifier("aiSettings.testResult.failure")
        }
    }

    // MARK: - 翻译与提示词

    private var translationAndPromptsSection: some View {
        Section("翻译与提示词") {
            VStack(alignment: .leading, spacing: 8) {
                Text("目标语言")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.targetLanguagePresets, id: \.self) { language in
                            let isSelected = draftConfig.targetLanguage == language
                            Button {
                                draftConfig.targetLanguage = language
                            } label: {
                                Text(language)
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? Color.accentColor : Color.primary.opacity(0.07),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityIdentifier("aiSettings.targetLanguage.\(language)")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Temperature")
                        .font(.subheadline)
                    Spacer(minLength: 0)
                    Text(String(format: "%.1f", draftConfig.temperature))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $draftConfig.temperature, in: 0.0...1.5, step: 0.1)
                    .accessibilityLabel("Temperature 随机度")
                    .accessibilityIdentifier("aiSettings.temperature")
                HStack {
                    Text("严谨准确")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text("更具发散")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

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
                    .font(.subheadline)
            }
            .accessibilityIdentifier("aiSettings.resetPrompts")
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
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            TextEditor(text: text)
                .font(.footnote)
                .frame(minHeight: 74, maxHeight: 110)
                .padding(6)
                .scrollContentBackground(.hidden)
                .background(
                    Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
                }
                .accessibilityIdentifier(identifier)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 状态操作

    private func loadKeyState(for provider: AIProviderPreset) {
        isProgrammaticKeyUpdate = true
        apiKeyInput = controller.apiKey(for: provider)
        isAPIKeySaved = controller.hasAPIKey(for: provider)
        isAPIKeyDirty = false
        isProgrammaticKeyUpdate = false
    }

    private func clearCurrentAPIKey() {
        controller.clearAPIKey(for: draftConfig.provider)
        isProgrammaticKeyUpdate = true
        apiKeyInput = ""
        isAPIKeySaved = controller.hasAPIKey(for: draftConfig.provider)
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

        if !cleaned.provider.recommendedModels.contains(cleaned.model),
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

        isAPIKeySaved = controller.hasAPIKey(for: cleaned.provider)
        isAPIKeyDirty = false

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
}
