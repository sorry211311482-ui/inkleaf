import XCTest
import UIKit
@testable import Inkleaf

/// #126：PDF 教材后加页继承比例、在指定页之前插入、编辑器布局设置持久化。
final class GhostPullAndPDFSizeTests: XCTestCase {
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GhostPullTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDirectory {
            try? FileManager.default.removeItem(at: tempDirectory)
        }
    }

    private func makeModel(paper: PaperTemplate = .grid,
                           format: PaperFormat = PaperFormat()) -> (Notebook, EditorModel, NotebookStore) {
        let notebook = Notebook(name: "PDF 尺寸继承", paper: paper, paperFormat: format)
        let store = NotebookStore(directory: tempDirectory.appendingPathComponent("GhostPull.inkleaf"))
        let model = EditorModel(notebook: notebook, store: store)
        return (notebook, model, store)
    }

    private func makePDFData(size: CGSize) -> Data {
        let bounds = CGRect(origin: .zero, size: size)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(bounds)
            UIGraphicsPushContext(cg)
            ("Wide PDF" as NSString).draw(
                at: CGPoint(x: 20, y: 30),
                withAttributes: [
                    .font: UIFont.systemFont(ofSize: 14),
                    .foregroundColor: UIColor.black
                ]
            )
            UIGraphicsPopContext()
        }
    }

    private func insertWidePDF(into model: EditorModel, atEnd: Bool = true) throws -> Page {
        let url = tempDirectory.appendingPathComponent("wide.pdf")
        try makePDFData(size: CGSize(width: 800, height: 500)).write(to: url, options: .atomic)
        let inserted = try model.insertPDFPages(from: url, pageIndices: [0],
                                                after: nil, atEnd: atEnd)
        return try XCTUnwrap(inserted.first)
    }

    // MARK: - PDF 尺寸继承

    func testAddDefaultPageInheritsPDFAspectRatioAndPersists() throws {
        let (notebook, model, store) = makeModel()
        let pdfPage = try insertWidePDF(into: model)
        XCTAssertEqual(pdfPage.effectiveAspectRatio, 1.6, accuracy: 0.0001)

        let draft = model.addDefaultPage(atEnd: true)
        XCTAssertNil(draft.pdfSource, "拉动加页仍是普通纸张演算页")
        XCTAssertEqual(draft.template, .grid, "模板仍使用笔记本默认纸张")
        XCTAssertEqual(try XCTUnwrap(draft.customAspectRatio), 1.6, accuracy: 0.0001)
        XCTAssertEqual(draft.effectiveAspectRatio, 1.6, accuracy: 0.0001,
                       "新演算页应严丝合缝继承 PDF 页宽高比")
        XCTAssertEqual(draft.height(forWidth: 320), 200, accuracy: 0.001)
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        let persisted = try XCTUnwrap(reloaded.pages.first { $0.id == draft.id })
        XCTAssertEqual(try XCTUnwrap(persisted.customAspectRatio), 1.6, accuracy: 0.0001)
        XCTAssertEqual(persisted.effectiveAspectRatio, 1.6, accuracy: 0.0001)
    }

    func testAddPageAfterPDFInheritsAspectRatio() throws {
        let (notebook, model, store) = makeModel()
        let pdfPage = try insertWidePDF(into: model)
        model.setCurrentPage(pdfPage.id)

        let after = model.addPage(after: pdfPage.id, template: .lined)
        XCTAssertEqual(try XCTUnwrap(after.customAspectRatio), 1.6, accuracy: 0.0001)
        XCTAssertEqual(after.effectiveAspectRatio, 1.6, accuracy: 0.0001)
        XCTAssertEqual(Array(model.pages.map(\.id).suffix(2)), [pdfPage.id, after.id])
        let next = model.addPage(after: after.id, template: .blank)
        XCTAssertEqual(next.effectiveAspectRatio, 1.6, accuracy: 0.0001)
        model.saveNow()

        let reloaded = EditorModel(notebook: notebook, store: store)
        let persisted = try XCTUnwrap(reloaded.pages.first { $0.id == after.id })
        XCTAssertEqual(persisted.effectiveAspectRatio, 1.6, accuracy: 0.0001)

        // 普通纸张页之间加页不引入自定义比例。
        let firstPage = try XCTUnwrap(model.pages.first)
        let plain = model.addPage(after: firstPage.id, template: .blank)
        XCTAssertNil(plain.customAspectRatio)
        XCTAssertEqual(plain.effectiveAspectRatio,
                       PaperFormat().size.aspectRatio, accuracy: 0.0001)
    }

    func testCustomAspectRatioSwapsForQuarterTurns() {
        var page = Page(template: .blank)
        page.customAspectRatio = 1.6
        XCTAssertEqual(page.effectiveAspectRatio, 1.6, accuracy: 0.0001)
        page.rotationDegrees = 90
        XCTAssertEqual(page.effectiveAspectRatio, 1 / 1.6, accuracy: 0.0001)
        page.rotationDegrees = 180
        XCTAssertEqual(page.effectiveAspectRatio, 1.6, accuracy: 0.0001)
        page.rotationDegrees = 270
        XCTAssertEqual(page.effectiveAspectRatio, 1 / 1.6, accuracy: 0.0001)
    }

    func testPageDecodesLegacyJSONWithoutCustomAspectRatio() throws {
        let page = Page(template: .lined, now: Date(timeIntervalSince1970: 100))
        let encoder = JSONEncoder()
        let data = try encoder.encode(page)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "customAspectRatio")
        let legacyData = try JSONSerialization.data(withJSONObject: object)
        let decoded = try JSONDecoder().decode(Page.self, from: legacyData)
        XCTAssertNil(decoded.customAspectRatio)
    }

    // MARK: - 在指定页之前插入

    func testInsertBeforeFirstPageKeepsOrder() throws {
        let (_, model, _) = makeModel()
        let first = try XCTUnwrap(model.pages.first)

        XCTAssertTrue(NewPagePosition.allCases.contains(.before))
        XCTAssertEqual(NewPagePosition.before.title, "在之前")

        let inserted = model.addPage(before: first.id, template: .dotted)
        XCTAssertEqual(model.pages.count, 2)
        XCTAssertEqual(model.pages[0].id, inserted.id, "新页应插入到第 1 页之前")
        XCTAssertEqual(model.pages[1].id, first.id, "原第 1 页应顺延为第 2 页")
        XCTAssertEqual(model.currentPageID, inserted.id)
        XCTAssertEqual(model.document.lastOpenedPageID, inserted.id)
    }

    // MARK: - 编辑器布局设置

    func testLayoutSettingsPersistToUserDefaults() throws {
        let suiteName = "GhostPullLayout-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = EditorLayoutSettings(defaults: defaults)
        XCTAssertTrue(settings.pullToAddPageEnabled, "默认允许拉动加页")
        XCTAssertFalse(settings.undoRedoOnRight, "撤销/重做默认居左")
        XCTAssertTrue(settings.showFloatingPageNumber, "默认显示浮动页码")

        settings.pullToAddPageEnabled = false
        settings.undoRedoOnRight = true
        settings.showFloatingPageNumber = false

        let reloaded = EditorLayoutSettings(defaults: defaults)
        XCTAssertFalse(reloaded.pullToAddPageEnabled)
        XCTAssertTrue(reloaded.undoRedoOnRight)
        XCTAssertFalse(reloaded.showFloatingPageNumber)
    }
}
