import PDFKit
import XCTest
@testable import Inkleaf

/// #141 真机高缩放 / 画笔、阅读模式下的 PDF 文字拖选交互验收。
final class PDFTextSelectionInteractionTests: XCTestCase {
    // MARK: - 测试 PDF 数据

    private func makeTextPDFData(
        pageSize: CGSize = CGSize(width: 595, height: 842),
        lines: [(text: String, topY: CGFloat)],
        fontSize: CGFloat = 18
    ) -> Data {
        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(bounds)
            UIGraphicsPushContext(cg)
            for line in lines {
                (line.text as NSString).draw(
                    at: CGPoint(x: 40, y: line.topY),
                    withAttributes: [
                        .font: UIFont.systemFont(ofSize: fontSize),
                        .foregroundColor: UIColor.black
                    ]
                )
            }
            UIGraphicsPopContext()
        }
    }

    private struct PDFFixture {
        let document: PDFDocument
        let page: PDFPage
        let pageSize: CGSize
        let viewSize: CGSize
    }

    private func makeFixture() throws -> PDFFixture {
        let data = makeTextPDFData(lines: [
            ("Alpha beta gamma", 100),
            ("Delta epsilon zeta", 140)
        ])
        let document = try XCTUnwrap(PDFDocument(data: data))
        let page = try XCTUnwrap(document.page(at: 0))
        let pageSize = CGSize(width: 595, height: 842)
        let viewSize = CGSize(width: 892.5, height: 1263)
        return PDFFixture(document: document, page: page, pageSize: pageSize, viewSize: viewSize)
    }

    private func wordBounds(_ word: String, in fixture: PDFFixture) throws -> CGRect {
        let selection = try XCTUnwrap(
            fixture.document.findString(word, withOptions: []).first,
            "PDF 中应能检索到 \(word)"
        )
        return selection.bounds(for: fixture.page)
    }

    private func viewRect(for pdfRect: CGRect, in fixture: PDFFixture) -> CGRect {
        PDFTextSelectionView.pdfRectToViewRect(pdfRect, page: fixture.page, pageSize: fixture.viewSize)
    }

    // MARK: - 操作条布局：100% 与 277%

    func testActionBarPrefersAboveSelectionAtNaturalZoom() {
        let position = PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: CGRect(x: 100, y: 300, width: 200, height: 20),
            pageSize: CGSize(width: 600, height: 850),
            visibleRegion: nil,
            zoom: 1,
            barSize: CGSize(width: 330, height: 38)
        )
        XCTAssertEqual(position.x, 200, accuracy: 0.01)
        XCTAssertEqual(position.y, 271, accuracy: 0.01, "选区上方空间充足时应放在正上方")
        XCTAssertEqual(PDFSelectionOverlayLayout.actionBarScale(for: 1), 1, accuracy: 0.0001)
    }

    func testActionBarFlipsBelowWhenSelectionNearVisibleTop() {
        let position = PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: CGRect(x: 100, y: 4, width: 200, height: 20),
            pageSize: CGSize(width: 600, height: 850),
            visibleRegion: nil,
            zoom: 1,
            barSize: CGSize(width: 330, height: 38)
        )
        XCTAssertEqual(position.y, 53, accuracy: 0.01, "顶部放不下时应翻转到选区正下方")
    }

    func testActionBarClampsHorizontallyNearPageEdges() {
        let pageSize = CGSize(width: 600, height: 850)
        let barSize = CGSize(width: 330, height: 38)
        let left = PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: CGRect(x: 0, y: 400, width: 20, height: 20),
            pageSize: pageSize, visibleRegion: nil, zoom: 1, barSize: barSize
        )
        let right = PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: CGRect(x: 580, y: 400, width: 20, height: 20),
            pageSize: pageSize, visibleRegion: nil, zoom: 1, barSize: barSize
        )
        XCTAssertEqual(left.x, 173, accuracy: 0.01, "贴左边缘时应向右钳制")
        XCTAssertEqual(right.x, 427, accuracy: 0.01, "贴右边缘时应向左钳制")
    }

    func testActionBarAt277PercentStaysInsideVisibleRegionAndScalesDown() {
        let zoom: CGFloat = 2.77
        let barSize = CGSize(width: 330, height: 38)
        let region = CGRect(x: 150, y: 200, width: 300, height: 400)
        let selection = CGRect(x: 100, y: 150, width: 400, height: 60)

        let frame = PDFSelectionOverlayLayout.actionBarVisualFrame(
            selectionRect: selection,
            pageSize: CGSize(width: 600, height: 850),
            visibleRegion: region,
            zoom: zoom,
            barSize: barSize
        )
        XCTAssertTrue(region.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                      "277% 下悬浮条必须完全落在可见视口内，实际 \(frame)")
        XCTAssertEqual(frame.width, barSize.width / zoom, accuracy: 0.5,
                       "277% 下宽度应反缩放为自然尺寸")
        XCTAssertEqual(frame.height, barSize.height / zoom, accuracy: 0.5)

        let center = PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: selection, pageSize: CGSize(width: 600, height: 850),
            visibleRegion: region, zoom: zoom, barSize: barSize
        )
        XCTAssertEqual(center.x, 300, accuracy: 0.5)
        XCTAssertGreaterThan(center.y, 214, "顶部放不下时应优先翻到选区下方")
        XCTAssertLessThan(center.y, 400)
    }

    func testActionBarCentersWhenSelectionSpansVisibleRegion() {
        let position = PDFSelectionOverlayLayout.actionBarPosition(
            selectionRect: CGRect(x: 100, y: 0, width: 300, height: 850),
            pageSize: CGSize(width: 600, height: 850),
            visibleRegion: CGRect(x: 0, y: 0, width: 600, height: 850),
            zoom: 1,
            barSize: CGSize(width: 330, height: 38)
        )
        XCTAssertEqual(position.y, 425, accuracy: 0.5, "选区跨满视口时应钳制在可见区域中央")
        XCTAssertEqual(position.x, 250, accuracy: 0.5)
    }

    // MARK: - 起止手柄几何

    func testSelectionHandleCentersFollowFirstAndLastLine() throws {
        let lines = [
            CGRect(x: 10, y: 100, width: 200, height: 20),
            CGRect(x: 50, y: 140, width: 180, height: 22)
        ]
        let centers = try XCTUnwrap(PDFSelectionOverlayLayout.handleCenters(for: lines))
        XCTAssertEqual(centers.start.x, 10, accuracy: 0.01, "起点手柄应在首行左端")
        XCTAssertEqual(centers.start.y, 110, accuracy: 0.01)
        XCTAssertEqual(centers.end.x, 230, accuracy: 0.01, "终点手柄应在末行右端")
        XCTAssertEqual(centers.end.y, 151, accuracy: 0.01)
        XCTAssertNil(PDFSelectionOverlayLayout.handleCenters(for: []))
    }

    func testSelectionHandleInverseScaleKeepsConstantScreenSize() {
        let natural = PDFSelectionOverlayLayout.handleTouchSize(for: 1)
        let zoomed = PDFSelectionOverlayLayout.handleTouchSize(for: 2.77)
        XCTAssertEqual(natural, 44, accuracy: 0.001)
        XCTAssertEqual(zoomed * 2.77, 44, accuracy: 0.001,
                       "277% 下按页面坐标反缩放，屏幕上触控直径仍应保持 44pt")
        XCTAssertEqual(PDFSelectionOverlayLayout.actionBarScale(for: 2.77) * 2.77, 1, accuracy: 0.001)
        XCTAssertEqual(PDFSelectionOverlayLayout.actionBarScale(for: 0.5), 1,
                       "小于 100% 时不放大悬浮 UI")
    }

    // MARK: - 手柄拖动起止点交换

    func testHandleDragPastOppositeEndSwapsAnchors() {
        let start = CGPoint(x: 100, y: 700)
        let end = CGPoint(x: 200, y: 700)

        let movedEnd = PDFSelectionHandleLogic.updatedAnchors(
            start: start, end: end, dragging: .end, to: CGPoint(x: 300, y: 680)
        )
        XCTAssertEqual(movedEnd.activeHandle, .end)
        XCTAssertEqual(movedEnd.start, start)
        XCTAssertEqual(movedEnd.end, CGPoint(x: 300, y: 680))

        // 拖动起点手柄越过终点：起止点自动交换，当前手柄切换为终点。
        let crossedStart = PDFSelectionHandleLogic.updatedAnchors(
            start: movedEnd.start, end: movedEnd.end, dragging: .start, to: CGPoint(x: 400, y: 660)
        )
        XCTAssertEqual(crossedStart.activeHandle, .end, "头拖过尾后应交换起止并继续拖动新的终点")
        XCTAssertEqual(crossedStart.start, CGPoint(x: 300, y: 680))
        XCTAssertEqual(crossedStart.end, CGPoint(x: 400, y: 660))

        // 拖回左侧：再次交换，当前手柄切回起点。
        let crossedBack = PDFSelectionHandleLogic.updatedAnchors(
            start: crossedStart.start, end: crossedStart.end, dragging: .end, to: CGPoint(x: 50, y: 720)
        )
        XCTAssertEqual(crossedBack.activeHandle, .start)
        XCTAssertEqual(crossedBack.start, CGPoint(x: 50, y: 720))
        XCTAssertEqual(crossedBack.end, CGPoint(x: 300, y: 680))
    }

    func testSelectionOrderComparesLinesThenColumns() {
        XCTAssertTrue(PDFSelectionOrder.isBefore(CGPoint(x: 300, y: 700), CGPoint(x: 50, y: 680)),
                      "上一行永远在下一行之前")
        XCTAssertTrue(PDFSelectionOrder.isBefore(CGPoint(x: 50, y: 700), CGPoint(x: 300, y: 701)),
                      "同一行内按 X 从左到右")
        let ordered = PDFSelectionOrder.ordered(CGPoint(x: 300, y: 600), CGPoint(x: 100, y: 700))
        XCTAssertEqual(ordered.start, CGPoint(x: 100, y: 700))
        XCTAssertEqual(ordered.end, CGPoint(x: 300, y: 600))
    }

    // MARK: - 真实 PDF 选字 / 扩选 / 手柄微调

    func testWordSelectionFindsVectorTextAtViewPoint() throws {
        let fixture = try makeFixture()
        let alphaBounds = try wordBounds("Alpha", in: fixture)
        let alphaRect = viewRect(for: alphaBounds, in: fixture)

        let selection = try XCTUnwrap(PDFSelectionDragLogic.wordSelection(
            page: fixture.page, pageSize: fixture.viewSize, extraRotation: 0,
            at: CGPoint(x: alphaRect.midX, y: alphaRect.midY)
        ))
        let text = try XCTUnwrap(selection.string)
        XCTAssertTrue(text.contains("Alpha"), "单击应选中 Alpha，实际：\(text)")
    }

    func testDragSelectionAcrossLinesSelectsBothLines() throws {
        let fixture = try makeFixture()
        let alphaRect = viewRect(for: try wordBounds("Alpha", in: fixture), in: fixture)
        let deltaRect = viewRect(for: try wordBounds("Delta", in: fixture), in: fixture)

        let start = CGPoint(x: alphaRect.minX + 1, y: alphaRect.midY)
        let end = CGPoint(x: deltaRect.maxX - 1, y: deltaRect.midY)
        let forward = try XCTUnwrap(PDFSelectionDragLogic.selection(
            page: fixture.page, pageSize: fixture.viewSize, extraRotation: 0, from: start, to: end
        ))
        let text = try XCTUnwrap(forward.string)
        XCTAssertTrue(text.contains("Alpha"), "跨行拖动应包含首行文字，实际：\(text)")
        XCTAssertTrue(text.contains("Delta"), "跨行拖动应包含末行文字，实际：\(text)")

        // 反向拖动同样应按文档顺序返回文字（起止点自动交换）。
        let backward = try XCTUnwrap(PDFSelectionDragLogic.selection(
            page: fixture.page, pageSize: fixture.viewSize, extraRotation: 0, from: end, to: start
        ))
        XCTAssertEqual(backward.string, text, "反向拖动不应改变按文档顺序排好的选区文本")
    }

    func testHandleAdjustmentExtendsSelectionUsingRealPDF() throws {
        let fixture = try makeFixture()
        let alphaRange = PDFSelectionDragLogic.wordRange(in: try wordBounds("Alpha", in: fixture))
        let gammaRange = PDFSelectionDragLogic.wordRange(in: try wordBounds("gamma", in: fixture))
        let zetaRange = PDFSelectionDragLogic.wordRange(in: try wordBounds("zeta", in: fixture))

        let extended = PDFSelectionHandleLogic.updatedAnchors(
            start: alphaRange.start, end: alphaRange.end, dragging: .end, to: gammaRange.end
        )
        XCTAssertEqual(extended.activeHandle, .end)
        let extendedSelection = try XCTUnwrap(
            fixture.page.selection(from: extended.start, to: extended.end)
        )
        let extendedText = try XCTUnwrap(extendedSelection.string)
        XCTAssertTrue(extendedText.contains("Alpha"))
        XCTAssertTrue(extendedText.contains("gamma"), "拖终点手柄应把选区扩到 gamma，实际：\(extendedText)")

        // 再把起点手柄向下拖过终点（拖到第二行的 zeta）：自动交换，选区文本仍按文档顺序。
        let crossed = PDFSelectionHandleLogic.updatedAnchors(
            start: extended.start, end: extended.end, dragging: .start, to: zetaRange.end
        )
        XCTAssertEqual(crossed.activeHandle, .end)
        XCTAssertEqual(crossed.start, extended.end)
        XCTAssertEqual(crossed.end, zetaRange.end)
        let crossedSelection = try XCTUnwrap(
            fixture.page.selection(from: crossed.start, to: crossed.end)
        )
        let crossedText = try XCTUnwrap(crossedSelection.string)
        XCTAssertTrue(crossedText.contains("zeta"), "交换后选区应仍然有效，实际：\(crossedText)")
    }

    func testLongPressExtensionRangeKeepsOriginalWord() throws {
        let fixture = try makeFixture()
        let betaBounds = try wordBounds("beta", in: fixture)
        let word = PDFSelectionDragLogic.wordRange(in: betaBounds)

        let rightward = PDFSelectionDragLogic.extensionRange(
            wordBounds: betaBounds, to: CGPoint(x: betaBounds.maxX + 80, y: betaBounds.midY)
        )
        XCTAssertEqual(rightward.start, word.start)
        XCTAssertEqual(rightward.end.x, betaBounds.maxX + 80, accuracy: 0.01)

        let leftward = PDFSelectionDragLogic.extensionRange(
            wordBounds: betaBounds, to: CGPoint(x: betaBounds.minX - 80, y: betaBounds.midY)
        )
        XCTAssertEqual(leftward.start.x, betaBounds.minX - 80, accuracy: 0.01)
        XCTAssertEqual(leftward.end, word.end)

        let inside = PDFSelectionDragLogic.extensionRange(
            wordBounds: betaBounds, to: CGPoint(x: betaBounds.midX, y: betaBounds.midY)
        )
        XCTAssertEqual(inside.start, word.start)
        XCTAssertEqual(inside.end, word.end)

        // 真实 PDF：从单词出发向右扩选应包含 beta 与同行的 gamma。
        let selection = try XCTUnwrap(
            fixture.page.selection(from: rightward.start, to: rightward.end)
        )
        let text = try XCTUnwrap(selection.string)
        XCTAssertTrue(text.contains("beta"), "长按扩选必须保留最初长按的单词，实际：\(text)")
        XCTAssertTrue(text.contains("gamma"), "向右继续拖动应扩选到 gamma，实际：\(text)")
    }

    // MARK: - requiresTwoFingerPan 判定

    func testRequiresTwoFingerPanInReadingModeWithPDFTextTool() {
        XCTAssertTrue(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: true,
                hasOverlayTool: false,
                toolMode: .pdfText,
                hasActivePDFTextSelection: false
            ),
            "阅读模式 + A| 必须让单指用于选字（修复原 isReadOnlyMode 提前短路）"
        )
    }

    func testRequiresTwoFingerPanWithActiveSelectionInPenMode() {
        XCTAssertTrue(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: false,
                hasOverlayTool: false,
                toolMode: .ink,
                hasActivePDFTextSelection: true
            ),
            "画笔模式存在活跃 PDF 选区时，UIScrollView 不得抢单指手势"
        )
        XCTAssertTrue(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: true,
                hasOverlayTool: false,
                toolMode: .ink,
                hasActivePDFTextSelection: true
            ),
            "阅读模式存在活跃选区时同样需要双指才能滚动"
        )
    }

    func testRequiresTwoFingerPanDefaultsForOrdinaryReadingAndDrawing() {
        XCTAssertFalse(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: true,
                hasOverlayTool: false,
                toolMode: .ink,
                hasActivePDFTextSelection: false
            ),
            "普通阅读且无选区时应保持单指滚动翻页"
        )
        XCTAssertFalse(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: false,
                hasOverlayTool: false,
                toolMode: .ink,
                hasActivePDFTextSelection: false
            ),
            "画笔模式无选区时单指应能翻页"
        )
        XCTAssertTrue(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: false,
                hasOverlayTool: false,
                toolMode: .transform,
                hasActivePDFTextSelection: false
            ),
            "变换模式仍保持原有的单指选区行为"
        )
        XCTAssertTrue(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: true,
                hasOverlayTool: true,
                toolMode: .ink,
                hasActivePDFTextSelection: false
            ),
            "页工具激活时单指留给工具本身"
        )
        XCTAssertTrue(
            PDFTextPointerPolicy.requiresTwoFingerPan(
                isReadOnlyMode: false,
                hasOverlayTool: false,
                toolMode: .ink,
                hasActivePDFTextSelection: false,
                hasMixedSelection: true
            ),
            "套索选区拖拽需要单指"
        )
    }

    // MARK: - #172 统一选区引擎：OCR 扫描页 / 混合页 / 跨行拖选 / 手柄微调 / 旋转页

    private func makeScannedOCRDocument(source: PDFPageTextSource = .ocr) -> PDFPageTextDocument {
        // 模拟扫描页两行中英混排 OCR 词元（PDF 坐标系：Y 向上）
        let fullText = "Hello world\n深度学习 原理"
        let nsText = fullText as NSString
        func rangeOf(_ s: String) -> NSRange { nsText.range(of: s) }

        let tokens: [PDFTextToken] = [
            PDFTextToken(id: 0, text: "Hello", utf16Range: rangeOf("Hello"), pdfRect: CGRect(x: 40, y: 700, width: 60, height: 18), source: source, lineIndex: 0),
            PDFTextToken(id: 1, text: "world", utf16Range: rangeOf("world"), pdfRect: CGRect(x: 110, y: 700, width: 60, height: 18), source: source, lineIndex: 0),
            PDFTextToken(id: 2, text: "深度", utf16Range: rangeOf("深度"), pdfRect: CGRect(x: 40, y: 660, width: 38, height: 18), source: source, lineIndex: 1),
            PDFTextToken(id: 3, text: "学习", utf16Range: rangeOf("学习"), pdfRect: CGRect(x: 80, y: 660, width: 38, height: 18), source: source, lineIndex: 1),
            PDFTextToken(id: 4, text: "原理", utf16Range: rangeOf("原理"), pdfRect: CGRect(x: 126, y: 660, width: 38, height: 18), source: source, lineIndex: 1)
        ]
        let lines: [PDFTextLine] = [
            PDFTextLine(id: 0, text: "Hello world", utf16Range: rangeOf("Hello world"), pdfRect: CGRect(x: 40, y: 700, width: 130, height: 18), source: source, tokenIndices: 0..<2),
            PDFTextLine(id: 1, text: "深度学习 原理", utf16Range: rangeOf("深度学习 原理"), pdfRect: CGRect(x: 40, y: 660, width: 124, height: 18), source: source, tokenIndices: 2..<5)
        ]
        let key = PDFPageTextCacheKey(
            fingerprint: PDFSourceFingerprint(url: URL(fileURLWithPath: "/tmp/scanned.pdf"), fileSize: 1024, modificationTimeInterval: 100),
            pageIndex: 0
        )
        return PDFPageTextDocument(
            cacheKey: key,
            source: source,
            fullText: fullText,
            hasUsableBodyText: true,
            lines: lines,
            tokens: tokens,
            isBlank: false
        )
    }

    func testOCRDirectCrossLineDragSelectionFromParagraphMiddle() throws {
        let fixture = try makeFixture()
        let ocrDoc = makeScannedOCRDocument(source: .ocr)
        let engine = PDFSelectionInteraction(pageSize: fixture.viewSize, extraRotation: 0)

        // 从第一行中间（"world"）直接跨行拖选到第二行（"学习"），不依赖轻点兜底
        let start = CGPoint(x: 130, y: 709)
        let end = CGPoint(x: 95, y: 669)
        let selection = try XCTUnwrap(engine.dragSelection(in: ocrDoc, page: fixture.page, from: start, to: end))

        XCTAssertEqual(selection.text, "world\n深度学习")
        XCTAssertEqual(selection.tokenRange, 1...3)
        XCTAssertEqual(selection.linePDFRects.count, 2, "跨行拖选应输出逐行高亮框")
        XCTAssertEqual(selection.source, .ocr)

        // 反向拖选顺序不应反转
        let reversed = try XCTUnwrap(engine.dragSelection(in: ocrDoc, page: fixture.page, from: end, to: start))
        XCTAssertEqual(reversed.text, selection.text)
        XCTAssertEqual(reversed.tokenRange, selection.tokenRange)
    }

    func testHybridLongPressExtensionAndHandleTokenAdjustment() throws {
        let fixture = try makeFixture()
        let hybridDoc = makeScannedOCRDocument(source: .hybrid)
        let engine = PDFSelectionInteraction(pageSize: fixture.viewSize, extraRotation: 0)

        // 长按选中 "深度"
        let word = try XCTUnwrap(engine.wordSelection(in: hybridDoc, page: fixture.page, at: CGPoint(x: 55, y: 669)))
        XCTAssertEqual(word.text, "深度")
        XCTAssertEqual(word.tokenRange, 2...2)

        // 长按后不松手向右拖动扩选到 "原理"
        let extended = try XCTUnwrap(
            engine.extendedSelection(in: hybridDoc, page: fixture.page, from: word, to: CGPoint(x: 140, y: 669))
        )
        XCTAssertEqual(extended.text, "深度学习 原理")
        XCTAssertEqual(extended.tokenRange, 2...4)

        // 手柄拖动：起点手柄向下/右拖过终点，自动交换并切换 activeHandle
        let crossed = try XCTUnwrap(
            engine.handleSelection(
                in: hybridDoc, page: fixture.page, current: word, dragging: .start, to: CGPoint(x: 140, y: 669)
            )
        )
        XCTAssertEqual(crossed.activeHandle, .end)
        XCTAssertEqual(crossed.selection.tokenRange, 2...4)

        // 再把终点手柄拖回上一行 "Hello"：交换回 .start
        let crossedBack = try XCTUnwrap(
            engine.handleSelection(
                in: hybridDoc, page: fixture.page, current: crossed.selection, dragging: .end, to: CGPoint(x: 55, y: 709)
            )
        )
        XCTAssertEqual(crossedBack.activeHandle, .start)
        XCTAssertEqual(crossedBack.selection.tokenRange, 0...2)
        XCTAssertEqual(crossedBack.selection.text, "Hello world\n深度")
    }

    func testRotatedPageSelectionOrderAndHandleCentersDoNotInvert() throws {
        let fixture = try makeFixture()
        let alphaBounds = try wordBounds("Alpha", in: fixture)
        let deltaBounds = try wordBounds("Delta", in: fixture)

        // 1. extraRotation = 90°：原顶部行（Alpha）在右侧，原第二行（Delta）在左侧，顺序必须保持 Alpha 在 Delta 前
        let rotatedViewSize = CGSize(width: fixture.viewSize.height, height: fixture.viewSize.width)
        let ordered90 = PDFSelectionOrder.ordered(
            CGPoint(x: deltaBounds.midX, y: deltaBounds.midY),
            CGPoint(x: alphaBounds.midX, y: alphaBounds.midY),
            page: fixture.page,
            pageSize: rotatedViewSize,
            extraRotation: 90
        )
        XCTAssertEqual(ordered90.start, CGPoint(x: alphaBounds.midX, y: alphaBounds.midY), "90° 旋转页跨行拖选顺序不得反转")
        XCTAssertEqual(ordered90.end, CGPoint(x: deltaBounds.midX, y: deltaBounds.midY))

        // 2. extraRotation = 90° 时手柄应位于首行顶端与末行底端
        let lines90 = [
            CGRect(x: 400, y: 80, width: 20, height: 180),
            CGRect(x: 360, y: 80, width: 20, height: 160)
        ]
        let centers90 = try XCTUnwrap(PDFSelectionOverlayLayout.handleCenters(for: lines90, extraRotation: 90))
        XCTAssertEqual(centers90.start.x, 410, accuracy: 0.01)
        XCTAssertEqual(centers90.start.y, 80, accuracy: 0.01)
        XCTAssertEqual(centers90.end.x, 370, accuracy: 0.01)
        XCTAssertEqual(centers90.end.y, 240, accuracy: 0.01)

        // 3. PDF 自带 /Rotate = 90：视觉从上到下，不应受原始 PDF Y 坐标影响
        fixture.page.rotation = 90
        let topPDFPoint = PDFTextSelectionView.viewPointToPDFPoint(
            CGPoint(x: 120, y: 100), page: fixture.page, pageSize: rotatedViewSize, extraRotation: 0
        )
        let bottomPDFPoint = PDFTextSelectionView.viewPointToPDFPoint(
            CGPoint(x: 120, y: 240), page: fixture.page, pageSize: rotatedViewSize, extraRotation: 0
        )
        XCTAssertTrue(
            PDFSelectionOrder.isBefore(topPDFPoint, bottomPDFPoint, page: fixture.page, pageSize: rotatedViewSize, extraRotation: 0),
            "PDF 自带 /Rotate=90 时视觉上方点应排在视觉下方点之前"
        )
    }

    // MARK: - #173 AI 侧栏：视觉能力、6 类错误展示与切页回跳

    func testVisionCapabilityAllowsImageInputOnlyWhenSupported() {
        XCTAssertTrue(AIModelVisionCapability.supported.allowsImageInput)
        XCTAssertFalse(AIModelVisionCapability.unsupported.allowsImageInput)
        XCTAssertFalse(AIModelVisionCapability.unknown.allowsImageInput)
    }

    func testPageActionFailurePresentationCoversAllSixReasonsAndPageJump() {
        let originPage = UUID()
        let otherPage = UUID()

        // 1. pageUnreadable + 切页状态
        let unreadable = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .summarizePage,
                originPageID: originPage,
                originPageNumber: 3,
                usedImageAttachment: false,
                failureReason: .pageUnreadable(detail: "PDF 文件句柄已失效")
            ),
            currentPageID: otherPage,
            visionCapability: .supported,
            needsAPIKeySetup: false
        )
        XCTAssertTrue(unreadable.isOnDifferentPage, "当前页与原页不同应展示返回原页引导")
        XCTAssertTrue(unreadable.actions.contains { $0.kind == .retry })

        // 2. noUsableBodyText（支持识图 vs 不支持识图）
        let noTextVisionOK = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .translatePage,
                originPageID: originPage,
                originPageNumber: 5,
                usedImageAttachment: false,
                failureReason: .noUsableBodyText(pageNumber: 5)
            ),
            currentPageID: originPage,
            visionCapability: .supported,
            needsAPIKeySetup: false
        )
        XCTAssertFalse(noTextVisionOK.isOnDifferentPage)
        XCTAssertTrue(noTextVisionOK.actions.contains { $0.kind == .attachScreenshot })

        let noTextVisionNo = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .translatePage,
                originPageID: originPage,
                originPageNumber: 5,
                usedImageAttachment: false,
                failureReason: .noUsableBodyText(pageNumber: 5)
            ),
            currentPageID: originPage,
            visionCapability: .unsupported,
            needsAPIKeySetup: false
        )
        XCTAssertTrue(noTextVisionNo.actions.contains { $0.kind == .switchModel })

        // 3. ocrFailed
        let ocrFailed = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .summarizePage,
                originPageID: originPage,
                originPageNumber: 2,
                usedImageAttachment: false,
                failureReason: .ocrFailed(detail: "Vision 识别超时")
            ),
            currentPageID: originPage,
            visionCapability: .supported,
            needsAPIKeySetup: false
        )
        XCTAssertTrue(ocrFailed.actions.contains { $0.kind == .retry })
        XCTAssertTrue(ocrFailed.actions.contains { $0.kind == .attachScreenshot })

        // 4. screenshotFailed
        let screenshotFailed = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .summarizePage,
                originPageID: originPage,
                originPageNumber: 2,
                usedImageAttachment: true,
                failureReason: .screenshotFailed(detail: "渲染尺寸为 0")
            ),
            currentPageID: originPage,
            visionCapability: .supported,
            needsAPIKeySetup: false
        )
        XCTAssertTrue(screenshotFailed.actions.contains { $0.kind == .retry })
        XCTAssertTrue(screenshotFailed.actions.contains { $0.kind == .fallbackTextOnly })

        // 5. modelUnsupportedImage (hasTextFallback true vs false)
        let unsupportedWithFallback = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .translatePage,
                originPageID: originPage,
                originPageNumber: 4,
                usedImageAttachment: true,
                failureReason: .modelUnsupportedImage(model: "deepseek-flash", provider: .deepSeek, hasTextFallback: true)
            ),
            currentPageID: originPage,
            visionCapability: .unsupported,
            needsAPIKeySetup: false
        )
        XCTAssertTrue(unsupportedWithFallback.actions.contains { $0.kind == .switchModel })
        XCTAssertTrue(unsupportedWithFallback.actions.contains { $0.kind == .fallbackTextOnly })

        let unsupportedNoFallback = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .translatePage,
                originPageID: originPage,
                originPageNumber: 4,
                usedImageAttachment: true,
                failureReason: .modelUnsupportedImage(model: "deepseek-flash", provider: .deepSeek, hasTextFallback: false)
            ),
            currentPageID: originPage,
            visionCapability: .unsupported,
            needsAPIKeySetup: false
        )
        XCTAssertFalse(unsupportedNoFallback.actions.contains { $0.kind == .fallbackTextOnly })

        // 6. requestFailed
        let requestFailed = AIPageActionFailurePresentation.make(
            context: AIPageActionRetryContext(
                action: .generateFlashcard,
                originPageID: originPage,
                originPageNumber: 1,
                usedImageAttachment: false,
                failureReason: .requestFailed(.unauthorized("Invalid key"))
            ),
            currentPageID: originPage,
            visionCapability: .supported,
            needsAPIKeySetup: false
        )
        XCTAssertTrue(requestFailed.actions.contains { $0.kind == .retry })
        XCTAssertTrue(requestFailed.actions.contains { $0.kind == .configureAPI })
    }
}
