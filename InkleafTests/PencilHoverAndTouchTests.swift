import XCTest
import PencilKit
import UIKit
@testable import Inkleaf

final class PencilHoverAndTouchTests: XCTestCase {
    func testPensAndLassoNeverShowHoverPreview() {
        for kind in PenKind.allCases {
            let pen = PKInkingTool(kind.inkType, color: .black)
            assertHoverPolicy(for: pen, label: kind.rawValue, showsIdleHover: false)
        }
        assertHoverPolicy(for: PKLassoTool(), label: "lasso", showsIdleHover: false)
    }

    func testNativeErasersShowPreviewOnlyDuringIdleHover() {
        assertHoverPolicy(for: PKEraserTool(.bitmap), label: "bitmap eraser", showsIdleHover: true)
        assertHoverPolicy(for: PKEraserTool(.vector), label: "vector eraser", showsIdleHover: true)
    }

    func testHighlighterEraserShowsPreviewOnlyDuringIdleHover() {
        // The custom eraser uses PKLassoTool as its PencilKit placeholder.
        assertHoverPolicy(for: PKLassoTool(), label: "highlighter eraser",
                          highlightEraserActive: true, showsIdleHover: true)
    }

    private func assertHoverPolicy(
        for tool: any PKTool,
        label: String,
        highlightEraserActive: Bool = false,
        showsIdleHover: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let isEraser = PencilHoverPreviewPolicy.isEraserTool(tool, highlightEraserActive: highlightEraserActive)
        let activeHover: [UIGestureRecognizer.State] = [.began, .changed]
        let inactiveHover: [UIGestureRecognizer.State] = [.possible, .ended, .cancelled, .failed]
        let contactStates: [(isUsingTool: Bool, isDrawingGestureActive: Bool)] = [
            (true, false), (false, true), (true, true)
        ]

        for state in activeHover + inactiveHover {
            XCTAssertEqual(
                PencilHoverPreviewPolicy.shouldShow(
                    isEraserTool: isEraser, isUsingTool: false, isDrawingGestureActive: false, hoverState: state
                ),
                showsIdleHover && activeHover.contains(state),
                "\(label), hover state \(state.rawValue), before contact or after lift",
                file: file, line: line
            )
            for contact in contactStates {
                XCTAssertFalse(
                    PencilHoverPreviewPolicy.shouldShow(
                        isEraserTool: isEraser, isUsingTool: contact.isUsingTool,
                        isDrawingGestureActive: contact.isDrawingGestureActive, hoverState: state
                    ),
                    "\(label), hover state \(state.rawValue), contact \(contact)",
                    file: file, line: line
                )
            }
        }
    }
}
