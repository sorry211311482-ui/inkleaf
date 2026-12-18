import Observation
import PDFKit
import XCTest
@testable import Inkleaf

final class FloatingMarginCardStateTests: XCTestCase {
    private let viewport = CGRect(x: 12, y: 48, width: 1000, height: 740)

    private func note() -> AIMarginNote {
        AIMarginNote(id: UUID(), quotedText: "原文", contentMarkdown: "$x^2$", linePDFRects: [],
                     normalizedFallbackRect: AIMarginCodableRect(CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.1)),
                     preferredSide: .trailing, tint: .teal, isCollapsed: true,
                     conversationID: UUID(), assistantMessageID: UUID(), createdAt: Date(), modifiedAt: Date())
    }

    private func quote(_ pageID: UUID) -> AIQuoteContext {
        AIQuoteContext(text: "selected text", notebookName: "test", sourceKind: .pdfSelection,
                       anchor: AIQuotedSelectionAnchor(pageID: pageID, linePDFRects: []))
    }

    @MainActor
    func testCapacityDeduplicationRaiseAndUnderlineTogglePreserveOtherCards() throws {
        let store = FloatingMarginCardStore()
        store.reflow(in: viewport)
        let scope = store.activate(notebookID: UUID(), pageID: UUID())
        let controller = AIChatController(keychain: InMemoryAIKeychainStore())
        let notes = (0..<6).map { _ in note() }
        for note in notes.prefix(5) { store.openSaved(note, in: scope, controller: controller) }
        let original = store.cards.map(\.id)
        let first = try XCTUnwrap(store.cards.first)
        let second = store.cards[1]
        store.beginEdit(first.id, in: scope)
        first.editDraft = "独立草稿"
        store.raise(second.id, in: scope)
        XCTAssertGreaterThan(second.zIndex, first.zIndex)
        XCTAssertTrue(store.openSaved(notes[0], in: scope, controller: controller) === first)
        XCTAssertGreaterThan(first.zIndex, second.zIndex)
        XCTAssertNil(store.capacityNotice)
        XCTAssertNil(store.openSaved(notes[5], in: scope, controller: controller))
        XCTAssertNotNil(store.capacityNotice)
        XCTAssertNil(store.compose(quote(scope.pageID), in: scope))
        XCTAssertEqual(store.cards.map(\.id), original)
        XCTAssertEqual(store.openNoteIDs, Set(notes.prefix(5).map(\.id)))
        XCTAssertEqual(first.editDraft, "独立草稿")
        store.openSaved(notes[1], in: scope, controller: controller, toggle: true)
        XCTAssertNil(store.capacityNotice)
        XCTAssertEqual(store.cards.count, 4)
        XCTAssertFalse(store.openNoteIDs.contains(notes[1].id))
        XCTAssertTrue(first.isEditing)
        let composer = try XCTUnwrap(store.compose(quote(scope.pageID), in: scope))
        XCTAssertEqual(store.unsavedAnchors[composer.id]?.pageID, scope.pageID)
        XCTAssertEqual(store.openNoteIDs.count, 4)
        store.collapse(composer.id, in: scope)
        XCTAssertTrue(store.unsavedAnchors.isEmpty)
        XCTAssertEqual(store.cards.count, 4)
    }

    @MainActor
    func testPaperObservationIgnoresDraftPositionZOrderAndContentChanges() throws {
        let store = FloatingMarginCardStore()
        let scope = store.activate(notebookID: UUID(), pageID: UUID())
        store.reflow(in: viewport)
        let controller = AIChatController(keychain: InMemoryAIKeychainStore())
        var saved = note()
        let card = try XCTUnwrap(store.openSaved(saved, in: scope, controller: controller))
        store.openSaved(note(), in: scope, controller: controller)
        withObservationTracking {
            _ = store.openNoteIDs
            _ = store.unsavedAnchors
            _ = store.cards
        } onChange: {
            XCTFail("Non-structural changes must not invalidate paper or collection observers")
        }
        store.beginEdit(card.id, in: scope)
        card.editDraft = "局部编辑"
        store.commitPosition(card.id, .zero, in: scope)
        saved.contentMarkdown = "新正文"
        store.setSaved(saved, for: card.id, in: scope)
        XCTAssertEqual(card.contentMarkdown, "新正文")
        XCTAssertEqual(card.editDraft, "局部编辑")
        XCTAssertEqual(card.position, viewport.origin)
        XCTAssertTrue(card.hasManualPosition)
        store.cancelEdit(card.id, in: scope)
        XCTAssertFalse(card.isEditing)
        XCTAssertTrue(card.editDraft.isEmpty)
    }

    @MainActor
    func testUnpinRepinAndReconcileReuseCardAndKeepItsPosition() throws {
        let store = FloatingMarginCardStore()
        let scope = store.activate(notebookID: UUID(), pageID: UUID())
        store.reflow(in: viewport)
        let controller = AIChatController(keychain: InMemoryAIKeychainStore())
        var saved = note()
        let card = try XCTUnwrap(store.openSaved(saved, in: scope, controller: controller))
        let origin = CGPoint(x: 120, y: 90)
        store.commitPosition(card.id, origin, in: scope)
        store.setSaved(nil, for: card.id, in: scope)
        XCTAssertTrue(store.openNoteIDs.isEmpty)
        XCTAssertNotNil(store.unsavedAnchors[card.id])
        XCTAssertNotNil(card.session.pinRequest)
        saved.id = UUID()
        XCTAssertTrue(store.openSaved(saved, in: scope, controller: controller) === card)
        XCTAssertEqual(store.openNoteIDs, [saved.id])
        XCTAssertTrue(store.unsavedAnchors.isEmpty)
        XCTAssertEqual(card.position, origin)
        saved.contentMarkdown = "撤销到旧版"
        store.reconcile([saved], in: scope)
        XCTAssertEqual(card.contentMarkdown, saved.contentMarkdown)
        store.reconcile([], in: scope)
        XCTAssertTrue(store.cards.isEmpty)
        XCTAssertTrue(store.openNoteIDs.isEmpty)
    }

    @MainActor
    func testPageReturnExitAndNotebookSwitchInvalidateDragAndLateCompletions() throws {
        let store = FloatingMarginCardStore()
        store.reflow(in: viewport)
        let first = store.activate(notebookID: UUID(), pageID: UUID())
        XCTAssertEqual(store.activate(notebookID: first.notebookID, pageID: first.pageID), first)
        let quote = quote(first.pageID)
        let original = try XCTUnwrap(store.compose(quote, in: first))
        var late = original.session
        late.contentMarkdown = "迟到"
        let next = store.activate(notebookID: first.notebookID, pageID: UUID())
        XCTAssertGreaterThan(next.generation, first.generation)
        XCTAssertNil(store.compose(quote, in: first))
        XCTAssertNil(store.compose(quote, in: next))
        let back = store.activate(notebookID: first.notebookID, pageID: first.pageID)
        let fresh = try XCTUnwrap(store.compose(quote, in: back))
        let initial = fresh.position
        store.commitPosition(fresh.id, .zero, in: first)
        store.receive(late, for: fresh.id, in: first)
        store.collapse(fresh.id, in: first)
        XCTAssertEqual(fresh.position, initial)
        XCTAssertFalse(fresh.hasManualPosition)
        XCTAssertEqual(fresh.contentMarkdown, "")
        XCTAssertEqual(store.cards.map(\.id), [fresh.id])
        store.deactivate()
        XCTAssertNil(store.scope)
        XCTAssertTrue(store.unsavedAnchors.isEmpty)
        let reopened = store.activate(notebookID: first.notebookID, pageID: first.pageID)
        XCTAssertGreaterThan(reopened.generation, back.generation)
        XCTAssertNil(store.compose(quote, in: back))
        let other = store.activate(notebookID: UUID(), pageID: first.pageID)
        XCTAssertGreaterThan(other.generation, reopened.generation)
        XCTAssertNil(store.compose(quote, in: reopened))
    }

    func testCascadeWrapsColumnsAndAvoidsOccupiedHeaders() {
        let size = FloatingMarginLayout.size(in: viewport)
        XCTAssertEqual(size, CGSize(width: 320, height: 300))
        var occupied: [CGRect] = []
        for i in 0..<5 {
            let point = FloatingMarginLayout.initialOrigin(index: i, size: size, in: viewport, occupied: occupied)
            XCTAssertEqual(point, CGPoint(x: 692 - 24 * i, y: 48 + 44 * i))
            occupied.append(CGRect(origin: point, size: size))
        }
        let replacement = FloatingMarginLayout.initialOrigin(index: 4, size: size, in: viewport,
                                                              occupied: Array(occupied.dropFirst()))
        XCTAssertEqual(replacement, occupied.first?.origin)
        let short = CGRect(x: 0, y: 0, width: 1050, height: 360)
        let third = FloatingMarginLayout.initialOrigin(index: 2, size: size, in: short, occupied: [])
        XCTAssertEqual(third.y, 0)
        XCTAssertLessThan(third.x, short.width - 2 * size.width)
        XCTAssertTrue(short.contains(CGRect(origin: third, size: size)))
    }

    func testClampAllEdgesCornersAndInvalidCoordinates() {
        let size = FloatingMarginLayout.size(in: viewport)
        for (x, expectedX): (CGFloat, CGFloat) in [(-400, 12), (380, 380), (1300, 692)] {
            for (y, expectedY): (CGFloat, CGFloat) in [(-300, 48), (320, 320), (1100, 488)] {
                XCTAssertEqual(FloatingMarginLayout.clamp(origin: CGPoint(x: x, y: y), size: size, in: viewport),
                               CGPoint(x: expectedX, y: expectedY))
            }
        }
        let invalid = CGPoint(x: CGFloat.nan, y: CGFloat.infinity)
        XCTAssertEqual(FloatingMarginLayout.clamp(origin: invalid, size: size, in: viewport), viewport.origin)
        XCTAssertEqual(FloatingMarginLayout.size(in: .null), .zero)
        let tiny = CGRect(x: 16, y: 12, width: 220, height: 190)
        XCTAssertEqual(FloatingMarginLayout.size(in: tiny).width, tiny.width)
        XCTAssertLessThanOrEqual(FloatingMarginLayout.size(in: tiny).height, tiny.height)
        XCTAssertEqual(FloatingMarginLayout.clamp(origin: .zero, size: size, in: tiny), tiny.origin)
    }

    @MainActor
    func testViewportReflowKeepsRelativeManualPositionAndFitsNarrowWindows() throws {
        let store = FloatingMarginCardStore()
        let scope = store.activate(notebookID: UUID(), pageID: UUID())
        store.reflow(in: viewport)
        let card = try XCTUnwrap(store.compose(quote(scope.pageID), in: scope))
        store.commitPosition(card.id, CGPoint(x: 352, y: 158), in: scope)
        store.reflow(in: CGRect(x: 0, y: 0, width: 720, height: 500))
        XCTAssertEqual(card.position, CGPoint(x: 200, y: 50))
        let split = CGRect(x: 0, y: 0, width: 240, height: 230)
        store.reflow(in: split)
        XCTAssertTrue(split.contains(CGRect(origin: card.position, size: card.size)))
        store.reflow(in: viewport)
        XCTAssertEqual(card.position, CGPoint(x: 352, y: 158))
    }

    func testNarrowAndShortViewportsExposeAllFiveHeaders() {
        for (width, height) in [(260, 220), (320, 440), (640, 340), (720, 310), (1070, 280)] {
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            let size = FloatingMarginLayout.size(in: bounds)
            var occupied: [CGRect] = []
            for index in 0..<5 {
                let origin = FloatingMarginLayout.initialOrigin(index: index, size: size,
                                                                in: bounds, occupied: occupied)
                let frame = CGRect(origin: origin, size: size)
                XCTAssertTrue(bounds.contains(frame))
                for previous in occupied {
                    XCTAssertFalse(frame.contains(CGPoint(x: previous.midX, y: previous.minY + 10)))
                }
                occupied.append(frame)
            }
        }
    }
}
