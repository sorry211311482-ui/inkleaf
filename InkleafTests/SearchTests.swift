import XCTest
import SwiftUI
import PencilKit
import UIKit
@testable import Inkleaf

/// 查找索引与手写识别测试。
final class SearchTests: XCTestCase {
    private func page(with text: String) -> Page {
        var page = Page(template: .blank)
        page.elements = [.text(TextElement(
            origin: CGPoint(x: 40, y: 60),
            width: 240,
            text: text,
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        return page
    }

    func testFindIndexerMatchesTextElementsCaseInsensitively() {
        let first = page(with: "The Inkleaf Notebook")
        let second = Page(template: .lined)

        let matches = FindIndexer.matches(query: "inkleaf", pages: [first, second])

        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.pageID, first.id)
        XCTAssertEqual(matches.first?.rect.width, 240)
    }

    func testFindIndexerIgnoresBlankQuery() {
        let first = page(with: "Inkleaf")
        XCTAssertTrue(FindIndexer.matches(query: "   ", pages: [first]).isEmpty)
    }

    func testIndexBuilderIncludesTextAndOCR() async {
        var page = Page(template: .blank)
        page.elements = [.text(TextElement(
            origin: .zero, width: 200, text: "笔记正文",
            color: ElementColor(Color.black.resolve(in: EnvironmentValues()))
        ))]
        let points = [
            PKStrokePoint(location: CGPoint(x: 10, y: 10), timeOffset: 0, size: CGSize(width: 6, height: 6),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: CGPoint(x: 60, y: 40), timeOffset: 0.1, size: CGSize(width: 6, height: 6),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let drawing = PKDrawing(strokes: [
            PKStroke(ink: PKInk(.pen, color: .black),
                     path: PKStrokePath(controlPoints: points, creationDate: Date()))
        ])
        let document = NotebookDocument(id: UUID(), name: "内容本", pages: [page])

        let index = await NotebookTextIndexStore.build(
            document: document,
            drawings: [page.id: drawing],
            recognize: { _ in "Inkleaf" }
        )

        XCTAssertEqual(index.entries.count, 1)
        XCTAssertTrue(index.entries[0].text.contains("笔记正文"))
        XCTAssertTrue(index.entries[0].text.contains("Inkleaf"), "手写 OCR 结果应进入索引")
        XCTAssertEqual(index.entries[0].pageNumber, 1)
    }

    func testLibrarySearchContentFindsIndexedText() throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        let store = LibraryStore(fileURL: temp.appendingPathComponent("library.json"))
        let model = LibraryModel(store: store)
        let notebook = model.createNotebook(name: "搜索本", cover: .forest, paper: .lined)
        let pageID = UUID()

        NotebookTextIndexStore.save(
            NotebookTextIndex(entries: [
                .init(pageID: pageID, pageNumber: 2, text: "这里写着 Inkleaf 手写内容")
            ]),
            for: notebook.id
        )
        defer { try? NotebookStore(notebookID: notebook.id).delete() }

        let results = model.searchContent(matching: "inkleaf")

        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.hits.first?.pageID, pageID)
        XCTAssertEqual(results.first?.hits.first?.pageNumber, 2)
    }

    func testHandwritingRecognizerReadsRenderedText() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 480, height: 160))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 480, height: 160))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 72, weight: .semibold),
                .foregroundColor: UIColor.black
            ]
            ("Inkleaf" as NSString).draw(at: CGPoint(x: 20, y: 40), withAttributes: attributes)
        }

        let expectation = expectation(description: "Vision 识别")
        var recognized: String?
        HandwritingRecognizer.recognize(in: image) { text in
            recognized = text
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 10)

        let text = try XCTUnwrap(recognized)
        XCTAssertTrue(
            text.lowercased().contains("inkleaf"),
            "应识别出 Inkleaf，实际：\(text)"
        )
    }
}
