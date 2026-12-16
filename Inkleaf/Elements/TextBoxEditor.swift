import SwiftUI
import UIKit

extension TextElement {
    var attributedText: NSAttributedString {
        if let richText,
           let decoded = try? NSAttributedString(data: richText, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                documentAttributes: nil), decoded.string == text {
            return decoded
        }
        return NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: Self.fontSize),
                                                            .foregroundColor: UIColor(color.color)])
    }

    var displayHeight: CGFloat {
        let bounds = attributedText.boundingRect(with: CGSize(width: max(1, width - 10), height: .greatestFiniteMagnitude),
                                                options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        return ceil(bounds.height) + 16
    }
}

struct TextBoxLabel: View {
    let box: TextElement

    var body: some View {
        Group {
            if box.richText != nil {
                RichTextLabel(text: box.attributedText)
                    .frame(height: box.displayHeight - 16)
            } else {
                Text(box.text)
                    .font(.system(size: TextElement.fontSize))
                    .foregroundStyle(box.color.color)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 8)
        .frame(width: box.width, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct RichTextLabel: UIViewRepresentable {
    let text: NSAttributedString

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.lineBreakMode = .byWordWrapping
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) { label.attributedText = text }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: ceil(size.height))
    }
}

struct TextBoxSelection: View {
    let box: TextElement
    let pageID: UUID
    let pageSize: CGSize
    let onChange: (TextElement) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @GestureState private var movement: CGSize = .zero
    @GestureState private var widthChange: CGFloat = 0

    var body: some View {
        let preview = adjusted(movement: movement, widthChange: widthChange)
        TextBoxLabel(box: preview)
            .contentShape(Rectangle())
            .gesture(drag)
            .simultaneousGesture(TapGesture(count: 2).onEnded { onEdit() })
            .contextMenu {
                Button("编辑文本", systemImage: "pencil") { onEdit() }
                Button("删除文本框", systemImage: "trash", role: .destructive) { onDelete() }
                    .accessibilityIdentifier("editor.text.contextDelete")
            }
            .accessibilityIdentifier("editor.text.selected")
            .overlay(Rectangle().strokeBorder(Color.accentColor))
            .overlay(alignment: .trailing) {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 12, height: 12)
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("调整文本框宽度")
                    .accessibilityIdentifier("editor.text.resize")
                    .gesture(resize)
                    .offset(x: 18)
            }
            .offset(x: preview.origin.x, y: preview.origin.y)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(pageID))
            .updating($movement) { value, state, _ in state = value.translation }
            .onEnded { onChange(adjusted(movement: $0.translation, widthChange: 0)) }
    }

    private var resize: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(pageID))
            .updating($widthChange) { value, state, _ in state = value.translation.width }
            .onEnded { onChange(adjusted(movement: .zero, widthChange: $0.translation.width)) }
    }

    private func adjusted(movement: CGSize, widthChange: CGFloat) -> TextElement {
        var result = box
        let maximumWidth = max(1, pageSize.width - box.origin.x)
        result.width = min(maximumWidth, max(80, box.width + widthChange))
        result.origin.x = max(0, min(box.origin.x + movement.width, pageSize.width - result.width))
        result.origin.y = max(0, min(box.origin.y + movement.height, pageSize.height - result.displayHeight))
        return result
    }
}

struct TextBoxEditor: UIViewRepresentable {
    @Binding var box: TextElement
    let formatting: TextFormattingController

    func makeCoordinator() -> Coordinator { Coordinator(box: $box) }

    func makeUIView(context: Context) -> FocusedTextView {
        let view = FocusedTextView()
        view.font = .systemFont(ofSize: TextElement.fontSize)
        view.textColor = UIColor(box.color.color)
        view.attributedText = box.attributedText
        view.selectedRange = NSRange(location: box.text.utf16.count, length: 0)
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "editor.text.input"
        view.accessibilityLabel = "输入文本"
        formatting.view = view
        formatting.onChange = { [weak coordinator = context.coordinator] view in
            coordinator?.update(from: view, keepsFormatting: true)
        }
        return view
    }

    func updateUIView(_ view: FocusedTextView, context: Context) {
        context.coordinator.box = $box
        if view.text != box.text { view.attributedText = box.attributedText }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusedTextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(72, fitted.height))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var box: Binding<TextElement>

        init(box: Binding<TextElement>) { self.box = box }

        func textViewDidChange(_ textView: UITextView) {
            update(from: textView, keepsFormatting: box.wrappedValue.richText != nil)
        }

        func update(from view: UITextView, keepsFormatting: Bool) {
            guard let text = view.attributedText else { return }
            var updated = box.wrappedValue
            updated.text = text.string
            updated.richText = keepsFormatting && text.length > 0
                ? try? text.data(from: NSRange(location: 0, length: text.length),
                                 documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) : nil
            box.wrappedValue = updated
        }
    }

    final class FocusedTextView: UITextView {
        private var requestedFocus = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, !requestedFocus { requestedFocus = becomeFirstResponder() }
        }
    }
}
