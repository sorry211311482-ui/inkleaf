import Combine
import Observation
import PDFKit
import XCTest
@testable import Inkleaf

final class AIMarginNoteEngineTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let notebook = Notebook(name: "批注测试", cover: .forest, paper: .lined)
    private var store: NotebookStore { NotebookStore(directory: root.appendingPathComponent("test.inkleaf")) }
    private let pill = CGSize(width: 48, height: 32)
    private let card = CGSize(width: 240, height: 160)

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private func note(lines: [CGRect] = [], source: PDFPageTextSource? = nil,
                      fallback: CGRect? = nil, side: AIMarginSide = .trailing) -> AIMarginNote {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        return AIMarginNote(
            id: UUID(), quotedText: "选区", contentMarkdown: "**答案** $x^2$",
            linePDFRects: lines.map(AIMarginCodableRect.init), textSource: source,
            normalizedFallbackRect: fallback.map(AIMarginCodableRect.init), preferredSide: side,
            tint: .teal, isCollapsed: true, conversationID: UUID(), assistantMessageID: UUID(),
            modelName: "test", createdAt: date, modifiedAt: date
        )
    }

    func testLegacyNotebookKeepsPageMetadataAndRoundTripsNewNotes() throws {
        let pageID = UUID()
        let assetID = UUID()
        let json = """
        {
          "version":1, "id":"\(notebook.id)", "name":"旧文档", "bookmarks":["\(pageID)"],
          "lastOpenedPageID":"\(pageID)", "pages":[{
            "id":"\(pageID)", "template":"grid", "title":"原页", "rotationDegrees":90,
            "pdfSource":{"assetID":"\(assetID)", "pageIndex":3, "pageWidth":400, "pageHeight":500},
            "createdAt":"2025-01-01T00:00:00Z", "modifiedAt":"2025-01-02T00:00:00Z"
          }]
        }
        """
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: store.directory.appendingPathComponent("notebook.json"))
        var document = try store.loadOrCreate(name: "新文档", defaultTemplate: .blank)
        let page = try XCTUnwrap(document.pages.first)
        XCTAssertTrue(page.aiMarginNotes.isEmpty)
        XCTAssertEqual(page.id, pageID)
        XCTAssertEqual(page.pdfSource?.assetID, assetID)
        XCTAssertEqual(page.rotationDegrees, 90)
        XCTAssertEqual(page.title, "原页")
        document.pages[0].aiMarginNotes = [
            note(lines: [CGRect(x: 10.5, y: 20, width: 100, height: 8)], source: .hybrid,
                 fallback: CGRect(x: 0.12, y: 0.25, width: 0.3, height: 0.05), side: .leading)
        ]
        try store.save(document)
        let reopened = try store.loadOrCreate(name: "新文档", defaultTemplate: .blank)
        XCTAssertEqual(reopened.pages, document.pages)
        XCTAssertEqual(reopened.name, "旧文档")
        XCTAssertEqual(reopened.bookmarks, [pageID])
        XCTAssertEqual(reopened.lastOpenedPageID, pageID)
    }

    @MainActor
    func testMarginNoteCRUDUndoRedoAndLookupIgnoreNoOps() throws {
        let model = EditorModel(notebook: notebook, store: store)
        let pageID = model.pages[0].id
        let original = note()
        let messageID = try XCTUnwrap(original.assistantMessageID)
        let undo = UndoManager()
        undo.groupsByEvent = false
        func record(_ action: () -> Void) {
            undo.beginUndoGrouping()
            action()
            undo.endUndoGrouping()
        }
        record { model.addMarginNote(original, to: pageID, undoManager: undo) }
        XCTAssertEqual(model.findMarginNote(byAssistantMessageID: messageID)?.pageID, pageID)
        XCTAssertTrue(model.isDirty)
        let revision = model.structureRevision
        let noOpUndo = UndoManager()
        model.addMarginNote(original, to: pageID, undoManager: noOpUndo)
        model.addMarginNote(note(), to: UUID(), undoManager: noOpUndo)
        model.updateMarginNote(original, on: pageID, undoManager: noOpUndo)
        model.updateMarginNote(note(), on: pageID, undoManager: noOpUndo)
        model.removeMarginNote(UUID(), on: pageID, undoManager: noOpUndo)
        XCTAssertFalse(noOpUndo.canUndo)
        XCTAssertEqual(model.structureRevision, revision)
        var edited = original
        edited.isCollapsed = false
        edited.contentMarkdown = "编辑后的正文"
        edited.tint = .rose
        edited.modifiedAt.addTimeInterval(1)
        record { model.updateMarginNote(edited, on: pageID, undoManager: undo) }
        XCTAssertEqual(model.findMarginNote(byAssistantMessageID: messageID)?.note, edited)
        record { model.removeMarginNote(original.id, on: pageID, undoManager: undo) }
        XCTAssertNil(model.findMarginNote(byAssistantMessageID: messageID))
        undo.undo()
        XCTAssertEqual(model.pages[0].aiMarginNotes, [edited])
        undo.undo()
        XCTAssertEqual(model.pages[0].aiMarginNotes, [original])
        undo.undo()
        XCTAssertTrue(model.pages[0].aiMarginNotes.isEmpty)
        undo.redo()
        undo.redo()
        XCTAssertEqual(model.pages[0].aiMarginNotes, [edited])
        undo.redo()
        XCTAssertTrue(model.pages[0].aiMarginNotes.isEmpty)
        model.saveNow()
        XCTAssertFalse(model.isDirty)
    }

    @MainActor
    func testDebouncedSaveReopensLatestEdit() async throws {
        let model = EditorModel(notebook: notebook, store: store)
        let pageID = model.pages[0].id
        var item = note()
        model.addMarginNote(item, to: pageID, undoManager: nil)
        item.isCollapsed = false
        item.contentMarkdown = "合并保存"
        model.updateMarginNote(item, on: pageID, undoManager: nil)
        XCTAssertTrue(try store.loadOrCreate(name: "", defaultTemplate: .grid).pages[0].aiMarginNotes.isEmpty)
        let deadline = ContinuousClock.now + .seconds(5)
        while model.isDirty, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(30)) }
        XCTAssertFalse(model.isDirty)
        XCTAssertEqual(EditorModel(notebook: notebook, store: store).pages[0].aiMarginNotes, [item])
    }

    @MainActor
    func testDuplicateRenewsEveryNoteIDAndMoveRotateDeletePreserveOwnership() throws {
        let model = EditorModel(notebook: notebook, store: store)
        let pageID = model.pages[0].id
        let originals = [note(), note(lines: [CGRect(x: 4, y: 9, width: 55, height: 12)], source: .ocr)]
        for item in originals { model.addMarginNote(item, to: pageID, undoManager: nil) }
        let copy = try XCTUnwrap(model.duplicatePage(pageID))
        XCTAssertEqual(copy.aiMarginNotes.count, 2)
        XCTAssertEqual(Set((originals + copy.aiMarginNotes).map(\.id)).count, 4)
        for (var duplicate, original) in zip(copy.aiMarginNotes, originals) {
            duplicate.id = original.id
            XCTAssertEqual(duplicate, original)
        }
        model.removeMarginNote(copy.aiMarginNotes[0].id, on: copy.id, undoManager: nil)
        model.movePage(from: copy.id, toIndex: 0)
        model.rotatePage(copy.id)
        XCTAssertEqual(model.pages[1].aiMarginNotes, originals)
        XCTAssertEqual(model.pages[0].aiMarginNotes, [copy.aiMarginNotes[1]])
        model.deletePage(pageID)
        XCTAssertNil(model.findMarginNote(byAssistantMessageID: try XCTUnwrap(originals[0].assistantMessageID)))
        model.saveNow()
        let reopened = EditorModel(notebook: notebook, store: store)
        XCTAssertEqual(reopened.pages.map(\.id), [copy.id])
        XCTAssertEqual(reopened.pages[0].aiMarginNotes, [copy.aiMarginNotes[1]])
        XCTAssertEqual(reopened.pages[0].rotationDegrees, 90)
    }

    private func layouts(_ notes: [AIMarginNote], expanded: UUID? = nil, page: PDFPage? = nil,
                         size: CGSize = CGSize(width: 600, height: 800), rotation: Int = 0,
                         zoom: CGFloat = 1, region: CGRect? = nil) -> [AIMarginNoteVisualLayout] {
        AIMarginNoteLayoutEngine.computeLayouts(
            notes: notes, expandedNoteID: expanded, pdfPage: page, pageSize: size, extraRotation: rotation,
            viewportZoom: zoom, visibleRegion: region, pillVisualSize: pill, cardVisualSize: card
        )
    }

    @MainActor
    func testNativeAndOCRSelectionsAlignWithRenderedInkAcrossRotationsAndZoom() async throws {
        for scan in [false, true] {
            let url = try PDFOCRFixture.withFile(PDFOCRFixture.rotatedData(isScan: scan))
            defer { try? FileManager.default.removeItem(at: url) }
            let document = try XCTUnwrap(PDFDocument(url: url))
            let page = try XCTUnwrap(document.page(at: 0))
            let text = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
            let token = try XCTUnwrap(text.tokens.first { $0.text.localizedCaseInsensitiveContains("Quartz") })
            let point = CGPoint(x: token.pdfRect.midX, y: token.pdfRect.midY)
            let selection = try XCTUnwrap(DefaultPDFUnifiedSelectionEngine().wordSelection(
                in: text, page: page, atPDFPoint: point
            ))
            XCTAssertEqual(selection.source, scan ? .ocr : .native)
            let item = note(lines: selection.linePDFRects, source: selection.source)
            for rotation in [0, 90, 180, 270] {
                // 夹具包含 /Rotate 90 和偏移的 366 × 530 cropBox，页面另放大两倍。
                let size = rotation % 180 == 0 ? CGSize(width: 1060, height: 732) : CGSize(width: 732, height: 1060)
                let expected = PDFTextSelectionView.pdfRectToViewRect(
                    token.pdfRect, page: page, pageSize: size, extraRotation: rotation
                )
                let image = try XCTUnwrap(PDFPageRenderer.render(page: page, size: size, extraRotation: rotation))
                for zoom: CGFloat in [1, 2, 2.77, 3, 4] {
                    let layout = try XCTUnwrap(layouts([item], expanded: item.id, page: page,
                                                       size: size, rotation: rotation, zoom: zoom).first)
                    let rect = try XCTUnwrap(layout.highlightViewRects.first)
                    XCTAssertEqual(rect.minX, expected.minX, accuracy: 0.001)
                    XCTAssertEqual(rect.minY, expected.minY, accuracy: 0.001)
                    XCTAssertEqual(rect.width, expected.width, accuracy: 0.001)
                    XCTAssertEqual(rect.height, expected.height, accuracy: 0.001)
                    XCTAssertEqual(layout.highlightUnionRect, rect)
                    XCTAssertEqual(layout.pillFrame.width * zoom, pill.width, accuracy: 0.001)
                    XCTAssertEqual(layout.pillFrame.height * zoom, pill.height, accuracy: 0.001)
                    XCTAssertEqual(layout.expandedCardFrame.width * zoom, card.width, accuracy: 0.001)
                    XCTAssertEqual(layout.expandedCardFrame.height * zoom, card.height, accuracy: 0.001)
                    let sample = CGRect(x: rect.minX, y: size.height - rect.maxY, width: rect.width, height: rect.height)
                    XCTAssertGreaterThan(PDFOCRFixture.darkPixels(in: image, pdfRect: sample), 50)
                }
            }
        }
    }

    func testMultilineConnectorStartsOnTheOutermostRealLineAndFacesPill() throws {
        let pdf = try XCTUnwrap(PDFDocument(data: PDFOCRFixture.data { _, _ in }))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let item = note(lines: [CGRect(x: 40, y: 511, width: 144, height: 12),
                                CGRect(x: 40, y: 460, width: 32, height: 12)], source: .hybrid)
        let result = try XCTUnwrap(layouts([item], page: page, size: PDFOCRFixture.size).first)
        XCTAssertEqual(result.highlightViewRects, [CGRect(x: 40, y: 72, width: 144, height: 12),
                                                   CGRect(x: 40, y: 123, width: 32, height: 12)])
        XCTAssertEqual(result.highlightUnionRect, CGRect(x: 40, y: 72, width: 144, height: 63))
        XCTAssertEqual(result.pillCenter.y, result.highlightUnionRect.midY)
        XCTAssertEqual(result.resolvedSide, .trailing)
        XCTAssertEqual(result.connectorStart, CGPoint(x: 184, y: 78))
        XCTAssertEqual(result.connectorEnd, CGPoint(x: result.pillFrame.minX, y: result.pillCenter.y))
    }

    func testNormalizedFallbackAndAnchorlessNotesNeedNoPDF() throws {
        let fallback = CGRect(x: 0.25, y: 0.125, width: 0.5, height: 0.25)
        let item = note(lines: [CGRect(x: 1, y: 1, width: 20, height: 5)], source: .native,
                        fallback: fallback, side: .leading)
        let layout = try XCTUnwrap(layouts([item], zoom: 0.75, region: .null).first)
        XCTAssertEqual(layout.highlightViewRects, [CGRect(x: 150, y: 100, width: 300, height: 200)])
        XCTAssertEqual(layout.pillFrame.size, pill)
        XCTAssertEqual(layout.resolvedSide, .leading)
        XCTAssertEqual(layout.connectorStart, CGPoint(x: 150, y: 200))
        XCTAssertEqual(layout.connectorEnd.x, layout.pillFrame.maxX)
        let pdf = try XCTUnwrap(PDFDocument(data: PDFOCRFixture.data { _, _ in }))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let empty = try XCTUnwrap(layouts([note(fallback: fallback)], page: page).first)
        XCTAssertEqual(empty.highlightUnionRect, layout.highlightUnionRect)
        let unanchored = try XCTUnwrap(layouts([note()], zoom: .nan).first)
        XCTAssertTrue(unanchored.highlightViewRects.isEmpty)
        XCTAssertTrue(unanchored.highlightUnionRect.isEmpty)
        XCTAssertEqual(unanchored.pillCenter.y, 400)
        XCTAssertTrue(layouts([item], size: .zero).isEmpty)
        XCTAssertTrue(layouts([]).isEmpty)
    }

    func testCrowdedPillsRespectTopAndBottomPreserveOrderAndSeparateEvenAcrossSides() {
        let notes = [0.99, 0.001, 0.49, 0.99, 0.003, 0.49, 0.99, 0.001, 0.491].enumerated().map { index, y in
            note(fallback: CGRect(x: 0.4, y: y, width: 0.1, height: 0.01),
                 side: index.isMultiple(of: 2) ? .leading : .trailing)
        }
        for zoom: CGFloat in [1, 2, 4] {
            let result = layouts(notes, zoom: zoom)
            XCTAssertEqual(result.map(\.noteID), notes.map(\.id))
            XCTAssertEqual(result, layouts(notes, zoom: zoom))
            let frames = result.map(\.pillFrame).sorted { $0.minY < $1.minY }
            for frame in frames {
                XCTAssertGreaterThanOrEqual(frame.minY, 0)
                XCTAssertLessThanOrEqual(frame.maxY, 800)
            }
            for (first, second) in zip(frames, frames.dropFirst()) {
                XCTAssertGreaterThanOrEqual((second.minY - first.maxY) * zoom, 7.99)
            }
        }
        let dense = layouts(notes, size: CGSize(width: 320, height: 144)).map(\.pillFrame).sorted { $0.minY < $1.minY }
        for (first, second) in zip(dense, dense.dropFirst()) {
            XCTAssertGreaterThanOrEqual(second.minY - first.maxY, 1.99)
        }
        XCTAssertLessThanOrEqual(dense.last?.maxY ?? .infinity, 144)
    }

    func testExpandedCardFlipsSideAndClampsToPannedViewport() throws {
        let region = CGRect(x: 200, y: 250, width: 300, height: 200)
        let item = note(fallback: CGRect(x: 0.75, y: 0.32, width: 0.06, height: 0.025))
        let layout = try XCTUnwrap(layouts([item], expanded: item.id, zoom: 2, region: region).first)
        XCTAssertEqual(layout.resolvedSide, .leading)
        XCTAssertTrue(region.contains(layout.expandedCardFrame))
        XCTAssertTrue(region.contains(layout.pillFrame))
        XCTAssertEqual(layout.expandedCardFrame.size, CGSize(width: 120, height: 80))
        XCTAssertFalse(layout.expandedCardFrame.intersects(layout.highlightUnionRect))
        XCTAssertEqual(layout.connectorStart.x, layout.highlightUnionRect.minX)
        XCTAssertEqual(layout.connectorEnd.x, layout.expandedCardFrame.maxX)
        XCTAssertEqual(layout.connectorEnd.y, layout.expandedCardFrame.midY)

        let tiny = CGRect(x: 540, y: 755, width: 120, height: 60)
        let clipped = try XCTUnwrap(layouts([item], expanded: item.id, region: tiny).first)
        XCTAssertEqual(clipped.expandedCardFrame, CGRect(x: 540, y: 755, width: 60, height: 45))
    }

    func testCardMovesAboveOrBelowWideHighlightAndConnectorFacesText() throws {
        let region = CGRect(x: 100, y: 150, width: 400, height: 500)
        for y in [0.2, 0.75] {
            let item = note(fallback: CGRect(x: 0.2, y: y, width: 0.6, height: 0.025))
            let result = try XCTUnwrap(layouts([item], expanded: item.id, region: region).first)
            let frame = result.expandedCardFrame
            XCTAssertTrue(region.contains(frame))
            XCTAssertFalse(frame.intersects(result.highlightUnionRect))
            XCTAssertEqual(result.connectorEnd.x, result.connectorStart.x)
            XCTAssertEqual(result.connectorEnd.y, y < 0.5 ? frame.minY : frame.maxY)
        }
    }

    private func selectionQuote() -> AIQuoteContext {
        let payload = PDFTextSelectionPayload(text: "引用原文", linePDFRects: [
            CGRect(x: 21.75, y: 210, width: 120, height: 22)
        ], source: .ocr)
        let anchor = AIQuotedSelectionAnchor(pageID: UUID(), pdfAssetID: UUID(), pdfPageIndex: 2,
                                             linePDFRects: payload.linePDFRects.map(AIMarginCodableRect.init),
                                             textSource: payload.source, normalizedFallbackRect: nil)
        return AIQuoteContext(text: payload.text, notebookName: notebook.name, pageNumber: 3,
                              sourceKind: .pdfSelection, anchor: anchor)
    }

    @MainActor
    private func chat(session: URLSession? = nil) throws -> AIChatController {
        let suite = "AIMarginNoteEngineTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let controller = AIChatController(
            keychain: InMemoryAIKeychainStore(), configurationStore: AIConfigurationStore(defaults: defaults),
            client: AIStreamingClient(session: session), conversationStore: AIConversationStore(rootDirectory: root),
            usageStore: AIUsageStore(defaults: defaults), localGeminiAPIKeyProvider: { nil }
        )
        controller.loadNotebook(id: notebook.id, name: notebook.name, isReadOnlyDocument: false)
        return controller
    }

    @MainActor
    func testQuoteSurvivesQuickActionStreamingRegenerationAndSessionReload() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MarginReplyProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let controller = try chat(session: session)
        var settings = AIConfiguration.default
        settings.applyPreset(.custom)
        settings.baseURL = "https://margin.example/v1"
        settings.model = "mock"
        controller.configuration = settings
        func completedMessage() async throws -> AIMessage {
            let deadline = ContinuousClock.now + .seconds(5)
            while controller.isStreaming, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(controller.isStreaming)
            XCTAssertNil(controller.lastErrorMessage)
            let message = try XCTUnwrap(controller.activeConversation?.messages.last)
            XCTAssertEqual(message.role, .assistant)
            XCTAssertEqual(message.content, "解释完成")
            XCTAssertNil(message.quote)
            return message
        }
        var replies: [(UUID, AIQuoteContext)] = []
        for action in [AIQuickAction.translate, .explain, .ask] {
            let quote = selectionQuote()
            controller.triggerQuickAction(action, quote: quote, pageContext: nil)
            if action == .ask {
                XCTAssertEqual(controller.pendingQuote, quote)
                XCTAssertFalse(controller.isStreaming)
                controller.draftInput = "这个概念怎么理解？"
                controller.sendDraft()
            }
            let message = try await completedMessage()
            XCTAssertEqual(controller.sourceQuote(forAssistantMessageID: message.id), quote)
            replies.append((message.id, quote))
        }
        controller.regenerateMessage(replies[0].0)
        XCTAssertTrue(controller.isStreaming)
        _ = try await completedMessage()
        let reopened = try chat()
        XCTAssertEqual(reopened.activeConversation?.messages.count, 6)
        for (id, quote) in replies {
            XCTAssertEqual(reopened.sourceQuote(forAssistantMessageID: id), quote)
        }
    }

    @MainActor
    func testQuoteStopsAtNearestUserAndFocusValidatesConversationBeforeSwitching() async throws {
        let quote = selectionQuote()
        let question = AIMessage(role: .user, content: "解释", quote: quote)
        let answer = AIMessage(role: .assistant, content: "回答")
        let followUp = AIMessage(role: .assistant, content: "另一回答")
        let history = AIConversation(updatedAt: .distantPast, messages: [
            question, AIMessage(role: .system, content: "系统"), answer,
            AIMessage(role: .user, content: "无选区"), followUp
        ])
        let current = AIConversation(messages: [AIMessage(role: .assistant, content: "无提问")])
        try AIConversationStore(rootDirectory: root).save([history, current], notebookID: notebook.id,
                                                          isReadOnlyDocument: false)
        let controller = try chat()
        let session: any AIChatSessionProviding = controller
        XCTAssertEqual(session.activeConversationID, current.id)
        XCTAssertEqual(session.sourceQuote(forAssistantMessageID: answer.id), quote)
        XCTAssertNil(session.sourceQuote(forAssistantMessageID: question.id))
        XCTAssertNil(session.sourceQuote(forAssistantMessageID: followUp.id))
        XCTAssertNil(session.sourceQuote(forAssistantMessageID: current.messages[0].id))
        XCTAssertNil(session.sourceQuote(forAssistantMessageID: UUID()))
        session.draftInput = "保留输入"
        session.focusMessage(conversationID: current.id, messageID: answer.id)
        session.focusMessage(conversationID: history.id, messageID: UUID())
        XCTAssertEqual(session.draftInput, "保留输入")
        XCTAssertEqual(session.activeConversationID, current.id)
        XCTAssertNil(session.highlightedMessageID)
        session.focusMessage(conversationID: history.id, messageID: answer.id)
        XCTAssertEqual(session.activeConversationID, history.id)
        XCTAssertEqual(session.highlightedMessageID, answer.id)
        let changed = expectation(description: "同一会话的消息列表可感知定位变化")
        withObservationTracking {
            _ = session.activeConversation?.messages
            _ = session.highlightedMessageID
        } onChange: {
            changed.fulfill()
        }
        var received: UUID?
        let subscription = controller.$highlightedMessageID.sink { received = $0 }
        defer { subscription.cancel() }
        session.focusMessage(conversationID: nil, messageID: followUp.id)
        XCTAssertEqual(received, followUp.id)
        XCTAssertEqual(session.highlightedMessageID, followUp.id)
        await fulfillment(of: [changed], timeout: 1)
        session.selectConversation(current.id)
        XCTAssertNil(session.highlightedMessageID)
        session.focusMessage(conversationID: nil, messageID: answer.id)
        XCTAssertEqual(session.activeConversationID, history.id)
        session.deleteConversation(history.id)
        XCTAssertNil(session.highlightedMessageID)
        XCTAssertNil(session.sourceQuote(forAssistantMessageID: answer.id))
    }

    @MainActor
    func testLegacyQuoteAndCallbackDefaultsRemainCompatible() throws {
        let json = #"{"text":"旧引用","notebookName":"旧笔记","sourceKind":"pdfSelection"}"#
        let quote = try JSONDecoder().decode(AIQuoteContext.self, from: Data(json.utf8))
        XCTAssertNil(quote.anchor)
        let request = AIMarginNotePinRequest(conversationID: nil, assistantMessageID: UUID(),
                                             quotedText: quote.text, contentMarkdown: "回答", modelName: nil,
                                             anchor: quote.anchor)
        let callbacks = AINotebookActionCallbacks()
        XCTAssertFalse(callbacks.onPinMarginNote(request))
        XCTAssertFalse(callbacks.isMessagePinnedAsMarginNote(request.assistantMessageID))
        callbacks.onFocusMarginNoteInEditor(request.assistantMessageID)
    }
}

private final class MarginReplyProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil,
                                       headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let events = AICoreEngineTests.openAIEvent("解释完成") + "data: [DONE]\n\n"
        client?.urlProtocol(self, didLoad: Data(events.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
