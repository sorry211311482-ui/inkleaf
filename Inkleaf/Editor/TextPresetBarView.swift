import SwiftUI
import UIKit

struct TextStylePreset: Codable, Equatable {
    var color: ElementColor?
    var size: CGFloat = 24
    var font = TextFont.system.rawValue
    var bold = false
    var italic = false
    var alignment: Alignment = .leading

    enum Alignment: String, Codable, CaseIterable {
        case leading, center, trailing

        var textAlignment: NSTextAlignment {
            switch self {
            case .leading: return .left
            case .center: return .center
            case .trailing: return .right
            }
        }

        var icon: String {
            switch self {
            case .leading: return "text.alignleft"
            case .center: return "text.aligncenter"
            case .trailing: return "text.alignright"
            }
        }

        var title: String {
            switch self {
            case .leading: return "靠左对齐"
            case .center: return "居中对齐"
            case .trailing: return "靠右对齐"
            }
        }
    }

    var family: TextFont { TextFont(rawValue: font) ?? .system }

    func resolvedColor(on paper: PaperColor) -> ElementColor {
        color ?? ElementColor((paper == .dark ? Color.white : .black).resolve(in: EnvironmentValues()))
    }

    func attributes(on paper: PaperColor) -> [NSAttributedString.Key: Any] {
        let base = family.font(at: size)
        var traits = base.fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        let typeface = base.fontDescriptor.withSymbolicTraits(traits)
            .map { UIFont(descriptor: $0, size: size) } ?? base
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment.textAlignment
        return [.font: typeface, .foregroundColor: UIColor(resolvedColor(on: paper).color),
                .paragraphStyle: paragraph]
    }

    func makeElement(origin: CGPoint, width: CGFloat, on paper: PaperColor, text: String = "") -> TextElement {
        let styled = NSAttributedString(string: text, attributes: attributes(on: paper))
        let rtf = try? styled.data(from: NSRange(location: 0, length: styled.length),
                                   documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
        // Keep the existing editor in rich-text mode even before the first keystroke.
        return TextElement(origin: origin, width: width, text: text, richText: rtf ?? Data(),
                           color: resolvedColor(on: paper))
    }
}

struct TextPresetBarView: View {
    @Binding var preset: TextStylePreset
    let paper: PaperColor
    var onDelete: (() -> Void)? = nil
    @Environment(\.self) private var environment
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var accentColor: Color { GoodNotesChromeMetrics.accent(for: colorScheme) }

    var body: some View {
        HStack(spacing: 7) {
            ColorPicker("文字颜色", selection: Binding(
                get: { preset.resolvedColor(on: paper).color },
                set: { preset.color = ElementColor($0.resolve(in: environment)) }
            ), supportsOpacity: false)
            .labelsHidden()
            .frame(width: 32, height: 32)
            .accessibilityIdentifier("tool.textPreset.color")

            Menu {
                ForEach([12, 16, 18, 20, 24, 28, 32, 40, 48, 64], id: \.self) { points in
                    Button("\(points) pt") { preset.size = CGFloat(points) }
                        .accessibilityIdentifier("tool.textPreset.size.\(points)")
                }
            } label: {
                menuLabel("\(Int(preset.size)) pt")
            }
            .accessibilityLabel("字号")
            .accessibilityValue("\(Int(preset.size)) pt")
            .accessibilityIdentifier("tool.textPreset.size")

            Menu {
                ForEach(TextFont.allCases) { font in
                    Button(font.title) { preset.font = font.rawValue }
                        .accessibilityIdentifier("tool.textPreset.font.\(font.rawValue)")
                }
            } label: {
                menuLabel(preset.family.title)
            }
            .accessibilityLabel("字体")
            .accessibilityValue(preset.family.title)
            .accessibilityIdentifier("tool.textPreset.font")

            formatButton(Text("B").bold(), label: "粗体", id: "bold", isSelected: preset.bold) {
                preset.bold.toggle()
            }
            formatButton(Text("I").italic(), label: "斜体", id: "italic", isSelected: preset.italic) {
                preset.italic.toggle()
            }

            Menu {
                ForEach(TextStylePreset.Alignment.allCases, id: \.self) { alignment in
                    Button(alignment.title, systemImage: alignment.icon) { preset.alignment = alignment }
                        .accessibilityIdentifier("tool.textPreset.align.\(alignment.rawValue)")
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: preset.alignment.icon)
                    chevron
                }
                .frame(height: 32)
                .padding(.horizontal, 5)
            }
            .accessibilityLabel("对齐")
            .accessibilityValue(preset.alignment.title)
            .accessibilityIdentifier("tool.textPreset.align")

            if let onDelete {
                Capsule()
                    .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 2)
                    .accessibilityHidden(true)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isDark ? Color(red: 1.0, green: 0.42, blue: 0.40)
                                                : Color(red: 0.86, green: 0.22, blue: 0.20))
                        .frame(width: 30, height: 30)
                        .background(
                            Color.red.opacity(isDark ? 0.16 : 0.08),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除文本框")
                .accessibilityIdentifier("textBox.delete")
            }
        }
        .font(.system(size: 14, weight: .medium))
    }

    private var chevron: some View {
        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
    }

    private func menuLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            chevron
        }
        .frame(height: 32)
        .padding(.horizontal, 5)
    }

    private func formatButton(_ title: Text, label: String, id: String, isSelected: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .frame(width: 29, height: 30)
                .background(isSelected ? accentColor.opacity(isDark ? 0.24 : 0.14) : .clear,
                            in: Capsule())
                .foregroundStyle(isSelected ? (isDark ? .white : accentColor) : (isDark ? .white.opacity(0.88) : Color(red: 0.16, green: 0.18, blue: 0.23)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier("tool.textPreset.\(id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// UIKit's empty attributed string carries no runs. Seed typing attributes on focus so
/// the first character uses the preset, then the existing editor saves actual RTF runs.
struct PresetTextDraftEditor: View {
    @Binding var box: TextElement
    let formatting: TextFormattingController
    let preset: TextStylePreset?
    let paper: PaperColor

    var body: some View {
        TextBoxEditor(box: $box, formatting: formatting)
            .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { note in
                guard let view = note.object as? UITextView, view === formatting.view else { return }
                applyPreset(to: view)
            }
            .task {
                if let view = formatting.view { applyPreset(to: view) }
            }
    }

    private func applyPreset(to view: UITextView) {
        guard let preset, view.text.isEmpty else { return }
        view.typingAttributes = preset.attributes(on: paper)
    }
}

struct TextGuideCapsule: View {
    let onClose: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        HStack(spacing: 10) {
            Label("轻点页面添加文本框", systemImage: "info.circle")
                .font(.subheadline)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 32, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭文本提示")
            .accessibilityIdentifier("editor.textGuide.close")
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .foregroundStyle(isDark ? Color.white.opacity(0.90) : Color(red: 0.16, green: 0.18, blue: 0.23))
        .background {
            ZStack {
                if isDark {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color(red: 0.125, green: 0.133, blue: 0.149).opacity(0.86))
                } else {
                    Capsule().fill(.regularMaterial)
                    Capsule().fill(Color.white.opacity(0.86))
                }
            }
        }
        .overlay {
            Capsule()
                .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(isDark ? 0.30 : 0.10), radius: 12, y: 4)
    }
}
