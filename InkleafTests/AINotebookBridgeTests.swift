import XCTest
import PDFKit
import PencilKit
import SwiftUI
import UIKit
@testable import Inkleaf

/// #139 页面上下文提取与 AI 回复一键回写笔记批注 / 闪卡页。
final class AINotebookBridgeTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempRoot)
    }

    // MARK: - 测试数据

    private func makePlainModel() -> (EditorModel, NotebookStore) {
        let notebook = Notebook(name: "AI 测试本", cover: .forest, paper: .lined)
        let store = NotebookStore(directory: tempRoot.appendingPathComponent("\(notebook.id.uuidString).inkleaf"))
        return (EditorModel(notebook: notebook, store: store), store)
    }

    private func makePDFData(size: CGSize = CGSize(width: 420, height: 595)) -> Data {
        let bounds = CGRect(origin: .zero, size: size)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        return renderer.pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(bounds)
            UIGraphicsPushContext(cg)
            ("AI_BRIDGE_PDF_TEXT" as NSString).draw(
                at: CGPoint(x: 40, y: 60),
                withAttributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
                    .foregroundColor: UIColor.black
                ]
            )
            ("Inkleaf AI bridge page one" as NSString).draw(
                at: CGPoint(x: 40, y: 120),
                withAttributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: 16, weight: .bold),
                    .foregroundColor: UIColor.black
                ]
            )
            UIGraphicsPopContext()
        }
    }

    private func makePDFModel(data: Data? = nil) throws -> (EditorModel, Notebook, Page) {
        let notebook = Notebook(name: "PDF AI 本", cover: .forest, paper: .blank)
        let store = NotebookStore(directory: tempRoot.appendingPathComponent("\(notebook.id.uuidString).inkleaf"))
        let assetID = UUID()
        try store.savePDF(data ?? makePDFData(), assetID: assetID)
        var page = Page(template: .blank)
        page.pdfSource = PDFPageSource(assetID: assetID, pageIndex: 0,
                                       pageWidth: 420, pageHeight: 595)
        try store.save(NotebookDocument(id: notebook.id, name: notebook.name, pages: [page]))
        let model = EditorModel(notebook: notebook, store: store)
        return (model, notebook, page)
    }

    private func inkColor() -> ElementColor {
        ElementColor(Color.black.resolve(in: EnvironmentValues()))
    }

    private func frame(of element: TextElement) -> CGRect {
        CGRect(origin: element.origin,
               size: CGSize(width: element.width, height: element.displayHeight))
    }

    // MARK: - 页面上下文

    @MainActor
    func testExtractPageContextIncludesPDFTextTextBoxAndCompressedScreenshot() async throws {
        let (model, notebook, page) = try makePDFModel()
        model.addElement(
            .text(TextElement(origin: CGPoint(x: 24, y: 140), width: 260,
                              text: "AI_BRIDGE_TEXTBOX 正文", color: inkColor())),
            to: page.id,
            undoManager: nil
        )

        let extracted = await AINotebookBridge.extractPageContext(
            model: model,
            pageID: page.id,
            notebookName: notebook.name,
            pageSize: CGSize(width: 500, height: 708),
            includeScreenshot: true
        )
        let snapshot = try XCTUnwrap(extracted)

        XCTAssertEqual(snapshot.notebookName, notebook.name)
        XCTAssertEqual(snapshot.pageID, page.id)
        XCTAssertEqual(snapshot.pageNumber, 1)
        XCTAssertTrue(snapshot.extractedText.contains("AI_BRIDGE_PDF_TEXT"),
                      "应提取 PDF 页的可选文字")
        XCTAssertTrue(snapshot.extractedText.contains("AI_BRIDGE_TEXTBOX"),
                      "应收集当前页文本框文字")

        let jpeg = try XCTUnwrap(snapshot.screenshotJPEGData, "includeScreenshot 为真时应返回 JPEG")
        XCTAssertEqual(Array(jpeg.prefix(2)), [0xFF, 0xD8], "截图应为 JPEG 数据")
        let image = try XCTUnwrap(UIImage(data: jpeg))
        XCTAssertGreaterThan(image.size.width, 300)
        XCTAssertLessThanOrEqual(image.size.width, 1200)
    }

    @MainActor
    func testExtractPageContextWithoutScreenshotOnlyReturnsText() async throws {
        let (model, notebook, page) = try makePDFModel()
        let extracted = await AINotebookBridge.extractPageContext(
            model: model,
            pageID: page.id,
            notebookName: notebook.name,
            includeScreenshot: false
        )
        let snapshot = try XCTUnwrap(extracted)

        XCTAssertTrue(snapshot.extractedText.contains("AI_BRIDGE_PDF_TEXT"))
        XCTAssertNil(snapshot.screenshotJPEGData)
    }

    // MARK: - #173 原生文字、底图和批注分流

    @MainActor
    func testPageMaterialRetainsBothAnnotationSourcesWithNativeScannedAndHybridText() async throws {
        let scan = PDFOCRFixture.scan([("Orchid archive", CGPoint(x: 40, y: 230))])
        let scanned = PDFOCRFixture.data { _, _ in scan.draw(at: .zero) }
        let cases: [(Data, String, Bool)] = [
            (makePDFData(), "AI_BRIDGE_PDF_TEXT", false),
            (scanned, "Orchid archive", true),
            (PDFOCRFixture.mixedData(), "Orchid archive", true)
        ]
        for (data, expected, usesOCR) in cases {
            let (model, notebook, page) = try makePDFModel(data: data)
            let box = TextElement(origin: CGPoint(x: 10, y: 90), width: 180, text: "额外文本框", color: inkColor())
            model.addElement(.text(box), to: page.id, undoManager: nil)
            let points = [CGPoint(x: 30, y: 20), CGPoint(x: 95, y: 47)].map {
                PKStrokePoint(location: $0, timeOffset: $0.x / 100, size: CGSize(width: 4, height: 4),
                              opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            let stroke = PKStroke(ink: PKInk(.pen, color: .black),
                                  path: PKStrokePath(controlPoints: points, creationDate: Date()))
            model.updateDrawing(PKDrawing(strokes: [stroke]), pageID: page.id)

            let material = await AINotebookBridge.extractPageMaterial(
                model: model, notebookName: notebook.name,
                handwritingRecognizer: { drawing, _ in
                    XCTAssertEqual(drawing.strokes.count, 1)
                    return "独立笔迹"
                },
                screenshotRenderer: { _, _, _, _ in XCTFail("文本操作不应渲染截图"); return nil }
            )
            let snapshot = try XCTUnwrap(material.snapshot)
            XCTAssertNil(material.failure)
            XCTAssertTrue(material.hasUsableBodyText)
            XCTAssertEqual(material.usedPDFOCR, usesOCR)
            XCTAssertTrue(material.includesHandwriting && material.includesTextBoxes && snapshot.mayContainAnnotations)
            XCTAssertTrue(snapshot.extractedText.localizedCaseInsensitiveContains(expected), snapshot.extractedText)
            XCTAssertTrue(snapshot.extractedText.contains("【文本框】\n额外文本框"))
            XCTAssertTrue(snapshot.extractedText.contains("【手写识别】\n独立笔迹"))
            XCTAssertNil(snapshot.screenshotJPEGData)
            let source = try XCTUnwrap(page.pdfSource)
            let url = model.pdfURL(assetID: source.assetID)
            let original = try XCTUnwrap(PDFPageOCRService.shared.cachedDocument(for: url, pageIndex: 0))
            XCTAssertFalse(original.fullText.contains("独立笔迹"))
            XCTAssertFalse(original.fullText.contains("额外文本框"))
            XCTAssertEqual(try Data(contentsOf: url), data)
            XCTAssertEqual(model.drawing(for: page.id).strokes.count, 1)
        }
    }

    @MainActor
    func testHeaderAndPageNumberAloneAreNotMaterialButImageCanBePreviewed() async throws {
        let data = PDFOCRFixture.data { _, _ in
            PDFOCRFixture.drawText("Newsletter", at: CGPoint(x: 40, y: 12), size: 15)
            PDFOCRFixture.drawText("Page 3", at: CGPoint(x: 140, y: 557), size: 15)
        }
        let (model, notebook, page) = try makePDFModel(data: data)
        let empty = await AINotebookBridge.extractPageMaterial(model: model, notebookName: notebook.name)
        XCTAssertFalse(empty.hasUsableBodyText)
        XCTAssertEqual(empty.snapshot?.extractedText, "")
        XCTAssertEqual(empty.failure, .noUsableBodyText(pageNumber: 1))
        let preview = await AINotebookBridge.extractPageMaterial(
            model: model, notebookName: notebook.name, includeScreenshot: true
        )
        XCTAssertNil(preview.failure)
        XCTAssertFalse(preview.hasUsableBodyText)
        XCTAssertFalse(try XCTUnwrap(preview.snapshot).mayContainAnnotations)
        XCTAssertNotNil(UIImage(data: try XCTUnwrap(preview.snapshot?.screenshotJPEGData)))

        let note = TextElement(origin: .zero, width: 170, text: "本页批注", color: inkColor())
        model.addElement(.text(note), to: page.id, undoManager: nil)
        let annotated = await AINotebookBridge.extractPageMaterial(model: model, notebookName: notebook.name)
        XCTAssertEqual(annotated.snapshot?.extractedText, "【文本框】\n本页批注")
    }

    @MainActor
    func testUnreadablePDFRecognitionErrorAndScreenshotFailureAreDistinct() async throws {
        let (model, notebook, page) = try makePDFModel()
        let badPage = await AINotebookBridge.extractPageMaterial(
            model: model, pageID: UUID(), notebookName: notebook.name
        )
        guard case .pageUnreadable = badPage.failure else { return XCTFail("无效页应提示无法读取") }
        XCTAssertNil(badPage.snapshot)
        let failing = PDFPageOCRService { _ in throw URLError(.timedOut) }
        let failed = await AINotebookBridge.extractPageMaterial(
            model: model, notebookName: notebook.name, textProvider: failing
        )
        guard case .ocrFailed = failed.failure else { return XCTFail("应报告 OCR 失败") }
        XCTAssertNil(failed.snapshot?.screenshotJPEGData)
        let preview = await AINotebookBridge.extractPageMaterial(
            model: model, notebookName: notebook.name, includeScreenshot: true, textProvider: failing
        )
        XCTAssertNil(preview.failure)
        XCTAssertNotNil(preview.snapshot?.screenshotJPEGData)

        let imageError = await AINotebookBridge.extractPageMaterial(
            model: model, notebookName: notebook.name, includeScreenshot: true,
            screenshotRenderer: { _, _, _, _ in nil }
        )
        guard case .screenshotFailed = imageError.failure else { return XCTFail("应报告截图失败") }
        XCTAssertTrue(imageError.hasUsableBodyText)
        XCTAssertNil(imageError.snapshot?.screenshotJPEGData)
        let source = try XCTUnwrap(page.pdfSource)
        try FileManager.default.removeItem(at: model.pdfURL(assetID: source.assetID))
        let missing = await AINotebookBridge.extractPageMaterial(
            model: model, notebookName: notebook.name, includeScreenshot: true
        )
        guard case .pageUnreadable = missing.failure else { return XCTFail("原件丢失不得发送纸张底图") }
        XCTAssertNil(missing.snapshot)
    }

    @MainActor
    func testLongPDFDoesNotDisplaceAnnotationSections() async throws {
        let (model, notebook, page) = try makePDFModel()
        let note = TextElement(origin: .zero, width: 170, text: "复习小结", color: inkColor())
        model.addElement(.text(note), to: page.id, undoManager: nil)
        let longPDF = PDFPageOCRService { key in
            PDFPageTextDocument(cacheKey: key, source: .native, fullText: String(repeating: "内容", count: 9000),
                                hasUsableBodyText: true, lines: [], tokens: [], isBlank: false)
        }
        let material = await AINotebookBridge.extractPageMaterial(
            model: model, notebookName: notebook.name, textProvider: longPDF
        )
        let text = try XCTUnwrap(material.snapshot?.extractedText)
        XCTAssertEqual(text.count, AINotebookBridge.maxExtractedCharacters)
        XCTAssertTrue(text.hasSuffix("【文本框】\n复习小结"))
    }

    // MARK: - 文本批注

    func testInsertTextNoteKeepsInsidePageAndOffsetsRepeatedNotes() throws {
        let (model, _) = makePlainModel()
        let pageID = model.pages[0].id
        let pageSize = CGSize(width: 600, height: 850)

        let first = try XCTUnwrap(AINotebookBridge.insertTextNote(
            "第一段\r\n\r\n\r\n第二段   ",
            on: pageID,
            pageSize: pageSize,
            model: model,
            undoManager: nil
        ))
        XCTAssertEqual(first.text, "第一段\n\n第二段", "应保留段落并合并多余空行")
        XCTAssertGreaterThanOrEqual(first.width, 240)
        XCTAssertLessThanOrEqual(first.width, 440)

        let firstFrame = frame(of: first)
        XCTAssertGreaterThanOrEqual(firstFrame.minX, 0)
        XCTAssertGreaterThanOrEqual(firstFrame.minY, 0)
        XCTAssertLessThanOrEqual(firstFrame.maxX, pageSize.width)
        XCTAssertLessThanOrEqual(firstFrame.maxY, pageSize.height)

        let second = try XCTUnwrap(AINotebookBridge.insertTextNote(
            "第二条 AI 回复",
            on: pageID,
            pageSize: pageSize,
            model: model,
            undoManager: nil
        ))
        let secondFrame = frame(of: second)
        XCTAssertFalse(firstFrame.intersects(secondFrame), "连续插入的文本框不应完全重叠")
        XCTAssertLessThanOrEqual(secondFrame.maxY, pageSize.height)
        XCTAssertEqual(model.pages[0].elements.count, 2)

        XCTAssertNil(AINotebookBridge.insertTextNote(
            "  \n \t ", on: pageID, pageSize: pageSize, model: model, undoManager: nil
        ), "空白文本不应写入")
    }

    func testInsertTextNoteSupportsUndoAndRedo() throws {
        let (model, _) = makePlainModel()
        let pageID = model.pages[0].id
        let undo = UndoManager()
        undo.beginUndoGrouping()
        let element = try XCTUnwrap(AINotebookBridge.insertTextNote(
            "可撤销的 AI 批注",
            on: pageID,
            pageSize: CGSize(width: 600, height: 850),
            model: model,
            undoManager: undo
        ))
        undo.endUndoGrouping()
        XCTAssertEqual(model.pages[0].elements.filter { $0.id == element.id }.count, 1)

        undo.undo()
        XCTAssertTrue(model.pages[0].elements.isEmpty, "撤销后应移除 AI 批注文本框")

        undo.redo()
        XCTAssertEqual(model.pages[0].elements.count, 1, "重做后应恢复 AI 批注文本框")
    }

    // MARK: - 闪卡页

    func testInsertFlashcardPagePlacesQuestionAndAnswerOnCorrectHalves() throws {
        let (model, _) = makePlainModel()
        let pageID = model.pages[0].id
        let referenceSize = CGSize(width: 600, height: 848)
        let draft = AIFlashcardDraft(
            question: "为什么天空是蓝色？因为瑞利散射让短波蓝光更容易被散射。",
            answer: "空气分子对波长较短的蓝紫光散射更强，因此天空呈现蓝色。"
        )

        let flashcard = try XCTUnwrap(AINotebookBridge.insertFlashcardPage(
            draft,
            after: pageID,
            referencePageSize: referenceSize,
            model: model
        ))

        XCTAssertEqual(flashcard.template, .flashcard)
        XCTAssertEqual(model.pages.count, 2)
        XCTAssertEqual(model.pages[0].id, pageID, "原页面应保持原位置")
        XCTAssertEqual(model.pages[1].id, flashcard.id, "闪卡页应插入当前页之后")

        let stored = model.pages[1]
        let boxes = stored.elements.compactMap { element -> TextElement? in
            guard case .text(let box) = element else { return nil }
            return box
        }
        XCTAssertEqual(boxes.count, 2)
        let question = boxes[0]
        let answer = boxes[1]
        XCTAssertEqual(question.text, draft.question)
        XCTAssertEqual(answer.text, draft.answer)

        let layoutHeight = stored.height(forWidth: referenceSize.width)
        XCTAssertLessThan(question.origin.y, layoutHeight * 0.45, "问题应位于分界线上半区")
        XCTAssertGreaterThanOrEqual(answer.origin.y, layoutHeight * 0.45, "答案应位于分界线下半区")
        XCTAssertLessThanOrEqual(question.origin.x + question.width, referenceSize.width)
        XCTAssertLessThanOrEqual(answer.origin.x + answer.width, referenceSize.width)
        XCTAssertEqual(stored.title, String(draft.question.prefix(20)), "应为闪卡页写入简短大纲标题")
    }

    // MARK: - 损坏笔记只读

    @MainActor
    func testBridgeRefusesToWriteToCorruptedNotebook() async throws {
        let notebook = Notebook(name: "损坏的笔记", cover: .forest, paper: .lined)
        let store = NotebookStore(directory: tempRoot.appendingPathComponent("\(notebook.id.uuidString).inkleaf"))
        try FileManager.default.createDirectory(at: store.directory, withIntermediateDirectories: true)
        try Data("{ 这不是有效的笔记本数据".utf8)
            .write(to: store.directory.appendingPathComponent("notebook.json"), options: .atomic)

        let model = EditorModel(notebook: notebook, store: store)
        XCTAssertTrue(model.loadFailed)
        let fallbackPageID = try XCTUnwrap(model.pages.first?.id)

        XCTAssertNil(AINotebookBridge.insertTextNote(
            "不应写入", on: fallbackPageID,
            pageSize: CGSize(width: 600, height: 850),
            model: model, undoManager: nil
        ))
        XCTAssertNil(AINotebookBridge.insertFlashcardPage(
            AIFlashcardDraft(question: "问", answer: "答"),
            after: fallbackPageID,
            referencePageSize: CGSize(width: 600, height: 850),
            model: model
        ))
        let corruptedSnapshot = await AINotebookBridge.extractPageContext(
            model: model,
            pageID: fallbackPageID,
            notebookName: notebook.name,
            includeScreenshot: false
        )
        XCTAssertNil(corruptedSnapshot)
        XCTAssertTrue(model.pages[0].elements.isEmpty, "只读回退文档不应被写入")
    }
}
