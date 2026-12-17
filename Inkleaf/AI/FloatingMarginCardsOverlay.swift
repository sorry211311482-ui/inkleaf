import SwiftUI
import UIKit

/// Viewport-only mounting point for #184. Keep the paper outside this observation boundary.
/// During a drag, keep translation local to the card and commit its final top-left only once.
struct FloatingMarginCardsOverlay: View, Equatable {
    let store: FloatingMarginCardStore
    let viewport: CGRect
    let actions: FloatingMarginActions

    // Keep the UIKit hosts mounted across editor pan/zoom updates. Observation still
    // invalidates individual cards, the membership list and the capacity notice.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.viewport == rhs.viewport && lhs.actions.scope == rhs.actions.scope
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(store.cards) { card in
                FloatingMarginCardHost(content: FloatingMarginBody(card: card, actions: actions))
                    .frame(width: card.size.width, height: card.size.height)
                    .offset(x: card.position.x, y: card.position.y)
                    .zIndex(card.zIndex)
            }
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .onChange(of: viewport, initial: true) { _, rect in store.reflow(in: rect) }
        .overlay(alignment: .bottom) {
            if let notice = store.capacityNotice {
                Text(notice)
                    .font(.callout)
                    .padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("marginNote.capacityNotice")
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { store.clearNotice() }
                    }
            }
        }
    }
}

private struct FloatingMarginBody: View {
    let card: FloatingMarginCardState
    let actions: FloatingMarginActions

    var body: some View {
        Group {
            if case .composer(let quote) = card.source {
                AIMarginInlineAskView(quote: quote, isBottomSheet: true,
                                      onSubmit: { actions.submit(card.id, $0) },
                                      onOpenSidebar: { actions.openAskInSidebar(card.id) },
                                      onDismiss: { actions.collapse(card.id) })
            } else {
                AIMarginAnswerView(card: card, actions: actions)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { actions.raise(card.id) })
    }
}

/// The marker must be an ancestor of the actual touched UIView. A background/sibling
/// representable would not protect TextEditor, ScrollView and SwiftUI button descendants.
private final class FloatingMarginSurface: UIView, FloatingMarginInteractionHost {}

struct FloatingMarginCardHost<Content: View>: UIViewControllerRepresentable {
    let content: Content

    func makeUIViewController(context: Context) -> UIViewController {
        let container = UIViewController()
        container.view = FloatingMarginSurface()
        let child = UIHostingController(rootView: content)
        child.view.backgroundColor = .clear
        child.view.frame = container.view.bounds
        child.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addChild(child)
        container.view.addSubview(child.view)
        child.didMove(toParent: container)
        return container
    }

    func updateUIViewController(_ controller: UIViewController, context: Context) {
        (controller.children.first as? UIHostingController<Content>)?.rootView = content
    }
}
