import SwiftUI

/// PDF 拖选文字后的现代轻透玻璃悬浮操作浮条。
///
/// 视觉采用分层材质、0.5pt 细描边与柔和双层阴影，深浅色自适应；
/// 动作分为「AI 快捷组」（翻译 / 解释 / 问 AI）与「基础动作组」（复制 / 紧凑清除），
/// 并完整保留 `pdfText.*` 自动化测试标识符。
struct PDFSelectionFloatingBarView: View {
    let showsAIActions: Bool
    let isCopied: Bool
    let onAIAction: (AIQuickAction) -> Void
    let onCopy: () -> Void
    let onClear: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var accentColor: Color {
        isDark
            ? Color(red: 0.34, green: 0.68, blue: 1.0)
            : Color(red: 0.08, green: 0.45, blue: 0.94)
    }

    private var copiedAccentColor: Color {
        isDark
            ? Color(red: 0.25, green: 0.84, blue: 0.56)
            : Color(red: 0.09, green: 0.63, blue: 0.36)
    }

    private var surfaceTint: Color {
        isDark
            ? Color(red: 0.13, green: 0.14, blue: 0.17).opacity(0.74)
            : Color.white.opacity(0.76)
    }

    private var outerBorderColor: Color {
        isDark
            ? Color.white.opacity(0.16)
            : Color.black.opacity(0.09)
    }

    private var aiGroupFillColor: Color {
        accentColor.opacity(isDark ? 0.14 : 0.08)
    }

    private var aiGroupBorderColor: Color {
        accentColor.opacity(isDark ? 0.24 : 0.14)
    }

    private var dividerColor: Color {
        isDark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.10)
    }

    private var primaryTextColor: Color {
        isDark
            ? Color.white.opacity(0.94)
            : Color(red: 0.12, green: 0.14, blue: 0.19)
    }

    private var secondaryIconColor: Color {
        isDark
            ? Color.white.opacity(0.72)
            : Color(red: 0.32, green: 0.35, blue: 0.42)
    }

    private var pressedPillColor: Color {
        isDark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.07)
    }

    var body: some View {
        HStack(spacing: 4) {
            if showsAIActions {
                aiActionGroup
                separator
            }

            copyButton
            clearButton
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background {
            Capsule()
                .fill(.ultraThinMaterial)
                .overlay(Capsule().fill(surfaceTint))
        }
        .overlay {
            Capsule()
                .strokeBorder(outerBorderColor, lineWidth: 0.5)
        }
        .shadow(
            color: .black.opacity(isDark ? 0.38 : 0.12),
            radius: 14,
            x: 0,
            y: 6
        )
        .shadow(
            color: .black.opacity(isDark ? 0.24 : 0.06),
            radius: 2.5,
            x: 0,
            y: 1
        )
    }

    private var aiActionGroup: some View {
        HStack(spacing: 2) {
            aiActionButton(
                .translate,
                title: "翻译",
                systemImage: "character.book.closed",
                identifier: "pdfText.translate"
            )
            aiActionButton(
                .explain,
                title: "解释",
                systemImage: "lightbulb",
                identifier: "pdfText.explain"
            )
            aiActionButton(
                .ask,
                title: "问 AI",
                systemImage: "sparkles",
                identifier: "pdfText.ask"
            )
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
        .background(aiGroupFillColor, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(aiGroupBorderColor, lineWidth: 0.5)
        )
    }

    private func aiActionButton(
        _ action: AIQuickAction,
        title: String,
        systemImage: String,
        identifier: String
    ) -> some View {
        Button {
            onAIAction(action)
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accentColor)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(primaryTextColor)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .contentShape(Capsule())
        }
        .buttonStyle(PDFSelectionBarButtonStyle(pressedFill: accentColor.opacity(isDark ? 0.24 : 0.14)))
        .accessibilityIdentifier(identifier)
    }

    private var copyButton: some View {
        Button {
            onCopy()
        } label: {
            HStack(spacing: 4.5) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isCopied ? copiedAccentColor : secondaryIconColor)
                    .contentTransition(.symbolEffect(.replace))
                Text(isCopied ? "已复制" : "复制")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isCopied ? copiedAccentColor : primaryTextColor)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .contentShape(Capsule())
            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: isCopied)
        }
        .buttonStyle(PDFSelectionBarButtonStyle(pressedFill: pressedPillColor))
        .accessibilityIdentifier("pdfText.copy")
        .accessibilityLabel(isCopied ? "已复制" : "复制")
    }

    private var clearButton: some View {
        Button {
            onClear()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(secondaryIconColor)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))
                )
                .contentShape(Circle())
        }
        .buttonStyle(PDFSelectionBarButtonStyle(pressedFill: pressedPillColor, isCircular: true))
        .accessibilityIdentifier("pdfText.clear")
        .accessibilityLabel("清除")
    }

    private var separator: some View {
        Rectangle()
            .fill(dividerColor)
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
    }
}

/// 悬浮浮条专用按压反馈样式：提供克制微缩放与柔和按压底色，替代生硬的 `.plain`。
private struct PDFSelectionBarButtonStyle: ButtonStyle {
    let pressedFill: Color
    var isCircular: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if isCircular {
                    Circle()
                        .fill(configuration.isPressed ? pressedFill : .clear)
                } else {
                    Capsule()
                        .fill(configuration.isPressed ? pressedFill : .clear)
                }
            }
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.74), value: configuration.isPressed)
    }
}
