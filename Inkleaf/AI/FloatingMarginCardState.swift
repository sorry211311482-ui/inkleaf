import Combine
import Foundation
import Observation

/// A new generation is issued even when the user returns to the very same page.
struct FloatingMarginScope: Equatable, Hashable, Sendable {
    let notebookID: UUID
    let pageID: UUID
    let generation: UInt64
}

enum FloatingMarginCardSource: Equatable {
    case saved(noteID: UUID)
    case composer(quote: AIQuoteContext)
    case live(sessionID: UUID)
    case result(session: AIMarginLiveSession)
    case failed(quote: AIQuoteContext, action: AIQuickAction, message: String)
}

/// Adopt on a UIView enclosing only the card's interactive content.
protocol FloatingMarginInteractionHost: AnyObject {}

/// The overlay captures these callbacks once per scope. IDs are card IDs, never note IDs.
/// Positions are top-left points in the usable viewport's local coordinate space.
@MainActor
struct FloatingMarginActions {
    let scope: FloatingMarginScope
    let raise: (UUID) -> Void
    let commitPosition: (UUID, CGPoint) -> Void
    let collapse: (UUID) -> Void
    let beginEdit: (UUID) -> Void
    let saveEdit: (UUID, String) -> Void
    let cancelEdit: (UUID) -> Void
    let delete: (UUID) -> Void
    let toggleSave: (UUID) -> Void
    let followUp: (UUID) -> Void
    let submit: (UUID, String) -> Void
    let retry: (UUID) -> Void
    let openAskInSidebar: (UUID) -> Void
}

@MainActor @Observable
final class FloatingMarginCardState: Identifiable {
    let id = UUID()
    let scope: FloatingMarginScope
    fileprivate(set) var source: FloatingMarginCardSource
    fileprivate(set) var position: CGPoint
    fileprivate(set) var size: CGSize
    fileprivate(set) var zIndex: Double
    // Keep the last user placement as reference, so a split view with zero horizontal
    // travel cannot erase the relative position when it expands again.
    fileprivate var placement: (origin: CGPoint, size: CGSize, viewport: CGRect)?
    var hasManualPosition: Bool { placement != nil }
    fileprivate(set) var isEditing = false
    var editDraft = ""

    // One value snapshot for a delta or terminal update. No controller dependency in the card.
    fileprivate(set) var session: AIMarginLiveSession
    fileprivate(set) var savedNote: AIMarginNote?
    fileprivate(set) var quote: AIQuoteContext?
    var quotedText: String { session.quotedText }
    var title: String { session.questionTitle }
    var contentMarkdown: String { session.contentMarkdown }
    var isStreaming: Bool { session.isStreaming }
    var errorMessage: String? { session.errorMessage }
    var savedNoteID: UUID? { session.savedNoteID }
    var conversationID: UUID? { session.conversationID }
    var assistantMessageID: UUID? { session.assistantMessageID }
    var modelName: String? { session.modelName }
    var tint: AIMarginNoteTint { savedNote?.tint ?? .indigo }

    fileprivate init(scope: FloatingMarginScope, source: FloatingMarginCardSource,
                     session: AIMarginLiveSession, position: CGPoint, size: CGSize, zIndex: Double) {
        self.scope = scope
        self.source = source
        self.session = session
        self.position = position
        self.size = size
        self.zIndex = zIndex
    }
}

@MainActor @Observable
final class FloatingMarginCardStore {
    nonisolated static let maxVisibleCards = 5
    private(set) var scope: FloatingMarginScope?
    private(set) var cards: [FloatingMarginCardState] = []
    private(set) var capacityNotice: String?

    // These are the paper's only subscriptions. A drag, draft or delta must not publish either.
    private(set) var openNoteIDs: Set<UUID> = []
    private(set) var unsavedAnchors: [UUID: AIQuotedSelectionAnchor] = [:]

    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private var viewport: CGRect = .zero
    @ObservationIgnored private var front: Double = 0
    @ObservationIgnored private weak var streamController: AIChatController?
    @ObservationIgnored private var subscription: AnyCancellable?

    @discardableResult
    func activate(notebookID: UUID, pageID: UUID) -> FloatingMarginScope {
        if let scope, scope.notebookID == notebookID, scope.pageID == pageID { return scope }
        deactivate()
        let next = FloatingMarginScope(notebookID: notebookID, pageID: pageID, generation: generation)
        scope = next
        return next
    }

    func deactivate() {
        generation &+= 1
        scope = nil
        subscription = nil
        if let sessionID = streamController?.activeMarginSession?.id,
           cards.contains(where: { $0.session.id == sessionID }) {
            streamController?.dismissActiveMarginSession()
        }
        streamController = nil
        cards.removeAll()
        openNoteIDs.removeAll()
        unsavedAnchors.removeAll()
        capacityNotice = nil
        front = 0
    }

    func card(_ id: UUID, in scope: FloatingMarginScope) -> FloatingMarginCardState? {
        guard self.scope == scope else { return nil }
        return cards.first { $0.id == id }
    }

    func clearNotice() { capacityNotice = nil }

    private func hasRoom() -> Bool {
        guard cards.count < Self.maxVisibleCards else {
            capacityNotice = "同页最多展开 5 张批注，请先收起一张。"
            return false
        }
        return true
    }

    private func append(_ source: FloatingMarginCardSource, session: AIMarginLiveSession,
                        in scope: FloatingMarginScope) -> FloatingMarginCardState {
        let size = FloatingMarginLayout.size(in: viewport)
        let origin = FloatingMarginLayout.initialOrigin(index: cards.count, size: size, in: viewport,
                                                        occupied: cards.map { CGRect(origin: $0.position, size: $0.size) })
        front += 1
        let card = FloatingMarginCardState(scope: scope, source: source, session: session,
                                           position: origin, size: size, zIndex: front)
        cards.append(card)
        capacityNotice = nil
        return card
    }

    /// The store has exactly one (notebookID, pageID) at a time, and at most five entries.
    @discardableResult
    func openSaved(_ note: AIMarginNote, in scope: FloatingMarginScope,
                   controller: AIChatController, toggle: Bool = false) -> FloatingMarginCardState? {
        guard self.scope == scope else { return nil }
        if let existing = cards.first(where: { $0.savedNoteID == note.id }) {
            if toggle {
                collapse(existing.id, in: scope)
                return nil
            }
            raise(existing.id, in: scope)
            return existing
        }
        // Pinning a finished response in the sidebar must reuse its card, even at capacity.
        if let message = note.assistantMessageID,
           let result = cards.first(where: { $0.savedNoteID == nil && $0.assistantMessageID == message }) {
            setSaved(note, for: result.id, in: scope)
            raise(result.id, in: scope)
            return result
        }
        guard hasRoom() else { return nil }
        let session = controller.savedMarginSnapshot(note, on: scope.pageID)
        let card = append(.saved(noteID: note.id), session: session, in: scope)
        card.savedNote = note
        openNoteIDs.insert(note.id)
        return card
    }

    @discardableResult
    func compose(_ quote: AIQuoteContext, in scope: FloatingMarginScope) -> FloatingMarginCardState? {
        guard self.scope == scope, let anchor = quote.anchor, anchor.pageID == scope.pageID,
              hasRoom() else { return nil }
        let session = AIMarginLiveSession(id: UUID(), pageID: scope.pageID, action: .ask,
                                          questionTitle: "问 AI", quotedText: quote.text, anchor: anchor)
        let card = append(.composer(quote: quote), session: session, in: scope)
        card.quote = quote
        unsavedAnchors[card.id] = anchor
        return card
    }

    /// Check both capacity and request ownership *before* invoking the single-stream controller.
    @discardableResult
    func start(_ action: AIQuickAction, quote: AIQuoteContext, prompt: String? = nil,
               replacing id: UUID? = nil, in scope: FloatingMarginScope,
               controller: AIChatController) -> FloatingMarginCardState? {
        guard self.scope == scope, controller.notebookID == scope.notebookID,
              let anchor = quote.anchor, anchor.pageID == scope.pageID,
              [.ask, .translate, .explain].contains(action) else { return nil }
        let target = id.flatMap { card($0, in: scope) }
        if let target {
            switch target.source {
            case .composer(let original), .failed(let original, _, _):
                guard original == quote else { return nil }
            default: return nil
            }
        } else if id != nil || !hasRoom() { return nil }
        guard controller.activeMarginSession?.isStreaming != true, !cards.contains(where: \.isStreaming) else {
            capacityNotice = "已有回答正在生成，请稍后再提问。"
            return nil
        }

        subscription = nil
        controller.startInlineMarginAction(action, quote: quote, customPrompt: prompt)
        guard let session = controller.activeMarginSession, session.pageID == scope.pageID else { return nil }
        let card = target ?? append(.live(sessionID: session.id), session: session, in: scope)
        card.quote = quote
        card.source = .live(sessionID: session.id)
        if target == nil { unsavedAnchors[card.id] = anchor }
        else { raise(card.id, in: scope) }

        // @Published delivers the current snapshot synchronously, then each delta and the final
        // value. Never read the controller's (willSet) property from the subscriber.
        streamController = controller
        let cardID = card.id
        let sessionID = session.id
        subscription = controller.$activeMarginSession.sink { [weak self] value in
            guard let self, let current = self.card(cardID, in: scope),
                  current.source == .live(sessionID: sessionID) else { return }
            guard let value, value.id == sessionID else {
                var cancelled = current.session
                cancelled.isStreaming = false
                cancelled.errorMessage = "回答已中断，请重试。"
                self.receive(cancelled, for: cardID, in: scope)
                return
            }
            self.receive(value, for: cardID, in: scope)
        }
        return card
    }

    func receive(_ session: AIMarginLiveSession, for id: UUID, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope), session.pageID == scope.pageID,
              card.source == .live(sessionID: session.id), let quote = card.quote else { return }
        card.session = session
        guard !session.isStreaming else { return }
        if let message = session.errorMessage {
            card.source = .failed(quote: quote, action: session.action, message: message)
        } else {
            card.source = .result(session: session)
        }
    }

    func raise(_ id: UUID, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope), card.zIndex != front else { return }
        front += 1
        card.zIndex = front
    }

    func commitPosition(_ id: UUID, _ origin: CGPoint, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope) else { return }
        card.position = FloatingMarginLayout.clamp(origin: origin, size: card.size, in: viewport)
        card.placement = (card.position, card.size, viewport)
    }

    func reflow(in viewport: CGRect) {
        guard viewport != self.viewport, viewport.width > 0, viewport.height > 0,
              viewport.width.isFinite, viewport.height.isFinite else { return }
        let size = FloatingMarginLayout.size(in: viewport)
        var occupied: [CGRect] = []
        for card in cards {
            guard let placement = card.placement else { continue }
            card.position = FloatingMarginLayout.reflow(origin: placement.origin, size: placement.size,
                                                        from: placement.viewport, to: viewport)
            card.size = size
            occupied.append(CGRect(origin: card.position, size: size))
        }
        for (index, card) in cards.enumerated() where !card.hasManualPosition {
            card.position = FloatingMarginLayout.initialOrigin(index: index, size: size,
                                                               in: viewport, occupied: occupied)
            card.size = size
            occupied.append(CGRect(origin: card.position, size: size))
        }
        self.viewport = viewport
    }

    func collapse(_ id: UUID, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope) else { return }
        cards.removeAll { $0.id == id }
        if let noteID = card.savedNoteID { openNoteIDs.remove(noteID) }
        else { unsavedAnchors.removeValue(forKey: id) }
        if streamController?.activeMarginSession?.id == card.session.id {
            subscription = nil
            streamController?.dismissActiveMarginSession()
        }
        capacityNotice = nil
    }

    func beginEdit(_ id: UUID, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope), card.savedNote != nil, !card.isEditing else { return }
        raise(id, in: scope)
        card.editDraft = card.contentMarkdown
        card.isEditing = true
    }

    func cancelEdit(_ id: UUID, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope) else { return }
        card.editDraft = ""
        card.isEditing = false
    }

    func setSaved(_ note: AIMarginNote?, for id: UUID, in scope: FloatingMarginScope) {
        guard let card = card(id, in: scope), !card.isStreaming, card.errorMessage == nil else { return }
        if let note {
            guard !openNoteIDs.contains(note.id) || card.savedNoteID == note.id else { return }
            if let old = card.savedNoteID, old != note.id { openNoteIDs.remove(old) }
            if card.savedNoteID != note.id {
                openNoteIDs.insert(note.id)
                unsavedAnchors.removeValue(forKey: id)
            }
            card.session.contentMarkdown = note.contentMarkdown
            card.session.savedNoteID = note.id
            card.session.isSavedAsNote = true
            card.source = .saved(noteID: note.id)
        } else if let old = card.savedNoteID {
            openNoteIDs.remove(old)
            unsavedAnchors[id] = card.session.anchor
            card.session.savedNoteID = nil
            card.session.isSavedAsNote = false
            card.source = .result(session: card.session)
            cancelEdit(id, in: scope)
        }
        card.savedNote = note
        if let controller = streamController, controller.activeMarginSession?.id == card.session.id,
           controller.activeMarginSession?.savedNoteID != note?.id {
            controller.markActiveMarginSessionSaved(noteID: note?.id)
        }
    }

    /// Reflect model edits and undo/redo without replacing cards or their drafts.
    func reconcile(_ notes: [AIMarginNote], in scope: FloatingMarginScope) {
        guard self.scope == scope else { return }
        for card in cards {
            if let id = card.savedNoteID {
                guard let note = notes.first(where: { $0.id == id }) else {
                    collapse(card.id, in: scope)
                    continue
                }
                if note != card.savedNote { setSaved(note, for: card.id, in: scope) }
            } else if let messageID = card.assistantMessageID,
                      let note = notes.first(where: { $0.assistantMessageID == messageID }) {
                setSaved(note, for: card.id, in: scope)
            }
        }
    }
}

enum FloatingMarginLayout {
    private static let limit = FloatingMarginCardStore.maxVisibleCards
    private static let header: CGFloat = 44
    private static let gap: CGFloat = 12

    private static func length(_ value: CGFloat) -> CGFloat {
        value.isFinite ? max(0, value) : 0
    }

    private static func minimumRows(width: CGFloat, in viewport: CGRect) -> Int {
        let columns = max(1, Int(min(CGFloat(limit), (length(viewport.size.width) + gap) / (length(width) + gap))))
        return (limit + columns - 1) / columns
    }

    static func size(in viewport: CGRect) -> CGSize {
        let width = min(320, length(viewport.size.width))
        let height = length(viewport.size.height)
        let reserve = CGFloat(minimumRows(width: width, in: viewport) - 1) * header
        // On very short screens share the remaining 40% between exposed drag handles.
        return CGSize(width: width, height: min(300, max(height * 0.6, height - reserve)))
    }

    static func clamp(origin: CGPoint, size: CGSize, in viewport: CGRect) -> CGPoint {
        func axis(_ coordinate: CGFloat, _ start: CGFloat, _ extent: CGFloat, _ card: CGFloat) -> CGFloat {
            let lower = start.isFinite ? start : 0
            let upper = lower + max(0, length(extent) - length(card))
            guard coordinate.isFinite, upper.isFinite else { return lower }
            return min(upper, max(lower, coordinate))
        }
        return CGPoint(x: axis(origin.x, viewport.origin.x, viewport.size.width, size.width),
                       y: axis(origin.y, viewport.origin.y, viewport.size.height, size.height))
    }

    static func initialOrigin(index: Int, size: CGSize, in viewport: CGRect, occupied: [CGRect]) -> CGPoint {
        let first = clamp(origin: CGPoint(x: viewport.maxX, y: viewport.minY), size: size, in: viewport)
        let travel = max(0, length(viewport.size.height) - length(size.height))
        let rows = max(minimumRows(width: size.width, in: viewport),
                       Int(min(CGFloat(limit - 1), travel / header)) + 1)
        let step = min(header, travel / CGFloat(max(1, rows - 1)))
        // Prefer vertical cascading, then wrap left. Reuse a vacant slot after a collapse.
        var best = first
        var bestDistance: CGFloat = -1
        for slot in 0..<limit {
            let i = (max(0, index) % limit + slot) % limit
            let offset = CGFloat(i / rows) * (length(size.width) + gap) + CGFloat(i % rows) * 24
            let candidate = CGPoint(x: first.x - offset, y: first.y + CGFloat(i % rows) * step)
            let point = clamp(origin: candidate, size: size, in: viewport)
            let distance = occupied.map { max(abs($0.minX - point.x), abs($0.minY - point.y)) }.min() ?? .infinity
            if distance >= max(1, step) - 0.01 { return point }
            if distance > bestDistance {
                best = point
                bestDistance = distance
            }
        }
        return best
    }

    static func reflow(origin: CGPoint, size oldSize: CGSize, from old: CGRect, to viewport: CGRect) -> CGPoint {
        let newSize = size(in: viewport)
        let point = clamp(origin: origin, size: oldSize, in: old)
        func axis(_ position: CGFloat, _ start: CGFloat, _ travel: CGFloat,
                  _ newStart: CGFloat, _ newTravel: CGFloat) -> CGFloat {
            let fraction = travel > 0 ? (position - start) / travel : 0
            return newStart + fraction * max(0, newTravel)
        }
        let next = CGPoint(x: axis(point.x, old.minX, old.width - oldSize.width,
                                   viewport.minX, viewport.width - newSize.width),
                           y: axis(point.y, old.minY, old.height - oldSize.height,
                                   viewport.minY, viewport.height - newSize.height))
        return clamp(origin: next, size: newSize, in: viewport)
    }
}
