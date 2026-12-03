import SwiftUI
import UIKit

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
