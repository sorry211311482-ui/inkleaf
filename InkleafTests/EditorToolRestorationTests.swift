import PencilKit
import SwiftUI
import XCTest
@testable import Inkleaf

final class EditorToolRestorationTests: XCTestCase {
    private let suite = "EditorToolRestorationTests.\(UUID())"
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func reopen() -> CanvasController {
        CanvasController(settings: AppSettings(defaults: defaults))
    }

    @MainActor
    func testFreshInstallHasSolidFountainPenAndNoInventedHistory() async throws {
        let controller = reopen()
        XCTAssertEqual(controller.toolState.mode, .ink)
        XCTAssertEqual(controller.toolState.kind, .pen)
        XCTAssertFalse(controller.toolState.selectPreviousTool())
        XCTAssertEqual(controller.selectedWidthSlot, 1)
        XCTAssertEqual(controller.activeStrokeStyle, .solid)
        try await withCanvas(controller) { view in
            let strokes = try await drawStroke(on: view)
            XCTAssertEqual(strokes.count, 1)
            XCTAssertEqual(strokes.first?.ink.inkType, .fountainPen)
        }
    }

    func testRestoresEveryPenIncludingItsSlotsAndParameters() throws {
        for kind in [PenKind.ballpoint, .pen, .brush, .pencil, .marker] {
            let controller = reopen()
            let tools = controller.toolState
            tools.select(kind)
            let width = controller.widthSlots[2]
            tools.update(width: width, for: kind, slot: 2)
            tools.update(color: .purple, for: kind)
            tools.updateParameters(for: kind) { $0.stabilization = 0.7 }

            let restored = reopen()
            let pen = try XCTUnwrap(restored.toolState.tool(on: .white) as? PKInkingTool)
            XCTAssertEqual(restored.toolState.mode, .ink)
            XCTAssertEqual(restored.toolState.kind, kind)
            XCTAssertEqual(pen.inkType, kind.inkType)
            XCTAssertEqual(pen.width, width, accuracy: 0.001)
            XCTAssertEqual(restored.selectedWidthSlot, 2)
            XCTAssertEqual(restored.toolState.penParameters(for: kind).stabilization, 0.7)
            let color = try XCTUnwrap(RecentInkColor(color: restored.toolState.settings(for: kind).color))
            XCTAssertTrue(color.matches(try XCTUnwrap(RecentInkColor(color: .purple))))
        }
    }

    func testRestoresNonInkModesAndShapeSubtypes() {
        let tools = reopen().toolState
        tools.select(.marker)
        for mode in [DrawingToolState.Mode.eraser, .lasso, .transform, .text, .image, .pdfText,
                     .overlay(.laser), .overlay(.tape)] {
            tools.select(mode)
            let restored = reopen().toolState
            XCTAssertEqual(restored.mode, mode)
            XCTAssertEqual(restored.kind, .marker)
        }
        tools.selectShape(.arrow)
        XCTAssertEqual(reopen().toolState.shapeKind, .arrow)
        tools.selectAutoShape()
        let restored = reopen().toolState
        XCTAssertEqual(restored.mode, .shape)
        XCTAssertTrue(restored.isAutoShape)
        XCTAssertTrue(restored.selectPreviousTool())
        XCTAssertFalse(restored.isAutoShape)
        XCTAssertEqual(restored.shapeKind, .arrow)
    }

    func testEraserAndBothPencilHistoriesSurviveReopening() {
        let controller = reopen()
        controller.settings.eraserSize = .large
        controller.settings.eraserMode = .whole
        controller.settings.eraseHighlighterOnly = true
        let tools = controller.toolState
        tools.select(.marker)
        tools.select(.ballpoint)
        tools.select(.pdfText)
        tools.select(.eraser)
        let restored = reopen().toolState
        XCTAssertEqual(restored.eraserWidth, EraserSize.large.width)
        XCTAssertEqual(restored.eraserMode, .whole)
        XCTAssertTrue(restored.eraseHighlighterOnly)
        restored.select(.eraser)
        restored.restoreAfterAutoErase()
        XCTAssertEqual(restored.mode, .pdfText)
        let next = reopen().toolState
        for expected in [DrawingToolState.Mode.eraser, .pdfText] {
            XCTAssertEqual(PencilDoubleTapAction.system.perform(preferredAction: .switchPrevious, on: next),
                           .toolChanged)
            XCTAssertEqual(next.mode, expected)
        }
        next.selectPreviousPen()
        XCTAssertEqual(next.kind, .ballpoint)
        next.selectPreviousPen()
        XCTAssertEqual(next.kind, .marker)
    }

    func testReadOnlyNavigationAndTemporarySelectionLeaveEditingHistoryAlone() {
        let tools = reopen().toolState
        tools.select(.ballpoint)
        tools.select(.lasso)
        tools.toggleReadOnlyMode()
        XCTAssertEqual(tools.mode, .ink)
        tools.select(.pdfText)
        XCTAssertEqual(tools.mode, .pdfText)
        let restored = reopen().toolState
        XCTAssertFalse(restored.isReadOnlyMode)
        XCTAssertEqual(restored.mode, .lasso)
        tools.toggleReadOnlyMode()
        XCTAssertEqual(tools.mode, .lasso)
        XCTAssertTrue(restored.selectPreviousTool())
        XCTAssertEqual(restored.mode, .ink)
        XCTAssertEqual(restored.kind, .ballpoint)
    }

    func testLaunchFixturesResetSelectionOnceAndSettingsOnlyWhenRequested() {
        for flag in ["-resetLibrary", "-seedPerformancePDF", "-seedPerformanceNotebook", "-seedMarginNotes"] {
            let before = reopen()
            before.settings.eraserSize = .large
            before.toolState.select(.brush)
            before.toolState.select(.text)
            AppSettings.prepareForLaunch(arguments: [flag, "3"], defaults: defaults)
            let initial = reopen()
            XCTAssertEqual(initial.toolState.kind, .pen)
            XCTAssertEqual(initial.toolState.mode, .ink)
            XCTAssertFalse(initial.toolState.selectPreviousTool())
            XCTAssertEqual(initial.settings.eraserSize, .large)
            initial.toolState.select(.marker)
            XCTAssertEqual(reopen().toolState.kind, .marker)
        }
        let current = reopen()
        current.settings.penStyleSlots[1] = .dashed
        current.toolState.update(width: 6, for: .pen)
        current.toolState.updateParameters(for: .pen) { $0.tipFlatness = 1 }
        AppSettings.prepareForLaunch(arguments: ["-seedMockAIKey"], defaults: defaults)
        XCTAssertEqual(reopen().toolState.kind, .marker)
        AppSettings.prepareForLaunch(arguments: ["-resetSettings"], defaults: defaults)
        let reset = reopen()
        XCTAssertEqual(reset.toolState.kind, .pen)
        XCTAssertEqual(reset.toolState.mode, .ink)
        XCTAssertEqual(reset.toolState.penParameters(for: .pen), .defaults(for: .pen))
        XCTAssertEqual(reset.selectedWidthSlot, 1)
        XCTAssertEqual(reset.activeStrokeStyle, .solid)
        XCTAssertEqual(reset.settings.eraserSize, .medium)
    }

    func testLegacyWidthsInvalidIndicesAndCustomFavoritesNeverUseAnUnselectedStyle() {
        defaults.set("ballpoint", forKey: "tools.lastSelectedWritingPen")
        defaults.set(["ballpoint": ["r": 0, "g": 0, "b": 0, "a": 1, "w": 1.8]],
                     forKey: "tools.penSettings")
        defaults.set(Data("bad history".utf8), forKey: "tools.history")
        let controller = reopen()
        controller.settings.penStyleSlots = [.dotted, .dashed, .solid]
        let tools = controller.toolState
        XCTAssertEqual(tools.kind, .ballpoint)
        XCTAssertFalse(tools.selectPreviousTool())
        XCTAssertEqual(controller.selectedWidthSlot, 0)
        XCTAssertEqual(controller.activeStrokeStyle, .dotted)
        tools.update(width: 5.2, for: .ballpoint, slot: 99)
        XCTAssertEqual(reopen().selectedWidthSlot, 2)
        tools.select(FavoritePen(kind: .ballpoint, width: 4.7, color: Color.red.resolve(in: EnvironmentValues())))
        let restored = reopen()
        XCTAssertEqual(restored.toolState.settings(for: .ballpoint).width, 4.7)
        XCTAssertNil(restored.selectedWidthSlot)
        XCTAssertEqual(restored.activeStrokeStyle, .solid)
    }

    func testDuplicateSlotsAndOtherPensCannotChangeWritingStyle() {
        let controller = reopen()
        let tools = controller.toolState
        let settings = controller.settings
        settings.penWidthSlots = [3, 3, 4]
        settings.penStyleSlots = [.dashed, .solid, .dotted]
        settings.penColorSlots[3] = settings.penColorSlots[0]
        tools.update(width: 3, for: .pen, slot: 1)
        tools.update(color: settings.penColorSlots[3].color, for: .pen, slot: 3)
        tools.select(.ballpoint)
        tools.update(width: 3, for: .ballpoint, slot: 0)
        for kind in [PenKind.pencil, .marker] {
            tools.select(kind)
            tools.update(width: controller.widthSlots[2], for: kind, slot: 2)
            XCTAssertEqual(controller.activeStrokeStyle, .solid)
        }
        let restored = reopen()
        restored.toolState.select(.ballpoint)
        XCTAssertEqual(restored.selectedWidthSlot, 0)
        XCTAssertEqual(restored.activeStrokeStyle, .dashed)
        restored.toolState.select(.pen)
        XCTAssertEqual(restored.selectedWidthSlot, 1)
        XCTAssertEqual(restored.activeStrokeStyle, .solid)
        let pen = restored.toolState.settings(for: .pen)
        XCTAssertEqual(pen.selectedColorSlot(in: restored.settings.penColorSlots), 3)
    }

    func testReturningToBrushAfterPenRelaunchKeepsItsWiderDashedSlot() {
        let controller = reopen()
        controller.toolState.select(.brush)
        controller.settings.penWidthSlots[2] = 10
        controller.settings.penStyleSlots[2] = .dashed
        controller.toolState.update(width: 10, for: .brush, slot: 2)
        controller.toolState.select(.pen)
        let restored = reopen()
        XCTAssertEqual(restored.widthSlots[2], 8)
        XCTAssertTrue(restored.toolState.selectPreviousTool())
        XCTAssertEqual(restored.toolState.kind, .brush)
        XCTAssertEqual(restored.widthSlots[2], 10)
        XCTAssertEqual(restored.selectedWidthSlot, 2)
        XCTAssertEqual(restored.activeStrokeStyle, .dashed)
    }

    @MainActor
    func testFirstStrokeUsesRestoredSolidSlotWithDashedMiddleSlot() async throws {
        let settings = AppSettings(defaults: defaults)
        let tools = DrawingToolState(defaults: defaults)
        settings.penStyleSlots[1] = .dashed
        tools.update(width: settings.penWidthSlots[0], for: .pen, slot: 0)

        let reloaded = AppSettings(defaults: defaults)
        let controller = CanvasController(settings: reloaded)
        let selected = try XCTUnwrap(controller.selectedWidthSlot)
        XCTAssertEqual(reloaded.penStyleSlots[selected], .solid)
        XCTAssertEqual(controller.activeStrokeStyle, .solid)
        XCTAssertEqual(selected, 0)
        try await withCanvas(controller) { view in
            let strokes = try await drawStroke(on: view)
            XCTAssertEqual(strokes.count, 1)
        }
    }

    @MainActor
    func testDashedFirstStrokeThenDottedAndSolidWithoutReplacingNativeTool() async throws {
        let before = reopen()
        before.toolState.select(.ballpoint)
        before.settings.penStyleSlots[2] = .dashed
        before.toolState.update(width: before.widthSlots[2], for: .ballpoint, slot: 2)

        let controller = reopen()
        XCTAssertEqual(controller.selectedWidthSlot, 2)
        XCTAssertEqual(controller.activeStrokeStyle, .dashed)
        try await withCanvas(controller) { view in
            let dashed = try await drawStroke(on: view)
            XCTAssertGreaterThan(dashed.count, 3)
            controller.settings.penStyleSlots[2] = .dotted
            XCTAssertEqual(controller.activeStrokeStyle, .dotted)
            let dotted = try await drawStroke(on: view)
            XCTAssertGreaterThan(dotted.count, dashed.count)
            controller.settings.penStyleSlots[2] = .solid
            XCTAssertEqual(controller.activeStrokeStyle, .solid)
            let solid = try await drawStroke(on: view)
            XCTAssertEqual(solid.count, 1)
        }
        XCTAssertEqual(reopen().activeStrokeStyle, .solid)
    }

    /// 挂载真正的 UIViewRepresentable，首次落笔之前不再选笔或重设线型。
    @MainActor
    private func withCanvas(_ controller: CanvasController,
                            perform: (PKCanvasView) async throws -> Void) async throws {
        let tools = controller.toolState
        let viewport = CanvasViewport()
        let pageID = UUID()
        let canvas = DrawingCanvas(
            pageID: pageID, initialDrawing: PKDrawing(), drawingLoaded: true,
            tool: tools.tool(on: .white), adjustsSelection: false, viewportZoom: 1,
            viewport: viewport, isRoll: false, fingerDrawingEnabled: true, controller: controller,
            penParameters: tools.penParameters(for: tools.kind),
            onDrawingChanged: { _ in }
        )
        let host = UIHostingController(rootView: canvas)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        host.view.layoutIfNeeded()
        let view = try XCTUnwrap(viewport.canvas(for: pageID))
        let pen = try XCTUnwrap(view.tool as? PKInkingTool)
        XCTAssertEqual(pen.inkType, tools.kind.inkType)
        XCTAssertEqual(pen.width, tools.settings(for: tools.kind).width, accuracy: 0.001)
        try await perform(view)
    }

    /// 模拟 PencilKit 在一次触点回调之间提交一条连续原生笔迹，检查应用后处理后的真实分段。
    @MainActor
    private func drawStroke(on view: PKCanvasView) async throws -> [PKStroke] {
        let coordinator = try XCTUnwrap(view.delegate as? DrawingCanvas.Coordinator)
        let pen = try XCTUnwrap(view.tool as? PKInkingTool)
        let before = view.drawing.strokes
        let points = (0...40).map { i in
            PKStrokePoint(location: CGPoint(x: 20 + i * 6, y: 100), timeOffset: Double(i) * 0.01,
                          size: CGSize(width: pen.width, height: pen.width), opacity: 1, force: 1,
                          azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: pen.ink, path: PKStrokePath(controlPoints: points, creationDate: Date()))
        coordinator.canvasViewDidBeginUsingTool(view)
        view.drawing = PKDrawing(strokes: before + [stroke])
        coordinator.canvasViewDidEndUsingTool(view)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertFalse(coordinator.hasPendingInk)
        return Array(view.drawing.strokes.dropFirst(before.count))
    }
}
