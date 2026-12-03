import SwiftUI
import UIKit

extension TextElement {
    var displayHeight: CGFloat {
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: max(1, width - 10), height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: UIFont.systemFont(ofSize: Self.fontSize)], context: nil)
        return ceil(bounds.height) + 16
    }
}

struct TextBoxLabel: View {
    let box: TextElement

    var body: some View {
        Text(box.text)
            .font(.system(size: TextElement.fontSize))
            .foregroundStyle(box.color.color)
            .padding(.horizontal, 5)
            .padding(.vertical, 8)
            .frame(width: box.width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct TextBoxSelection: View {
    let box: TextElement
    let pageID: UUID
    let pageSize: CGSize
    let onChange: (TextElement) -> Void

    @GestureState private var movement: CGSize = .zero
    @GestureState private var widthChange: CGFloat = 0

    var body: some View {
        let preview = adjusted(movement: movement, widthChange: widthChange)
        TextBoxLabel(box: preview)
            .contentShape(Rectangle())
            .gesture(drag)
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
    @Binding var text: String
    let color: Color

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> FocusedTextView {
        let view = FocusedTextView()
        view.text = text
        view.textColor = UIColor(color)
        view.font = .systemFont(ofSize: TextElement.fontSize)
        view.backgroundColor = .clear
        view.isScrollEnabled = false
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "editor.text.input"
        view.accessibilityLabel = "输入文本"
        return view
    }

    func updateUIView(_ view: FocusedTextView, context: Context) {
        context.coordinator.text = $text
        if view.text != text { view.text = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: FocusedTextView, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let fitted = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: max(72, fitted.height))
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>

        init(text: Binding<String>) { self.text = text }

        func textViewDidChange(_ textView: UITextView) { text.wrappedValue = textView.text ?? "" }
    }

    final class FocusedTextView: UITextView {
        private var requestedFocus = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil, !requestedFocus { requestedFocus = becomeFirstResponder() }
        }
    }
}
