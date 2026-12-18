import PencilKit
import SwiftUI
import XCTest
@testable import Inkleaf

final class PencilDoubleTapTests: XCTestCase {
    private let suiteName = "PencilDoubleTapTests.\(UUID())"
    private var defaults: UserDefaults!
    private var tools: DrawingToolState!
    private var settings: AppSettings!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        tools = DrawingToolState(defaults: defaults)
        settings = AppSettings(defaults: defaults)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func tap(_ action: UIPencilPreferredAction) -> PencilDoubleTapAction.Effect {
        settings.pencilDoubleTap.perform(preferredAction: action, on: tools)
    }

    func testSwitchPreviousAlternatesBetweenDistinctPensIncludingWritingFamily() {
        for first in PenKind.allCases {
            for second in PenKind.allCases where second != first {
                tools.select(first)
                tools.select(second)
                for expected in [first, second, first, second] {
                    XCTAssertEqual(tap(.switchPrevious), .toolChanged)
                    XCTAssertEqual(tools.mode, .ink)
                    XCTAssertEqual(tools.kind, expected)
                    if expected.isWritingFamily { XCTAssertEqual(tools.lastSelectedWritingPen, expected) }
                }
            }
        }
    }

    func testSwitchPreviousTracksEachToolAcrossInkEraserLassoAndPDFSelection() {
        tools.select(.marker)
        let modes: [DrawingToolState.Mode] = [
            .ink, .eraser, .lasso, .pdfText, .ink, .text, .image, .shape, .transform,
            .overlay(.laser), .overlay(.tape), .eraser, .pdfText, .lasso, .ink
        ]
        for (first, second) in zip(modes, modes.dropFirst()) {
            tools.select(second)
            for expected in [first, second] {
                XCTAssertEqual(tap(.switchPrevious), .toolChanged)
                XCTAssertEqual(tools.mode, expected)
                XCTAssertEqual(tools.kind, .marker)
            }
        }
    }

    func testSameToolAndAttributeEditsDoNotOverwriteHistory() {
        tools.select(.pen)
        XCTAssertEqual(tap(.switchPrevious), .none)
        tools.select(.ballpoint)
        tools.select(.ballpoint)
        tools.select(.ink)
        tools.update(width: 3.8, for: .ballpoint)
        tools.update(color: .blue, for: .ballpoint)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.kind, .pen)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.kind, .ballpoint)
        XCTAssertEqual(tools.settings(for: .ballpoint).width, 3.8)
        tools.select(.lasso)
        tools.select(.lasso)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .ink)
        XCTAssertEqual(tools.kind, .ballpoint)
        tools.select(.ballpoint)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .lasso)
    }

    func testFavoriteSelectedFromLassoRestoresTheLassoAndNewPen() {
        tools.select(.pencil)
        tools.select(.lasso)
        let favorite = FavoritePen(kind: .brush, width: 4, color: Color.blue.resolve(in: EnvironmentValues()))
        tools.select(favorite)
        tools.select(favorite)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .lasso)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .ink)
        XCTAssertEqual(tools.kind, .brush)
        XCTAssertEqual(tools.settings(for: .brush).width, 4)
        XCTAssertEqual(tools.lastSelectedWritingPen, .brush)
    }

    func testShapeSubtypesRoundTripIncludingAutomaticRecognition() {
        tools.selectShape(.arrow)
        tools.selectShape(.ellipse)
        tools.selectShape(.ellipse)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.shapeKind, .arrow)
        tools.selectAutoShape()
        tools.selectAutoShape()
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertFalse(tools.isAutoShape)
        XCTAssertEqual(tools.shapeKind, .arrow)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertTrue(tools.isAutoShape)
    }

    func testSwitchEraserAndAutoDeselectRestoreTheActualTool() {
        tools.select(.brush)
        for mode in [DrawingToolState.Mode.ink, .lasso, .pdfText, .overlay(.laser)] {
            tools.select(mode)
            XCTAssertEqual(tap(.switchEraser), .toolChanged)
            XCTAssertEqual(tools.mode, .eraser)
            tools.select(.eraser)
            XCTAssertEqual(tap(.switchEraser), .toolChanged)
            XCTAssertEqual(tools.mode, mode)
            XCTAssertEqual(tap(.switchPrevious), .toolChanged)
            XCTAssertEqual(tools.mode, .eraser)
            tools.restoreAfterAutoErase()
            XCTAssertEqual(tools.mode, mode)
            XCTAssertEqual(tools.kind, .brush)
        }
    }

    func testSystemOffAndPalettesPreserveTheLastTwoTools() {
        tools.select(.pencil)
        tools.select(.pdfText)
        XCTAssertEqual(tap(.ignore), .none)
        XCTAssertEqual(tap(.showColorPalette), .showPalette)
        XCTAssertEqual(tap(.showInkAttributes), .showInkAttributes)
        if #available(iOS 17.5, *) {
            XCTAssertEqual(tap(.showContextualPalette), .showToolPalette)
            XCTAssertEqual(tap(.runSystemShortcut), .none)
        }
        XCTAssertEqual(tools.mode, .pdfText)
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .ink)
        XCTAssertEqual(tools.kind, .pencil)
    }

    func testPersistedActionsAndReturningToSystemPreference() {
        tools.select(.lasso)
        for action in PencilDoubleTapAction.allCases {
            settings.pencilDoubleTap = action
            settings = AppSettings(defaults: defaults)
            XCTAssertEqual(settings.pencilDoubleTap, action)
            XCTAssertEqual(tap(.ignore), .none)
            if #available(iOS 17.5, *) { XCTAssertEqual(tap(.runSystemShortcut), .none) }
        }
        XCTAssertEqual(tools.mode, .lasso)
        settings.pencilDoubleTap = .none
        XCTAssertEqual(tap(.switchPrevious), .none)
        settings.pencilDoubleTap = .showPalette
        XCTAssertEqual(tap(.switchPrevious), .showPalette)
        settings.pencilDoubleTap = .toggleLastTool
        XCTAssertEqual(tap(.switchEraser), .toolChanged)
        XCTAssertEqual(tools.mode, .ink)
        settings.pencilDoubleTap = .toggleEraser
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .eraser)
        tools.select(.pdfText)
        tools.select(.lasso)
        settings.pencilDoubleTap = .system
        XCTAssertEqual(tap(.switchPrevious), .toolChanged)
        XCTAssertEqual(tools.mode, .pdfText)
        XCTAssertEqual(tap(.switchEraser), .toolChanged)
        XCTAssertEqual(tools.mode, .eraser)
    }

    @MainActor
    func testOnePencilInteractionSurvivesPagingZoomAndDisabledPageHitTesting() throws {
        let pages = [UUID(), UUID(), UUID()]
        let viewport = CanvasViewport()
        let canvas = CanvasController()
        func content(zoom: CGFloat, selectingText: Bool) -> AnyView {
            AnyView(VStack(spacing: 0) {
                ForEach(pages, id: \.self) { id in
                    DrawingCanvas(
                        pageID: id, initialDrawing: PKDrawing(), drawingLoaded: true,
                        tool: PKInkingTool(.pen, color: .black, width: 3), adjustsSelection: false,
                        viewportZoom: zoom, viewport: viewport, isRoll: false,
                        fingerDrawingEnabled: false, controller: canvas
                    ) { _ in }
                    .allowsHitTesting(!selectingText)
                    .frame(width: 600, height: 300)
                    .reportEditorPageFrame(id)
                }
            })
        }

        let host = EditorViewport<AnyView>.Controller(
            content: content(zoom: 1, selectingText: false), scrollDirection: .vertical
        )
        host.canvasViewport = viewport
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 900))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        host.view.frame = window.bounds
        let scroll = try XCTUnwrap(host.view as? UIScrollView)
        var firstInteraction: UIPencilInteraction?
        var deliveredActions: [UIPencilPreferredAction] = []
        host.onPencilTap = { deliveredActions.append($0) }
        for (index, direction) in [ScrollDirection.vertical, .horizontal, .vertical].enumerated() {
            let selectingText = index == 1
            host.update(
                content: content(zoom: 2, selectingText: selectingText),
                pageID: pages[index], scrollDirection: direction,
                requiresTwoFingerPan: selectingText, fingerDrawingEnabled: false,
                lastPagePaperSize: nil, pageCount: pages.count, currentPageNumber: index + 1,
                restoreRequest: nil, pullToAddEnabled: false, floatingPageNumberEnabled: false,
                onThreeFingerSwipeDown: nil
            )
            host.view.layoutIfNeeded()
            if direction == .vertical { scroll.setZoomScale(2, animated: false) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            let pageViews = pages.compactMap { viewport.page(for: $0) }
            XCTAssertEqual(pageViews.count, pages.count)
            XCTAssertTrue(pageViews.flatMap(\.interactions).compactMap { $0 as? UIPencilInteraction }.isEmpty)
            let interactions = scroll.interactions.compactMap { $0 as? UIPencilInteraction }
            XCTAssertEqual(interactions.count, 1)
            let interaction = try XCTUnwrap(interactions.first)
            XCTAssertTrue(interaction.isEnabled)
            XCTAssertTrue(interaction.delegate === host)
            if #available(iOS 17.5, *) {
                XCTAssertTrue(host.responds(to: #selector(UIPencilInteractionDelegate.pencilInteraction(_:didReceiveTap:))))
                XCTAssertTrue(host.responds(to: #selector(UIPencilInteractionDelegate.pencilInteraction(_:didReceiveSqueeze:))))
            }
            host.pencilInteractionDidTap(interaction)
            XCTAssertEqual(deliveredActions.count, index + 1)
            XCTAssertEqual(deliveredActions.last, UIPencilInteraction.preferredTapAction)
            if let firstInteraction { XCTAssertTrue(firstInteraction === interaction) }
            firstInteraction = interaction
        }
    }
}
