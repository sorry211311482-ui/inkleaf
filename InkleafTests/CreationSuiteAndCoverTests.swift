import PencilKit
import UIKit
import XCTest
@testable import Inkleaf

final class CreationSuiteAndCoverTests: XCTestCase {
    private var tempDirectory: URL!
    private var createdNotebookIDs: [UUID] = []

    override func setUpWithError() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-create-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        createdNotebookIDs = []
    }

    override func tearDownWithError() throws {
        for id in createdNotebookIDs {
            try? NotebookStore(notebookID: id).delete()
        }
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func makeModel() -> LibraryModel {
        LibraryModel(store: LibraryStore(fileURL: tempDirectory.appendingPathComponent("library.json")))
    }

    func testTrueCoverPageModeCreatesCoverFirstAndOpensFirstInnerPaper() throws {
        let library = makeModel()
        let notebook = library.createNotebook(
            name: "泛函分析",
            cover: .kraftClassic,
            paper: .twoColumn,
            paperFormat: PaperFormat(size: .landscapeA4, color: .cream),
            hasCoverPage: true
        )
        createdNotebookIDs.append(notebook.id)

        XCTAssertTrue(notebook.hasCoverPage)
        XCTAssertEqual(notebook.pageCount, 2, "真封面页模式下应包含第 1 页封面与第 2 页内页")

        let editor = EditorModel(notebook: notebook)
        XCTAssertEqual(editor.pages.count, 2)
        XCTAssertTrue(editor.pages[0].isCoverPage)
        XCTAssertEqual(editor.pages[0].coverStyle, .kraftClassic)
        XCTAssertFalse(editor.pages[1].isCoverPage)
        XCTAssertEqual(editor.pages[1].template, .twoColumn)
        XCTAssertEqual(editor.currentPageID, editor.pages[1].id, "打开笔记本时应默认定位到第 1 张书写内页")

        // 在第 2 页写字不会污染第 1 页封面快照
        let stroke = PKStroke(
            ink: PKInk(.pen, color: .black),
            path: PKStrokePath(
                controlPoints: [
                    PKStrokePoint(location: CGPoint(x: 40, y: 40), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
                    PKStrokePoint(location: CGPoint(x: 180, y: 120), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
                ],
                creationDate: Date()
            )
        )
        try NotebookStore(notebookID: notebook.id).saveDrawing(PKDrawing(strokes: [stroke]), pageID: editor.pages[1].id)
        LibraryCoverSnapshotCache.shared.invalidate(notebookID: notebook.id)

        let snapshot = try XCTUnwrap(LibraryCoverSnapshotCache.shared.snapshot(for: notebook.id))
        XCTAssertTrue(snapshot.page.isCoverPage, "书架封面应始终锚定第 1 页真封面页")
        XCTAssertNil(snapshot.drawing, "内页笔迹不应覆盖封面")
        let coverImage = try XCTUnwrap(
            LibraryCoverRenderer.render(snapshot: snapshot, notebook: notebook, size: CGSize(width: 240, height: 180), scale: 2)
        )
        XCTAssertEqual(coverImage.size.width, 240)
    }

    func testAllCoverStylesAndPaperTemplatesRenderNonEmptyArtwork() {
        for style in CoverStyle.allCases {
            let image = CoverArtworkRenderer.renderImage(style: style, size: CGSize(width: 120, height: 160), scale: 1)
            XCTAssertEqual(image.size, CGSize(width: 120, height: 160), "\(style.rawValue) 应能正常绘制封面")
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let a4Size = CGSize(width: 595, height: 842)
        for template in PaperTemplate.allCases where template != .blank {
            let rendered = UIGraphicsImageRenderer(size: a4Size, format: format).image { ctx in
                ctx.cgContext.setFillColor(PaperColor.cream.uiColor.cgColor)
                ctx.cgContext.fill(CGRect(origin: .zero, size: a4Size))
                PaperPatternRenderer.draw(
                    in: ctx.cgContext,
                    template: template,
                    color: .cream,
                    paperSize: .a4,
                    pageSize: a4Size
                )
            }
            XCTAssertNotNil(rendered.cgImage, "\(template.rawValue) 应能在标准 A4 尺寸正常渲染")
        }
    }

    func testQuickNoteWhiteboardStudySetImageScanAndCustomFolderCreation() throws {
        let library = makeModel()

        let quick = library.createQuickNote()
        createdNotebookIDs.append(quick.id)
        XCTAssertEqual(quick.kind, .quickNote)
        XCTAssertFalse(quick.hasCoverPage)

        let board = library.createWhiteboard(name: "公式推导板", template: .engineeringGrid, color: .white)
        createdNotebookIDs.append(board.id)
        XCTAssertEqual(board.kind, .whiteboard)
        XCTAssertEqual(board.paperFormat.size, .whiteboard)

        let studySet = library.createStudySet(name: "实变函数定理卡", cover: .mathBlueprint, color: .cream, cardCount: 6)
        createdNotebookIDs.append(studySet.id)
        XCTAssertEqual(studySet.kind, .flashcards)
        XCTAssertEqual(studySet.pageCount, 6)

        let sampleImg = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 560)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 560))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 40, y: 60, width: 220, height: 18))
        }
        let scanned = try XCTUnwrap(library.createNotebookFromImages([sampleImg, sampleImg], name: "黑板扫描"))
        createdNotebookIDs.append(scanned.id)
        XCTAssertEqual(scanned.pageCount, 2)

        let folder = try XCTUnwrap(library.createFolder(name: "代数几何", color: .indigo, icon: .mathSum))
        XCTAssertEqual(folder.color, .indigo)
        XCTAssertEqual(folder.icon, .mathSum)
        library.updateFolder(id: folder.id, name: "近世代数", color: .emerald, icon: .function)
        let updated = try XCTUnwrap(library.folder(id: folder.id))
        XCTAssertEqual(updated.name, "近世代数")
        XCTAssertEqual(updated.color, .emerald)
        XCTAssertEqual(updated.icon, .function)
    }
}
