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

/// Default answer body for the floating host. The store owns edits across z-order changes.
struct AIMarginAnswerView: View {
    @Bindable var card: FloatingMarginCardState
    let actions: FloatingMarginActions
    var isFront: Bool = true

    private var session: AIMarginLiveSession { card.session }
    private var savedNote: AIMarginNote? { card.savedNote }
    private var isEditing: Bool { card.isEditing }
    @Environment(\.colorScheme) private var colorScheme
    @State private var streamingPulse = false

    private var usesLightInk: Bool { colorScheme == .dark }

    private var tintColor: Color {
        (savedNote?.tint ?? .indigo).accentColor(for: colorScheme)
    }

    private var titleColor: Color {
        usesLightInk
            ? Color(red: 0.96, green: 0.97, blue: 0.99)
            : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    private var mutedInkColor: Color {
        usesLightInk
            ? Color(red: 0.88, green: 0.91, blue: 0.96).opacity(0.72)
            : Color(red: 0.18, green: 0.20, blue: 0.25).opacity(0.76)
    }

    private var dividerColor: Color {
        usesLightInk
            ? Color.white.opacity(0.12)
            : Color.black.opacity(0.09)
    }

    private var headerBarFill: Color {
        usesLightInk
            ? Color.white.opacity(isFront ? 0.045 : 0.025)
            : Color.black.opacity(isFront ? 0.028 : 0.016)
    }

    private var trimmedQuote: String {
        card.quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var showsQuoteStrip: Bool {
        !trimmedQuote.isEmpty && trimmedQuote != session.questionTitle.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        if session.isSavedAsNote { return true }
        return session.pinRequest != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            dragHeaderBar

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 0) {
                if showsQuoteStrip && !isEditing {
                    quoteExcerptStrip
                        .padding(.top, 8)
                        .padding(.bottom, 6)
                }

                if isEditing, savedNote != nil {
                    editingBody
                        .padding(.top, 8)
                } else if let error = session.errorMessage {
                    errorBody(error)
                        .padding(.top, 8)
                } else if session.contentMarkdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && session.isStreaming {
                    streamingPlaceholder
                        .padding(.top, 8)
                } else {
                    readingBody
                        .padding(.top, showsQuoteStrip ? 2 : 8)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)
                .padding(.top, 6)

            minimalActionBar
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("AI 页边回答")
        .accessibilityIdentifier("marginNote.card")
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

    // MARK: 顶部 ~44pt 拖动条（小抓手 + 主题色点 + 标题 + 右侧紧凑按钮）

    private var dragHeaderBar: some View {
        VStack(spacing: 3) {
            Capsule()
                .fill(mutedInkColor.opacity(isFront ? 0.36 : 0.22))
                .frame(width: 30, height: 3.5)
                .padding(.top, 5)

            HStack(alignment: .center, spacing: 7) {
                Circle()
                    .fill(tintColor)
                    .frame(width: 7, height: 7)
                    .scaleEffect(session.isStreaming && streamingPulse ? 1.28 : 1.0)
                    .opacity(session.isStreaming && !streamingPulse ? 0.45 : 1.0)
                    .accessibilityLabel(session.isStreaming ? "正在生成回答" : "批注标记")

                Text(session.questionTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("marginNote.title")

                HStack(spacing: 2) {
                    if !session.isStreaming && savedNote != nil {
                        Button {
                            if isEditing {
                                actions.saveEdit(card.id, card.editDraft)
                            } else {
                                actions.beginEdit(card.id)
                            }
                        } label: {
                            Image(systemName: isEditing ? "checkmark" : "pencil")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(isEditing ? tintColor : mutedInkColor)
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                        .accessibilityLabel(isEditing ? "完成编辑" : "编辑批注")
                        .accessibilityIdentifier("marginNote.edit")

                        Button {
                            actions.delete(card.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Color.red.opacity(usesLightInk ? 0.86 : 0.80))
                                .frame(width: 26, height: 26)
                                .contentShape(Circle())
                        }
                        .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                        .accessibilityLabel("删除批注")
                        .accessibilityIdentifier("marginNote.delete")
                    }

                    Button(action: { actions.collapse(card.id) }) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(mutedInkColor)
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                    .accessibilityLabel("关闭批注")
                    .accessibilityIdentifier("marginNote.collapse")
                }
            }
            .padding(.horizontal, 11)
            .padding(.bottom, 5)
        }
        .frame(height: FloatingMarginCardMetrics.headerHeight)
        .background(headerBarFill)
    }

    // MARK: 原句摘录条

    private var quoteExcerptStrip: some View {
        HStack(alignment: .center, spacing: 6) {
            RoundedRectangle(cornerRadius: 1.25, style: .continuous)
                .fill(tintColor.opacity(0.75))
                .frame(width: 2.5, height: 14)
            Text(trimmedQuote)
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(mutedInkColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(usesLightInk ? Color.white.opacity(0.06) : Color.black.opacity(0.04))
        )
    }

    // MARK: 正文内容（原生 Markdown + LaTeX 公式）

    private var readingBody: some View {
        ScrollView(.vertical, showsIndicators: true) {
            AIMarkdownMathView(
                card.contentMarkdown,
                fontSize: 13,
                colorScheme: colorScheme,
                isStreaming: card.isStreaming
            )
            .equatable()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 2)
            .padding(.bottom, 4)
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
                .fill(mutedInkColor.opacity(0.20))
                .frame(height: 10)
                .frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(mutedInkColor.opacity(0.14))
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
                    .foregroundStyle(titleColor.opacity(0.90))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button(action: { actions.retry(card.id) }) {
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
            TextEditor(text: $card.editDraft)
                .font(.system(size: 13))
                .foregroundStyle(titleColor)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(usesLightInk ? Color.white.opacity(0.08) : Color.black.opacity(0.045))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(tintColor.opacity(0.55), lineWidth: 1)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("marginNote.editor")

            HStack(spacing: 8) {
                Spacer()
                Button("取消") {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        actions.cancelEdit(card.id)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(mutedInkColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4.5)
                .background(
                    Capsule()
                        .fill(usesLightInk ? Color.white.opacity(0.10) : Color.black.opacity(0.06))
                )
                .buttonStyle(.plain)
                .accessibilityIdentifier("marginNote.cancelEdit")

                Button("保存") {
                    actions.saveEdit(card.id, card.editDraft)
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

    // MARK: 底部极简动作栏

    private var minimalActionBar: some View {
        HStack(spacing: 10) {
            Button(action: { actions.toggleSave(card.id) }) {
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

            Button(action: { actions.followUp(card.id) }) {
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

            if session.isStreaming {
                Text("生成中")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(tintColor)
            }
        }
    }
}

// MARK: - 划词就地「问 AI」极简内联输入框

struct AIMarginInlineAskView: View {
    let quote: AIQuoteContext
    let isBottomSheet: Bool
    var isFront: Bool = true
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
            ? Color(red: 0.96, green: 0.97, blue: 0.99)
            : Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    private var mutedInkColor: Color {
        usesLightInk
            ? Color(red: 0.88, green: 0.91, blue: 0.96).opacity(0.72)
            : Color(red: 0.18, green: 0.20, blue: 0.25).opacity(0.76)
    }

    private var dividerColor: Color {
        usesLightInk
            ? Color.white.opacity(0.12)
            : Color.black.opacity(0.09)
    }

    private var headerBarFill: Color {
        usesLightInk
            ? Color.white.opacity(isFront ? 0.045 : 0.025)
            : Color.black.opacity(isFront ? 0.028 : 0.016)
    }

    private var canSubmit: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 3) {
                Capsule()
                    .fill(mutedInkColor.opacity(isFront ? 0.36 : 0.22))
                    .frame(width: 30, height: 3.5)
                    .padding(.top, 5)

                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(tintColor)
                    Text("问 AI")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(titleColor)
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(mutedInkColor)
                            .frame(width: 26, height: 26)
                            .contentShape(Circle())
                    }
                    .buttonStyle(MarginSubtleButtonStyle(usesLightInk: usesLightInk))
                    .accessibilityLabel("取消提问")
                    .accessibilityIdentifier("marginNote.askDismiss")
                }
                .padding(.horizontal, 11)
                .padding(.bottom, 5)
            }
            .frame(height: FloatingMarginCardMetrics.headerHeight)
            .background(headerBarFill)

            Rectangle()
                .fill(dividerColor)
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 10) {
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
                                .strokeBorder(tintColor.opacity(isFocused ? 0.65 : 0.24), lineWidth: 1)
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

                Spacer(minLength: 0)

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
            .padding(12)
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
