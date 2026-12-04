import XCTest
import PencilKit
@testable import Inkleaf

/// 「只擦除荧光笔」的笔迹过滤单元测试。
final class HighlighterEraserTests: XCTestCase {
    private func stroke(from start: CGPoint, to end: CGPoint, type: PKInk.InkType, color: UIColor) -> PKStroke {
        let points = [
            PKStrokePoint(location: start, timeOffset: 0, size: CGSize(width: 8, height: 8),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2),
            PKStrokePoint(location: end, timeOffset: 0.1, size: CGSize(width: 8, height: 8),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        ]
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        return PKStroke(ink: PKInk(type, color: color), path: path)
    }

    func testOnlyHighlighterStrokeIsRemoved() {
        let marker = stroke(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 100),
                            type: .marker, color: .yellow)
        let pen = stroke(from: CGPoint(x: 200, y: 40), to: CGPoint(x: 200, y: 160),
                         type: .pen, color: .black)
        let drawing = PKDrawing(strokes: [marker, pen])

        let result = HighlighterEraser.remainingStrokes(
            in: drawing,
            at: CGPoint(x: 200, y: 100),
            radius: 12
        )

        XCTAssertEqual(result.count, 1, "只应移除荧光笔笔迹")
        XCTAssertEqual(result.first?.ink.inkType, .pen)
    }

    func testStrokeFarFromPointIsKept() {
        let marker = stroke(from: CGPoint(x: 100, y: 100), to: CGPoint(x: 300, y: 100),
                            type: .marker, color: .yellow)
        let drawing = PKDrawing(strokes: [marker])

        let result = HighlighterEraser.remainingStrokes(
            in: drawing,
            at: CGPoint(x: 600, y: 600),
            radius: 12
        )

        XCTAssertEqual(result.count, 1, "未碰到的荧光笔应保留")
    }
}
