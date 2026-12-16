import SwiftUI
import UIKit

// MARK: - 主题色板

extension AIMarginNoteTint {
    func accentColor(for colorScheme: ColorScheme) -> Color {
        let isDark = colorScheme == .dark
        switch self {
        case .indigo:
            return isDark
                ? Color(red: 0.43, green: 0.66, blue: 1.0)
                : Color(red: 0.23, green: 0.48, blue: 0.99)
        case .teal:
            return isDark
                ? Color(red: 0.28, green: 0.82, blue: 0.78)
                : Color(red: 0.06, green: 0.58, blue: 0.56)
        case .amber:
            return isDark
                ? Color(red: 0.98, green: 0.76, blue: 0.32)
                : Color(red: 0.84, green: 0.53, blue: 0.06)
        case .rose:
            return isDark
                ? Color(red: 0.98, green: 0.50, blue: 0.60)
                : Color(red: 0.84, green: 0.24, blue: 0.38)
        }
    }

    func highlightFill(for colorScheme: ColorScheme) -> Color {
        accentColor(for: colorScheme).opacity(colorScheme == .dark ? 0.20 : 0.16)
    }

    func highlightStroke(for colorScheme: ColorScheme) -> Color {
        accentColor(for: colorScheme).opacity(colorScheme == .dark ? 0.48 : 0.42)
    }

    var nextTint: AIMarginNoteTint {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .indigo }
        return all[(idx + 1) % all.count]
    }
}

// MARK: - Rime 风格无框通透页边回答视图

/// Rime 风格纸外页边 AI 回答视图：
/// - 在 `.externalMargin` 下无厚重边框壳，直接以高可读通透排版呈现在白纸外侧背景上；
/// - 在 `.bottomSheet` 下嵌入磨砂底卡中，共享完全一致的标题、原生公式渲染与极简 3 动作。
struct AIMarginAnswerView: View {
    let session: AIMarginLiveSession
    let savedNote: AIMarginNote?
    let isBottomSheet: Bool

    let onToggleSave: () -> Void
    let onContinueInSidebar: () -> Void
    let onDismiss: () -> Void
    let onRetry: () -> Void
    let onUpdateSavedNote: (AIMarginNote) -> Void
    let onDeleteSavedNote: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isEditing = false
    @State private var draftMarkdown = ""
    @State private var streamingPulse = false

    /// 编辑器画布底色在浅色模式下亦为深灰桌面（#1C1D20），纸外无框态始终使用高对比亮色排版；
    /// 底部磨砂浮卡有独立材质底板，跟随系统深浅色自适应。
    private var usesLightInk: Bool {
        !isBottomSheet || colorScheme == .dark
    }

    private var effectiveColorScheme: ColorScheme {
        usesLightInk ? .dark : .light
    }

    private var tintColor: Color {
        (savedNote?.tint ?? .indigo).accentColor(for: effectiveColorScheme)
    }

    private var titleColor: Color {
        usesLightInk
            ? Color(red: 0.95, green: 0.96, blue: 0.98)
            : Color(red: 0.09, green: 0.10, blue: 0.13)
    }

    private var mutedInkColor: Color {
        usesLightInk
            ? Color(red: 0.92, green: 0.94, blue: 0.97).opacity(0.60)
            : Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.56)
    }

    private var dividerColor: Color {
        usesLightInk
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.09)
    }

    private var canSave: Bool {
        if session.isSavedAsNote { return true }
        return session.pinRequest != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            titleHeader
                .padding(.bottom, 8)

            if isEditing, savedNote != nil {
                editingBody
            } else if let error = session.errorMessage {
                errorBody(error)
            } else if session.contentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && session.isStreaming {
                streamingPlaceholder
            } else {
                readingBody
            }

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)
                .padding(.top, 10)
                .padding(.bottom, 7)

            minimalActionBar
        }
        .background(Color.black.opacity(0.001))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI 页边回答")
        .accessibilityIdentifier("marginNote.card")
        .onChange(of: session.id) { _, _ in
            isEditing = false
            draftMarkdown = savedNote?.contentMarkdown ?? session.contentMarkdown
        }
        .onAppear {
            if session.isStreaming {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    streamingPulse = true
                }
            }
        }
        .onChange(of: session.isStreaming) { _, streaming in
            if streaming {
                streamingPulse = false
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    streamingPulse = true
                }
            } else {
                streamingPulse = false
            }
        }
    }

    // MARK: 标题与流式指示

    private var titleHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(session.questionTitle)
                .font(.system(size: isBottomSheet ? 13.5 : 14, weight: .semibold))
                .foregroundStyle(titleColor)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("marginNote.title")

            if session.isStreaming {
                Circle()
                    .fill(tintColor)
                    .frame(width: 6.5, height: 6.5)
                    .scaleEffect(streamingPulse ? 1.25 : 0.78)
                    .opacity(streamingPulse ? 1.0 : 0.42)
                    .accessibilityLabel("正在生成回答")
            } else if let savedNote {
                HStack(spacing: 4) {
                    Button {
                        if isEditing {
                            commitEdit(for: savedNote)
                        } else {
                            draftMarkdown = savedNote.contentMarkdown
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                                isEditing = true
                            }
                        }
                    } label: {
                        Image(systemName: isEditing ? "checkmark" : "pencil")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(isEditing ? tintColor : mutedInkColor)
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                    .accessibilityLabel(isEditing ? "完成编辑" : "编辑批注")
                    .accessibilityIdentifier("marginNote.edit")

                    Button {
                        onDeleteSavedNote(savedNote.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.red.opacity(usesLightInk ? 0.82 : 0.76))
                            .frame(width: 24, height: 24)
                            .contentShape(Circle())
                    }
                    .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                    .accessibilityLabel("删除批注")
                    .accessibilityIdentifier("marginNote.delete")
                }
            }
        }
    }

    // MARK: 正文内容（原生 Markdown + LaTeX 公式）

    private var readingBody: some View {
        ScrollView(.vertical, showsIndicators: false) {
            AIMarkdownMathView(
                content: savedNote?.contentMarkdown ?? session.contentMarkdown,
                fontSize: 13
            )
            .environment(\.colorScheme, effectiveColorScheme)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("marginNote.body")
    }

    private var streamingPlaceholder: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.mini)
                    .tint(tintColor)
                Text("正在思考…")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(mutedInkColor)
            }
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(mutedInkColor.opacity(0.18))
                .frame(height: 10)
                .frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(mutedInkColor.opacity(0.13))
                .frame(height: 10)
                .frame(maxWidth: 168)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("marginNote.streaming")
    }

    private func errorBody(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.orange)
                    .padding(.top, 2)
                Text(message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(titleColor.opacity(0.88))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onRetry) {
                Label("重试", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tintColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(tintColor.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("marginNote.retry")
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("marginNote.error")
    }

    private var editingBody: some View {
        VStack(spacing: 8) {
            TextEditor(text: $draftMarkdown)
                .font(.system(size: 13))
                .foregroundStyle(titleColor)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(usesLightInk ? Color.white.opacity(0.07) : Color.black.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(tintColor.opacity(0.48), lineWidth: 1)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("marginNote.editor")

            HStack(spacing: 8) {
                Spacer()
                Button("取消") {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        isEditing = false
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(mutedInkColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(usesLightInk ? Color.white.opacity(0.09) : Color.black.opacity(0.05))
                )
                .buttonStyle(.plain)
                .accessibilityIdentifier("marginNote.cancelEdit")

                Button("保存") {
                    if let savedNote {
                        commitEdit(for: savedNote)
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(tintColor))
                .buttonStyle(.plain)
                .accessibilityIdentifier("marginNote.saveEdit")
            }
        }
    }

    // MARK: 底部极简 3 动作

    private var minimalActionBar: some View {
        HStack(spacing: 10) {
            Button(action: onToggleSave) {
                HStack(spacing: 4) {
                    Image(systemName: session.isSavedAsNote ? "pin.fill" : "pin")
                        .font(.system(size: 11, weight: .semibold))
                    Text(session.isSavedAsNote ? "已保留批注" : "保留批注")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(session.isSavedAsNote ? tintColor : mutedInkColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.42)
            .accessibilityIdentifier("marginNote.saveToggle")
            .accessibilityValue(session.isSavedAsNote ? "已保留" : "未保留")

            Button(action: onContinueInSidebar) {
                HStack(spacing: 4) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 11, weight: .medium))
                    Text("继续追问")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(mutedInkColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
            .accessibilityIdentifier("marginNote.locateInSidebar")

            Spacer(minLength: 4)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(mutedInkColor)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
            .accessibilityLabel("关闭批注")
            .accessibilityIdentifier("marginNote.collapse")
        }
    }

    private func commitEdit(for note: AIMarginNote) {
        let trimmed = draftMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != note.contentMarkdown {
            var updated = note
            updated.contentMarkdown = trimmed
            updated.modifiedAt = Date()
            onUpdateSavedNote(updated)
        }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
            isEditing = false
        }
    }
}

// MARK: - 划词就地「问 AI」极简内联输入框

struct AIMarginInlineAskView: View {
    let quote: AIQuoteContext
    let isBottomSheet: Bool
    let onSubmit: (String) -> Void
    let onOpenSidebar: () -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var usesLightInk: Bool {
        !isBottomSheet || colorScheme == .dark
    }

    private var tintColor: Color {
        AIMarginNoteTint.indigo.accentColor(for: usesLightInk ? .dark : .light)
    }

    private var titleColor: Color {
        usesLightInk
            ? Color(red: 0.95, green: 0.96, blue: 0.98)
            : Color(red: 0.09, green: 0.10, blue: 0.13)
    }

    private var mutedInkColor: Color {
        usesLightInk
            ? Color(red: 0.92, green: 0.94, blue: 0.97).opacity(0.60)
            : Color(red: 0.09, green: 0.10, blue: 0.13).opacity(0.56)
    }

    private var canSubmit: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tintColor)
                Text("问 AI")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(titleColor)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(mutedInkColor)
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                .accessibilityLabel("取消提问")
                .accessibilityIdentifier("marginNote.askDismiss")
            }

            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(tintColor.opacity(0.75))
                    .frame(width: 2.5)
                Text(quote.text.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(size: 11.5))
                    .foregroundStyle(mutedInkColor)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(usesLightInk ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
            )

            HStack(alignment: .bottom, spacing: 8) {
                TextField("针对选中内容提问…", text: $draft, axis: .vertical)
                    .font(.system(size: 13))
                    .foregroundStyle(titleColor)
                    .lineLimit(1...4)
                    .focused($isFocused)
                    .submitLabel(.send)
                    .onSubmit(submitIfValid)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(usesLightInk ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tintColor.opacity(isFocused ? 0.65 : 0.22), lineWidth: 1)
                    )
                    .accessibilityIdentifier("marginNote.askInput")

                Button(action: submitIfValid) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(canSubmit ? tintColor : mutedInkColor.opacity(0.4))
                }
                .buttonStyle(.plain)
                .disabled(!canSubmit)
                .accessibilityLabel("发送提问")
                .accessibilityIdentifier("marginNote.askSubmit")
            }

            HStack {
                Button(action: onOpenSidebar) {
                    HStack(spacing: 4) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 11))
                        Text("切到完整侧栏")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(mutedInkColor)
                }
                .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                .accessibilityIdentifier("marginNote.askOpenSidebar")

                Spacer()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("marginNote.askComposer")
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                isFocused = true
            }
        }
    }

    private func submitIfValid() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit(trimmed)
    }
}

private struct MarginSubtleButtonStyle: ButtonStyle {
    let usesLightInk: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(configuration.isPressed
                          ? (usesLightInk ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                          : .clear)
            )
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.16, dampingFraction: 0.78), value: configuration.isPressed)
    }
}
