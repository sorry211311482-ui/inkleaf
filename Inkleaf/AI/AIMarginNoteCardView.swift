import SwiftUI
import UIKit

// MARK: - 主题色板

extension AIMarginNoteTint {
    func accentColor(for colorScheme: ColorScheme) -> Color {
        let isDark = colorScheme == .dark
        switch self {
        case .indigo:
            return isDark
                ? Color(red: 0.52, green: 0.62, blue: 1.0)
                : Color(red: 0.31, green: 0.39, blue: 0.89)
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
        accentColor(for: colorScheme).opacity(colorScheme == .dark ? 0.26 : 0.17)
    }

    func highlightStroke(for colorScheme: ColorScheme) -> Color {
        accentColor(for: colorScheme).opacity(colorScheme == .dark ? 0.42 : 0.30)
    }

    var nextTint: AIMarginNoteTint {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .indigo }
        return all[(idx + 1) % all.count]
    }
}

// MARK: - 展开态 AI 页边批注卡片

/// 展开态 AI 页边批注浮卡：现代轻透玻璃质感、原文摘录引用条、`AIMarkdownMathView` 渲染及行内编辑。
struct AIMarginNoteCardView: View {
    let note: AIMarginNote
    let onSave: (AIMarginNote) -> Void
    let onDelete: () -> Void
    let onCollapse: () -> Void
    var onLocateInSidebar: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var isEditing = false
    @State private var draftMarkdown = ""
    @State private var copiedRecently = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    private var isDark: Bool { colorScheme == .dark }
    private var tintColor: Color { note.tint.accentColor(for: colorScheme) }

    private var surfaceFill: Color {
        isDark
            ? Color(red: 0.12, green: 0.13, blue: 0.16).opacity(0.90)
            : Color.white.opacity(0.90)
    }

    private var borderColor: Color {
        isDark
            ? Color.white.opacity(0.15)
            : Color.black.opacity(0.09)
    }

    private var headerTextColor: Color {
        isDark
            ? Color.white.opacity(0.88)
            : Color(red: 0.15, green: 0.17, blue: 0.22)
    }

    private var secondaryIconColor: Color {
        isDark
            ? Color.white.opacity(0.68)
            : Color(red: 0.36, green: 0.39, blue: 0.46)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
            Divider().opacity(isDark ? 0.22 : 0.35)

            if !note.quotedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                quoteBanner
                    .padding(.horizontal, 12)
                    .padding(.top, 9)
                    .padding(.bottom, 4)
            }

            if isEditing {
                editingContent
            } else {
                readingContent
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(surfaceFill)
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.5)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(
            color: .black.opacity(isDark ? 0.42 : 0.13),
            radius: 16,
            x: 0,
            y: 8
        )
        .shadow(
            color: .black.opacity(isDark ? 0.24 : 0.06),
            radius: 3,
            x: 0,
            y: 1
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("marginNote.card")
        .onChange(of: note.id) { _, _ in
            isEditing = false
            draftMarkdown = note.contentMarkdown
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
    }

    // MARK: 顶部栏

    private var headerBar: some View {
        HStack(spacing: 6) {
            Button {
                var updated = note
                updated.tint = note.tint.nextTint
                updated.modifiedAt = Date()
                onSave(updated)
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(tintColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: tintColor.opacity(0.45), radius: 2.5)
                    Text("AI 批注")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(headerTextColor)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(tintColor.opacity(isDark ? 0.15 : 0.09), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("切换批注主题色")
            .accessibilityIdentifier("marginNote.tint")

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                headerIconButton(
                    systemImage: isEditing ? "checkmark" : "pencil",
                    label: isEditing ? "完成编辑" : "编辑批注",
                    identifier: "marginNote.edit",
                    tint: isEditing ? tintColor : secondaryIconColor
                ) {
                    if isEditing {
                        commitEdit()
                    } else {
                        draftMarkdown = note.contentMarkdown
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                            isEditing = true
                        }
                    }
                }

                headerIconButton(
                    systemImage: copiedRecently ? "checkmark" : "doc.on.doc",
                    label: copiedRecently ? "已复制" : "复制批注",
                    identifier: "marginNote.copy",
                    tint: copiedRecently ? .green : secondaryIconColor
                ) {
                    copyContent()
                }

                if note.assistantMessageID != nil, let onLocateInSidebar {
                    headerIconButton(
                        systemImage: "sidebar.right",
                        label: "在侧栏定位",
                        identifier: "marginNote.locateInSidebar",
                        tint: secondaryIconColor,
                        action: onLocateInSidebar
                    )
                }

                headerIconButton(
                    systemImage: "trash",
                    label: "删除批注",
                    identifier: "marginNote.delete",
                    tint: Color.red.opacity(isDark ? 0.86 : 0.78),
                    action: onDelete
                )

                headerIconButton(
                    systemImage: "chevron.up",
                    label: "折叠批注",
                    identifier: "marginNote.collapse",
                    tint: secondaryIconColor,
                    action: onCollapse
                )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    private func headerIconButton(
        systemImage: String,
        label: String,
        identifier: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .contentShape(Circle())
        }
        .buttonStyle(MarginNoteIconButtonStyle(isDark: isDark))
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: 原文摘录引用条

    private var quoteBanner: some View {
        HStack(alignment: .top, spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(tintColor)
                .frame(width: 3)
                .padding(.vertical, 1)

            Text(note.quotedText.trimmingCharacters(in: .whitespacesAndNewlines))
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tintColor.opacity(isDark ? 0.12 : 0.07))
        )
        .accessibilityIdentifier("marginNote.quote")
    }

    // MARK: 阅读态与编辑态

    private var readingContent: some View {
        ScrollView(.vertical, showsIndicators: true) {
            AIMarkdownMathView(content: note.contentMarkdown, fontSize: 13.5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("marginNote.body")
    }

    private var editingContent: some View {
        VStack(spacing: 8) {
            TextEditor(text: $draftMarkdown)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.035))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(tintColor.opacity(0.45), lineWidth: 1)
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
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                )
                .buttonStyle(.plain)
                .accessibilityIdentifier("marginNote.cancelEdit")

                Button("保存") {
                    commitEdit()
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 13)
                .padding(.vertical, 5)
                .background(Capsule().fill(tintColor))
                .buttonStyle(.plain)
                .accessibilityIdentifier("marginNote.saveEdit")
            }
        }
        .padding(.horizontal, 11)
        .padding(.top, 7)
        .padding(.bottom, 10)
    }

    private func commitEdit() {
        let trimmed = draftMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != note.contentMarkdown {
            var updated = note
            updated.contentMarkdown = trimmed
            updated.modifiedAt = Date()
            onSave(updated)
        }
        withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
            isEditing = false
        }
    }

    private func copyContent() {
        UIPasteboard.general.string = note.contentMarkdown
        copyFeedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            copiedRecently = true
        }
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.18)) {
                copiedRecently = false
            }
        }
    }
}

private struct MarginNoteIconButtonStyle: ButtonStyle {
    let isDark: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Circle()
                    .fill(configuration.isPressed
                          ? (isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                          : .clear)
            )
            .scaleEffect(configuration.isPressed ? 0.90 : 1.0)
            .animation(.spring(response: 0.16, dampingFraction: 0.76), value: configuration.isPressed)
    }
}
