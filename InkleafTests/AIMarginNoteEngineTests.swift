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

    func testExternalModeUsesReclaimableWidthAndFallsBackInPortraitSplitViewOrHighZoom() {
        let landscape = CGSize(width: 1200, height: 820)
        func mode(_ frame: CGRect, _ zoom: CGFloat = 1, size: CGSize? = nil, minimum: CGFloat = 236)
            -> AIMarginPresentationMode {
            AIMarginNoteLayoutEngine.resolvePresentationMode(
                viewportSize: size ?? landscape, paperFrameInViewport: frame,
                viewportZoom: zoom, minimumExternalMarginWidth: minimum
            )
        }
        let wide = CGRect(x: 200, y: 0, width: 640, height: 820)
        XCTAssertEqual(mode(wide), .externalMargin(trailingWidth: 360))
        let exact = CGRect(x: 128, y: -35, width: 944, height: 1200)
        XCTAssertEqual(mode(exact, 1.35), .externalMargin(trailingWidth: 236))
        XCTAssertEqual(mode(exact, minimum: 237), .bottomSheet)
        XCTAssertEqual(mode(exact.insetBy(dx: -0.25, dy: 0)), .bottomSheet)
        XCTAssertEqual(mode(wide, 1.351), .bottomSheet)
        XCTAssertEqual(mode(wide, .nan), .bottomSheet)
        XCTAssertEqual(mode(.zero), .bottomSheet)
        XCTAssertEqual(mode(CGRect(x: 210, y: 0, width: 400, height: 600),
                            size: CGSize(width: 820, height: 1200)), .bottomSheet)
        XCTAssertEqual(mode(CGRect(x: 6, y: 0, width: 528, height: 780),
                            size: CGSize(width: 540, height: 420)), .bottomSheet)
    }

    func testRecommendedPaperShiftStopsAtLeadingPaddingAndRestoresNaturalCenter() {
        let viewport = CGSize(width: 1200, height: 820)
        func shift(_ paper: CGRect, active: Bool = true, padding: CGFloat = 20) -> CGFloat {
            AIMarginNoteLayoutEngine.recommendedPaperHorizontalShift(
                viewportSize: viewport, naturalPaperFrame: paper, hasActiveMarginAnswer: active,
                leadingMinPadding: padding
            )
        }
        let centered = CGRect(x: 200, y: 0, width: 800, height: 820)
        XCTAssertEqual(shift(centered, active: false), 0)
        let shifted = centered.offsetBy(dx: shift(centered), dy: 0)
        XCTAssertEqual(viewport.width - shifted.maxX, 290)
        XCTAssertEqual(shift(shifted), 0)
        let large = CGRect(x: 142, y: 0, width: 916, height: 820)
        XCTAssertEqual(large.minX + shift(large), 20)
        XCTAssertEqual(large.minX + shift(large, padding: 36), 36)
        XCTAssertEqual(shift(large.offsetBy(dx: -140, dy: 0)), 0)
        XCTAssertEqual(AIMarginNoteLayoutEngine.recommendedPaperHorizontalShift(
            viewportSize: CGSize(width: 820, height: 1200), naturalPaperFrame: centered,
            hasActiveMarginAnswer: true), 0)
    }

    func testViewportAnchorsAvoidCollisionsWhileConnectorsStayHorizontalAndAnswersOutsidePaper() throws {
        let paper = CGRect(x: 102, y: 0, width: 808, height: 820)
        let viewport = CGRect(x: 0, y: 0, width: 1200, height: 820)
        let notes = [0.99, 0.002, 0.5, 0.99, 0.002, 0.5, 0.5].map {
            note(fallback: CGRect(x: 0.25, y: $0, width: 0.5, height: 0.01), side: .leading)
        }
        let result = AIMarginNoteLayoutEngine.computeExternalLayouts(
            notes: notes, activeLiveSession: nil, expandedNoteID: notes[0].id, pdfPage: nil,
            pageSize: CGSize(width: 404, height: 410), paperFrameInViewport: paper,
            viewportSize: viewport.size, extraRotation: 0, viewportZoom: 1.2
        )
        XCTAssertEqual(result.mode, .externalMargin(trailingWidth: 290))
        XCTAssertNil(result.liveLayout)
        XCTAssertEqual(result.layouts.map(\.id), notes.map(\.id))
        for layout in result.layouts {
            let line = try XCTUnwrap(layout.highlightViewportRects.first)
            XCTAssertEqual(line.minX, 304, accuracy: 0.001)
            XCTAssertEqual(line.width, 404, accuracy: 0.001)
            XCTAssertEqual(layout.anchorOriginInViewport, CGPoint(x: line.maxX, y: line.midY))
            XCTAssertEqual(layout.paperRightEdgeX, paper.maxX)
            XCTAssertLessThan(layout.anchorOriginInViewport.x, paper.maxX)
            XCTAssertGreaterThan(layout.connectorEndInViewport.x, paper.maxX)
            XCTAssertEqual(layout.connectorEndInViewport.y, layout.anchorOriginInViewport.y)
            XCTAssertLessThan(layout.connectorEndInViewport.x, layout.marginAnswerFrame.minX)
            XCTAssertTrue(viewport.contains(layout.marginAnswerFrame))
            XCTAssertGreaterThanOrEqual(layout.marginAnswerFrame.minY, 16)
            XCTAssertLessThanOrEqual(layout.marginAnswerFrame.maxY, viewport.height - 16)
            XCTAssertEqual(layout.edgeAnchorCenter.x, paper.maxX + 16)
            XCTAssertTrue(viewport.contains(layout.edgeAnchorCenter))
        }
        let ys = result.layouts.map(\.edgeAnchorCenter.y).sorted()
        for (first, second) in zip(ys, ys.dropFirst()) {
            XCTAssertGreaterThanOrEqual(second - first, 31.99)
        }
    }

    func testLiveLayoutUsesActualPannedFrameAndSharesSavedAnchorWithoutExtraSpacing() throws {
        let quote = selectionQuote()
        var anchor = try XCTUnwrap(quote.anchor)
        anchor.normalizedFallbackRect = AIMarginCodableRect(CGRect(x: 0.5, y: 0.4, width: 0.1, height: 0.02))
        var session = AIMarginLiveSession(id: UUID(), pageID: anchor.pageID, action: .ask,
                                          questionTitle: "问题", quotedText: quote.text, anchor: anchor)
        func resolve(_ notes: [AIMarginNote], paper: CGRect, zoom: CGFloat) ->
            (mode: AIMarginPresentationMode, layouts: [AIMarginExternalAnchorLayout], liveLayout: AIMarginExternalAnchorLayout?) {
            AIMarginNoteLayoutEngine.computeExternalLayouts(
                notes: notes, activeLiveSession: session, expandedNoteID: nil, pdfPage: nil,
                pageSize: CGSize(width: 600, height: 800), paperFrameInViewport: paper,
                viewportSize: CGSize(width: 1200, height: 820), extraRotation: 0, viewportZoom: zoom
            )
        }
        let panned = CGRect(x: -200, y: -300, width: 1600, height: 2000)
        let zoomed = resolve([], paper: panned, zoom: 2.5)
        XCTAssertEqual(zoomed.mode, .bottomSheet)
        XCTAssertTrue(zoomed.layouts.isEmpty)
        let live = try XCTUnwrap(zoomed.liveLayout)
        XCTAssertEqual(live.id, session.id)
        let line = try XCTUnwrap(live.highlightViewportRects.first)
        XCTAssertEqual(line.minX, 600, accuracy: 0.001)
        XCTAssertEqual(line.minY, 500, accuracy: 0.001)
        XCTAssertEqual(line.width, 160, accuracy: 0.001)
        XCTAssertEqual(line.height, 40, accuracy: 0.001)
        XCTAssertEqual(live.marginAnswerFrame, .zero)
        XCTAssertEqual(live.edgeAnchorCenter.x, panned.maxX + 16)
        XCTAssertLessThanOrEqual(live.connectorEndInViewport.x, 1200)
        let saved = note(fallback: anchor.normalizedFallbackRect?.cgRect)
        session.savedNoteID = saved.id
        session.isSavedAsNote = true
        let paper = CGRect(x: 200, y: 20, width: 800, height: 760)
        let reopened = resolve([saved], paper: paper, zoom: 1)
        XCTAssertEqual(reopened.mode, .externalMargin(trailingWidth: 290))
        XCTAssertEqual(reopened.liveLayout, reopened.layouts.first)
        XCTAssertEqual(reopened.liveLayout?.id, saved.id)
        XCTAssertEqual(reopened.liveLayout?.paperRightEdgeX, paper.maxX)
        XCTAssertEqual(reopened.liveLayout?.edgeAnchorCenter.y, reopened.liveLayout?.anchorOriginInViewport.y)
        XCTAssertNil(resolve([], paper: .zero, zoom: 1).liveLayout)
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
                let paper = CGRect(x: 80, y: 31, width: size.width * 0.75, height: size.height * 0.75)
                let external = AIMarginNoteLayoutEngine.computeExternalLayouts(
                    notes: [item], activeLiveSession: nil, expandedNoteID: item.id, pdfPage: page,
                    pageSize: size, paperFrameInViewport: paper, viewportSize: CGSize(width: 1250, height: 850),
                    extraRotation: rotation, viewportZoom: 1.2
                )
                let projected = try XCTUnwrap(external.layouts.first)
                let line = try XCTUnwrap(projected.highlightViewportRects.first)
                XCTAssertEqual(line.minX, paper.minX + expected.minX * 0.75, accuracy: 0.001)
                XCTAssertEqual(line.minY, paper.minY + expected.minY * 0.75, accuracy: 0.001)
                XCTAssertEqual(line.width, expected.width * 0.75, accuracy: 0.001)
                XCTAssertEqual(line.height, expected.height * 0.75, accuracy: 0.001)
                XCTAssertEqual(projected.anchorOriginInViewport, CGPoint(x: line.maxX, y: line.midY))
                XCTAssertEqual(projected.connectorEndInViewport.y, line.midY)
                XCTAssertGreaterThan(projected.connectorEndInViewport.x, paper.maxX)
                XCTAssertGreaterThan(projected.marginAnswerFrame.minX, paper.maxX)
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
        let oldMessage = """
        {"id":"\(UUID())","role":"user","content":"旧提示词","quote":\(json),
         "hasImageAttachment":false,"createdAt":0,"isError":false}
        """
        let decoded = try JSONDecoder().decode(AIMessage.self, from: Data(oldMessage.utf8))
        XCTAssertNil(decoded.marginQuestion)
        XCTAssertEqual(decoded.quote, quote)
        let request = AIMarginNotePinRequest(conversationID: nil, assistantMessageID: UUID(),
                                             quotedText: quote.text, contentMarkdown: "回答", modelName: nil,
                                             anchor: quote.anchor)
        let callbacks = AINotebookActionCallbacks()
        XCTAssertFalse(callbacks.onPinMarginNote(request))
        XCTAssertFalse(callbacks.isMessagePinnedAsMarginNote(request.assistantMessageID))
        callbacks.onFocusMarginNoteInEditor(request.assistantMessageID)
    }

    @MainActor
    func testSixSeededNotesHaveDistinctRealLinesAndShareOneProjectionDuringPanAndZoom() throws {
        let data = PerformanceFixture.makePDFData(pageCount: 1, marginNoteCount: 6)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let pageID = UUID()
        let fixture = try PerformanceFixture.marginNotes(count: 6, on: page, pageID: pageID,
                                                         assetID: UUID(), notebookName: "批注测试")
        XCTAssertEqual(Set(fixture.notes.map(\.id)).count, 6)
        XCTAssertEqual(Set(fixture.notes.compactMap { $0.linePDFRects.first?.y }).count, 6)
        XCTAssertEqual(fixture.conversation.messages.count, 12)
        let cache = AIMarginNoteLayoutEngine.PageSnapshotCache()
        let size = CGSize(width: 595, height: 842)
        let url = root.appendingPathComponent("fixture.pdf")
        let key = PDFPageTextCacheKey(fingerprint: PDFSourceFingerprint(
            url: url, fileSize: Int64(data.count), modificationTimeInterval: 1
        ), pageIndex: 0)
        var notes = fixture.notes
        let initial = cache.snapshot(pageID: pageID, pdfKey: key, pageSize: size, extraRotation: 0,
                                     notes: notes, unsavedAnchors: [:]) { page }
        XCTAssertEqual(initial.items.count, 6)
        notes[0].contentMarkdown += "编辑后仍复用"
        for i in 0..<100 {
            let zoom = 0.5 + CGFloat(i % 8) * 0.5
            let snapshot = cache.snapshot(pageID: pageID, pdfKey: key, pageSize: size, extraRotation: 0,
                                          notes: notes, unsavedAnchors: [:]) {
                XCTFail("平移缩放无需再加载 PDFPage")
                return nil
            }
            XCTAssertTrue(snapshot === initial)
            for item in snapshot.items {
                let frame = try XCTUnwrap(item.accessibilityRect)
                XCTAssertEqual(item.rects, [frame])
                let view = CGAffineTransform(translationX: -CGFloat(i), y: CGFloat(i)).scaledBy(x: zoom, y: zoom)
                let point = CGPoint(x: frame.midX, y: frame.midY).applying(view)
                XCTAssertEqual(snapshot.hitTest(at: point.applying(view.inverted()), viewportZoom: zoom), item.id)
            }
        }
        XCTAssertEqual(cache.projectionCount, 1)
    }

    @MainActor
    func testProjectionInvalidatesOnlyChangedPageForPDFSizeRotationAndAnchors() throws {
        let cache = AIMarginNoteLayoutEngine.PageSnapshotCache()
        let data = PerformanceFixture.makePDFData(pageCount: 1)
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let pageID = UUID()
        var saved = note(lines: [CGRect(x: 22, y: 40, width: 80, height: 10)])
        var time: TimeInterval = 1
        var size = CGSize(width: 595, height: 842)
        var rotation = 0
        var anchors: [UUID: AIQuotedSelectionAnchor] = [:]
        func snapshot(_ id: UUID) -> AIMarginNoteLayoutEngine.PageSnapshot {
            let fingerprint = PDFSourceFingerprint(url: root, fileSize: 34, modificationTimeInterval: time)
            return cache.snapshot(pageID: id, pdfKey: PDFPageTextCacheKey(fingerprint: fingerprint, pageIndex: 0),
                                  pageSize: size, extraRotation: rotation, notes: [saved],
                                  unsavedAnchors: anchors) { page }
        }
        let first = snapshot(pageID)
        XCTAssertFalse(snapshot(UUID()) === first)
        XCTAssertTrue(snapshot(pageID) === first)
        time += 1
        let replaced = snapshot(pageID)
        XCTAssertFalse(replaced === first)
        size.width += 40
        let resized = snapshot(pageID)
        XCTAssertFalse(resized === replaced)
        rotation = 90
        let rotated = snapshot(pageID)
        XCTAssertFalse(rotated === resized)
        saved.linePDFRects[0].x += 10
        let moved = snapshot(pageID)
        XCTAssertNotEqual(rotated.items.first?.rects, moved.items.first?.rects)
        anchors[UUID()] = AIQuotedSelectionAnchor(pageID: pageID, linePDFRects: saved.linePDFRects)
        let withLive = snapshot(pageID)
        XCTAssertEqual(withLive.unsavedRects, moved.items.first?.rects)
        XCTAssertTrue(snapshot(pageID) === withLive)
        XCTAssertEqual(cache.projectionCount, 7)
    }

    @MainActor
    func testProjectPageHighlightsMatchesPDFSelectionAcrossRotationsAndFallback() async throws {
        for scan in [false, true] {
            let url = try PDFOCRFixture.withFile(PDFOCRFixture.rotatedData(isScan: scan))
            defer { try? FileManager.default.removeItem(at: url) }
            let document = try XCTUnwrap(PDFDocument(url: url))
            let page = try XCTUnwrap(document.page(at: 0))
            let text = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
            let token = try XCTUnwrap(text.tokens.first { $0.text.localizedCaseInsensitiveContains("Quartz") })
            let codableRects = [AIMarginCodableRect(token.pdfRect)]

            for rotation in [0, 90, 180, 270] {
                let size = rotation % 180 == 0 ? CGSize(width: 1060, height: 732) : CGSize(width: 732, height: 1060)
                let expected = PDFTextSelectionView.pdfRectToViewRect(
                    token.pdfRect, page: page, pageSize: size, extraRotation: rotation
                )
                let projected = AIMarginNoteLayoutEngine.projectPageHighlights(
                    linePDFRects: codableRects,
                    fallback: nil,
                    pdfPage: page,
                    pageSize: size,
                    extraRotation: rotation
                )
                let actual = try XCTUnwrap(projected.first)
                XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.001)
                XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.001)
                XCTAssertEqual(actual.width, expected.width, accuracy: 0.001)
                XCTAssertEqual(actual.height, expected.height, accuracy: 0.001)
            }
        }

        // 无 PDFPage 时回退到归一化矩形；非法 pageSize 返回空数组。
        let fallback = AIMarginCodableRect(CGRect(x: 0.1, y: 0.2, width: 0.4, height: 0.05))
        let projectedFallback = AIMarginNoteLayoutEngine.projectPageHighlights(
            linePDFRects: [],
            fallback: fallback,
            pdfPage: nil,
            pageSize: CGSize(width: 500, height: 800),
            extraRotation: 0
        )
        XCTAssertEqual(projectedFallback, [CGRect(x: 50, y: 160, width: 200, height: 40)])
        XCTAssertTrue(AIMarginNoteLayoutEngine.projectPageHighlights(
            linePDFRects: [],
            fallback: fallback,
            pdfPage: nil,
            pageSize: .zero,
            extraRotation: 0
        ).isEmpty)
    }

    @MainActor
    func testHitTestMarginNoteCoversUnderlinePrefersSpecificOverlapAndSupportsRotations() async throws {
        // 1. 重叠批注：短句嵌套在长句内，点击重叠处优先命中面积更小的短句；点击虚线下划线处也能舒适命中。
        let longNote = note(fallback: CGRect(x: 0.1, y: 0.2, width: 0.6, height: 0.04))
        let shortNote = note(fallback: CGRect(x: 0.2, y: 0.2, width: 0.15, height: 0.04))
        let size = CGSize(width: 600, height: 800)

        for zoom: CGFloat in [0.5, 1.0, 2.0, 4.0] {
            // 命中短句中心 -> shortNote
            let insideShort = AIMarginNoteLayoutEngine.hitTestMarginNote(
                at: CGPoint(x: 165, y: 176),
                notes: [longNote, shortNote],
                pdfPage: nil,
                pageSize: size,
                extraRotation: 0,
                viewportZoom: zoom
            )
            XCTAssertEqual(insideShort?.id, shortNote.id)

            // 命中短句虚线下划线正下方 (maxY + 2 = 194) -> shortNote
            let onUnderline = AIMarginNoteLayoutEngine.hitTestMarginNote(
                at: CGPoint(x: 165, y: 194),
                notes: [longNote, shortNote],
                pdfPage: nil,
                pageSize: size,
                extraRotation: 0,
                viewportZoom: zoom
            )
            XCTAssertEqual(onUnderline?.id, shortNote.id)

            // 命中长句非重叠右半段 -> longNote
            let insideLongOnly = AIMarginNoteLayoutEngine.hitTestMarginNote(
                at: CGPoint(x: 350, y: 176),
                notes: [longNote, shortNote],
                pdfPage: nil,
                pageSize: size,
                extraRotation: 0,
                viewportZoom: zoom
            )
            XCTAssertEqual(insideLongOnly?.id, longNote.id)

            // 空白处 -> nil
            let blank = AIMarginNoteLayoutEngine.hitTestMarginNote(
                at: CGPoint(x: 300, y: 500),
                notes: [longNote, shortNote],
                pdfPage: nil,
                pageSize: size,
                extraRotation: 0,
                viewportZoom: zoom
            )
            XCTAssertNil(blank)
        }

        // 2. 四向旋转 PDF 页面命中测试：在每种旋转下用投影矩形中心与虚线位置都能精确命中。
        let url = try PDFOCRFixture.withFile(PDFOCRFixture.rotatedData(isScan: false))
        defer { try? FileManager.default.removeItem(at: url) }
        let document = try XCTUnwrap(PDFDocument(url: url))
        let page = try XCTUnwrap(document.page(at: 0))
        let text = try await PDFPageOCRService().resolveDocument(for: url, pageIndex: 0)
        let token = try XCTUnwrap(text.tokens.first { $0.text.localizedCaseInsensitiveContains("Quartz") })
        let pdfNote = note(lines: [token.pdfRect], source: .native)

        for rotation in [0, 90, 180, 270] {
            let pageSize = rotation % 180 == 0 ? CGSize(width: 1060, height: 732) : CGSize(width: 732, height: 1060)
            let projected = try XCTUnwrap(AIMarginNoteLayoutEngine.projectPageHighlights(
                linePDFRects: pdfNote.linePDFRects,
                fallback: nil,
                pdfPage: page,
                pageSize: pageSize,
                extraRotation: rotation
            ).first)
            let hitCenter = AIMarginNoteLayoutEngine.hitTestMarginNote(
                at: CGPoint(x: projected.midX, y: projected.midY),
                notes: [pdfNote],
                pdfPage: page,
                pageSize: pageSize,
                extraRotation: rotation,
                viewportZoom: 1.5
            )
            XCTAssertEqual(hitCenter?.id, pdfNote.id)

            let hitUnderline = AIMarginNoteLayoutEngine.hitTestMarginNote(
                at: CGPoint(x: projected.midX, y: projected.maxY + 2),
                notes: [pdfNote],
                pdfPage: page,
                pageSize: pageSize,
                extraRotation: rotation,
                viewportZoom: 1.5
            )
            XCTAssertEqual(hitUnderline?.id, pdfNote.id)
        }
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
