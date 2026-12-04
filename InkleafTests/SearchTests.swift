import XCTest
import SwiftUI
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
