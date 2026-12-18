import SwiftUI
import UIKit

/// Viewport-only mounting point for #184. Keep the paper outside this observation boundary.
/// During a drag, keep translation local to the card and commit its final top-left only once.
struct FloatingMarginCardsOverlay: View, Equatable {
    let store: FloatingMarginCardStore
    let viewport: CGRect
    let actions: FloatingMarginActions

    @State private var isSwitcherExpanded = false

    // Keep the UIKit hosts mounted across editor pan/zoom updates. Observation still
    // invalidates individual cards, the membership list and the capacity notice.
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.store === rhs.store && lhs.viewport == rhs.viewport && lhs.actions.scope == rhs.actions.scope
    }

    var body: some View {
        let frontZIndex = store.cards.map(\.zIndex).max() ?? 0

        ZStack(alignment: .topLeading) {
            ForEach(store.cards) { card in
                FloatingMarginCardWindow(
                    card: card,
                    viewport: viewport,
                    actions: actions,
                    isFront: card.zIndex == frontZIndex
                )
            }
        }
        .frame(width: viewport.width, height: viewport.height, alignment: .topLeading)
        .onChange(of: viewport, initial: true) { _, rect in store.reflow(in: rect) }
        .onChange(of: store.cards.count) { _, count in
            if count < 2 && isSwitcherExpanded {
                isSwitcherExpanded = false
            }
        }
        .overlay(alignment: .bottom) {
            if let notice = store.capacityNotice {
                FloatingMarginCapacityToast(message: notice)
                    .padding(.bottom, 10)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("marginNote.capacityNotice")
                    .task(id: notice) {
                        try? await Task.sleep(for: .seconds(2))
                        if !Task.isCancelled { store.clearNotice() }
                    }
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if store.cards.count >= 2 {
                VStack(alignment: .trailing, spacing: 8) {
                    if isSwitcherExpanded {
                        let menuHeight = CGFloat(store.cards.count) * 34 + 12
                        FloatingMarginCardHost(
                            accessibilityIdentifier: "marginNote.switcher.menu",
                            content: FloatingMarginSwitcherMenu(
                                cards: store.cards,
                                frontZIndex: frontZIndex,
                                onSelect: { cardID in
                                    actions.raise(cardID)
                                    isSwitcherExpanded = false
                                }
                            )
                        )
                        .frame(width: 236, height: menuHeight)
                    }

                    FloatingMarginCardHost(
                        content: FloatingMarginSwitcherToggle(
                            count: store.cards.count,
                            isExpanded: isSwitcherExpanded,
                            onTap: {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    isSwitcherExpanded.toggle()
                                }
                            }
                        )
                    )
                    .frame(width: 114, height: 34)
                }
                .padding(.trailing, 8)
                .padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Single Card Window (Local @GestureState Drag + Stable Identity)

private struct FloatingMarginCardWindow: View {
    let card: FloatingMarginCardState
    let viewport: CGRect
    let actions: FloatingMarginActions
    let isFront: Bool

    @GestureState private var dragTranslation: CGSize = .zero
    @GestureState private var isDragging = false
    @State private var dragStartOrigin: CGPoint?
    @State private var dragActions: FloatingMarginActions?

    private var displayedOrigin: CGPoint {
        guard isDragging || dragStartOrigin != nil else {
            return card.position
        }
        let base = dragStartOrigin ?? card.position
        let raw = CGPoint(
            x: base.x + dragTranslation.width,
            y: base.y + dragTranslation.height
        )
        return FloatingMarginLayout.clamp(origin: raw, size: card.size, in: viewport)
    }

    /// Reserve trailing header width for action buttons so the drag strip never steals button taps.
    private var trailingHeaderButtonAllowance: CGFloat {
        if case .composer = card.source {
            return 44
        }
        if card.savedNote != nil && !card.isStreaming {
            return 98
        }
        return 44
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named("editorViewport"))
            .updating($isDragging) { _, state, transaction in
                transaction.animation = nil
                state = true
            }
            .updating($dragTranslation) { value, state, transaction in
                transaction.animation = nil
                state = value.translation
            }
            .onChanged { _ in
                if dragStartOrigin == nil {
                    dragStartOrigin = card.position
                    dragActions = actions
                    actions.raise(card.id)
                }
            }
            .onEnded { value in
                let base = dragStartOrigin ?? card.position
                let capturedActions = dragActions ?? actions
                let raw = CGPoint(
                    x: base.x + value.translation.width,
                    y: base.y + value.translation.height
                )
                let finalOrigin = FloatingMarginLayout.clamp(origin: raw, size: card.size, in: viewport)
                dragStartOrigin = nil
                dragActions = nil
                capturedActions.commitPosition(card.id, finalOrigin)
            }
    }

    var body: some View {
        let origin = displayedOrigin

        ZStack(alignment: .topLeading) {
            FloatingMarginHostedCard(card: card, actions: actions, isFront: isFront)
                .equatable()
                .frame(width: card.size.width, height: card.size.height)

            FloatingMarginDragHitTarget(
                accessibilityIdentifier: "marginNote.drag.\(card.id.uuidString)"
            )
            .frame(
                width: max(48, card.size.width - trailingHeaderButtonAllowance),
                height: FloatingMarginCardMetrics.headerHeight
            )
            .contentShape(Rectangle())
            .gesture(dragGesture)
            .simultaneousGesture(TapGesture().onEnded { actions.raise(card.id) })
        }
        .frame(width: card.size.width, height: card.size.height, alignment: .topLeading)
        .offset(x: origin.x, y: origin.y)
        .transaction { transaction in
            if isDragging {
                transaction.animation = nil
            }
        }
        .zIndex(card.zIndex)
        .onChange(of: isDragging) { _, dragging in
            if !dragging {
                dragStartOrigin = nil
                dragActions = nil
            }
        }
    }
}

/// Equatable wrapper preventing UIHostingController rootView churn during 120fps drag frames.
private struct FloatingMarginHostedCard: View, Equatable {
    let card: FloatingMarginCardState
    let actions: FloatingMarginActions
    let isFront: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.card.id == rhs.card.id
            && lhs.isFront == rhs.isFront
            && lhs.actions.scope == rhs.actions.scope
    }

    var body: some View {
        FloatingMarginCardHost(
            accessibilityIdentifier: "marginNote.window.\(card.id.uuidString)",
            content: FloatingMarginBody(card: card, actions: actions, isFront: isFront)
        )
    }
}

// MARK: - High-Contrast Frosted Card Container

enum FloatingMarginCardMetrics {
    static let cornerRadius: CGFloat = 14
    static let headerHeight: CGFloat = 44
}

private struct FloatingMarginBody: View {
    let card: FloatingMarginCardState
    let actions: FloatingMarginActions
    let isFront: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: FloatingMarginCardMetrics.cornerRadius, style: .continuous)
    }

    private var backingColor: Color {
        if colorScheme == .dark {
            return Color(red: 0.11, green: 0.12, blue: 0.15)
                .opacity(reduceTransparency ? 1.0 : (isFront ? 0.84 : 0.79))
        } else {
            return Color(uiColor: .systemBackground)
                .opacity(reduceTransparency ? 1.0 : (isFront ? 0.86 : 0.81))
        }
    }

    private var borderColor: Color {
        if colorScheme == .dark {
            return Color.white.opacity(isFront ? 0.22 : 0.11)
        } else {
            return Color.black.opacity(isFront ? 0.15 : 0.085)
        }
    }

    private var shadowColor: Color {
        if colorScheme == .dark {
            return Color.black.opacity(isFront ? 0.44 : 0.24)
        } else {
            return Color.black.opacity(isFront ? 0.14 : 0.065)
        }
    }

    private var shadowRadius: CGFloat { isFront ? 13 : 5 }
    private var shadowY: CGFloat { isFront ? 5 : 2 }

    var body: some View {
        Group {
            if case .composer(let quote) = card.source {
                AIMarginInlineAskView(
                    quote: quote,
                    isBottomSheet: true,
                    isFront: isFront,
                    onSubmit: { actions.submit(card.id, $0) },
                    onOpenSidebar: { actions.openAskInSidebar(card.id) },
                    onDismiss: { actions.collapse(card.id) }
                )
            } else {
                AIMarginAnswerView(card: card, actions: actions, isFront: isFront)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            ZStack {
                if !reduceTransparency {
                    cardShape.fill(.regularMaterial)
                }
                cardShape.fill(backingColor)
            }
            .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowY)
        }
        .clipShape(cardShape)
        .overlay {
            cardShape.strokeBorder(borderColor, lineWidth: 0.5)
        }
        .contentShape(cardShape)
        .simultaneousGesture(TapGesture().onEnded { actions.raise(card.id) })
    }
}

// MARK: - Capacity Notice Toast

private struct FloatingMarginCapacityToast: View {
    let message: String
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(colorScheme == .dark ? Color.white : Color(red: 0.10, green: 0.11, blue: 0.14))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background {
            ZStack {
                if !reduceTransparency {
                    Capsule().fill(.regularMaterial)
                }
                Capsule().fill(
                    colorScheme == .dark
                        ? Color(red: 0.13, green: 0.14, blue: 0.17).opacity(reduceTransparency ? 1.0 : 0.88)
                        : Color(uiColor: .systemBackground).opacity(reduceTransparency ? 1.0 : 0.90)
                )
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.12), radius: 10, x: 0, y: 4)
        }
        .overlay {
            Capsule().strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12),
                lineWidth: 0.5
            )
        }
    }
}

// MARK: - Multi-Card Overlap Switcher Capsule

private struct FloatingMarginSwitcherMenu: View {
    let cards: [FloatingMarginCardState]
    let frontZIndex: Double
    let onSelect: (UUID) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var surfaceFill: Color {
        if colorScheme == .dark {
            return Color(red: 0.12, green: 0.13, blue: 0.16).opacity(reduceTransparency ? 1.0 : 0.90)
        } else {
            return Color(uiColor: .systemBackground).opacity(reduceTransparency ? 1.0 : 0.92)
        }
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)
    }

    private var inkColor: Color {
        colorScheme == .dark ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.09, green: 0.10, blue: 0.13)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(cards) { card in
                let isTop = card.zIndex == frontZIndex
                let label = card.quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayTitle = label.isEmpty ? card.title : label
                Button {
                    onSelect(card.id)
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(card.tint.accentColor(for: colorScheme))
                            .frame(width: 7, height: 7)
                        Text(displayTitle)
                            .font(.system(size: 12.5, weight: isTop ? .semibold : .regular))
                            .foregroundStyle(inkColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if isTop {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(card.tint.accentColor(for: colorScheme))
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isTop ? card.tint.accentColor(for: colorScheme).opacity(0.14) : .clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("marginNote.switcher.item.\(card.id.uuidString)")
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
            ZStack {
                if !reduceTransparency { shape.fill(.regularMaterial) }
                shape.fill(surfaceFill)
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.40 : 0.14), radius: 12, x: 0, y: 5)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 0.5)
        }
    }
}

private struct FloatingMarginSwitcherToggle: View {
    let count: Int
    let isExpanded: Bool
    let onTap: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var surfaceFill: Color {
        if colorScheme == .dark {
            return Color(red: 0.12, green: 0.13, blue: 0.16).opacity(reduceTransparency ? 1.0 : 0.90)
        } else {
            return Color(uiColor: .systemBackground).opacity(reduceTransparency ? 1.0 : 0.92)
        }
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.12)
    }

    private var inkColor: Color {
        colorScheme == .dark ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color(red: 0.09, green: 0.10, blue: 0.13)
    }

    private var mutedInkColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.60) : Color.black.opacity(0.54)
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(AIMarginNoteTint.indigo.accentColor(for: colorScheme))
                Text("\(count) 张批注")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(inkColor)
                    .lineLimit(1)
                Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(mutedInkColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                ZStack {
                    if !reduceTransparency { Capsule().fill(.regularMaterial) }
                    Capsule().fill(surfaceFill)
                }
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.12), radius: 8, x: 0, y: 3)
            }
            .overlay {
                Capsule().strokeBorder(borderColor, lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("已开批注切换")
        .accessibilityIdentifier("marginNote.switcher.toggle")
    }
}

// MARK: - UIKit Touch Hosts (FloatingMarginInteractionHost)

/// The marker must be an ancestor of the actual touched UIView. A background/sibling
/// representable would not protect TextEditor, ScrollView and SwiftUI button descendants.
private final class FloatingMarginSurface: UIView, FloatingMarginInteractionHost {}

private struct FloatingMarginDragHitTarget: UIViewRepresentable {
    let accessibilityIdentifier: String

    func makeUIView(context: Context) -> FloatingMarginSurface {
        let view = FloatingMarginSurface()
        view.backgroundColor = .clear
        view.isOpaque = false
        view.isUserInteractionEnabled = true
        view.isAccessibilityElement = true
        view.accessibilityLabel = "拖动批注卡片"
        view.accessibilityIdentifier = accessibilityIdentifier
        return view
    }

    func updateUIView(_ uiView: FloatingMarginSurface, context: Context) {
        if uiView.accessibilityIdentifier != accessibilityIdentifier {
            uiView.accessibilityIdentifier = accessibilityIdentifier
        }
    }
}

struct FloatingMarginCardHost<Content: View>: UIViewControllerRepresentable {
    var accessibilityIdentifier: String? = nil
    let content: Content

    func makeUIViewController(context: Context) -> UIViewController {
        let container = UIViewController()
        let surface = FloatingMarginSurface()
        surface.backgroundColor = .clear
        surface.isAccessibilityElement = false
        if let accessibilityIdentifier {
            surface.accessibilityIdentifier = accessibilityIdentifier
            surface.accessibilityContainerType = .semanticGroup
        }
        container.view = surface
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
        if controller.view.accessibilityIdentifier != accessibilityIdentifier {
            controller.view.accessibilityIdentifier = accessibilityIdentifier
            controller.view.accessibilityContainerType = accessibilityIdentifier == nil ? .none : .semanticGroup
        }
        (controller.children.first as? UIHostingController<Content>)?.rootView = content
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewController, context: Context) -> CGSize? {
        if let width = proposal.width, let height = proposal.height {
            return CGSize(width: width, height: height)
        }
        guard let child = uiViewController.children.first as? UIHostingController<Content> else {
            return nil
        }
        let target = CGSize(
            width: proposal.width ?? UIView.layoutFittingCompressedSize.width,
            height: proposal.height ?? UIView.layoutFittingCompressedSize.height
        )
        return child.sizeThatFits(in: target)
    }
}
