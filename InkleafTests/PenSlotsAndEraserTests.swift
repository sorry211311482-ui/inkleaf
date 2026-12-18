import XCTest
import SwiftUI
import PencilKit
import UIKit.UIGestureRecognizerSubclass
@testable import Inkleaf

final class PenSlotsAndEraserTests: XCTestCase {
    func testLegacyPenSettingsAndInkTypes() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.set(["pen": ["r": 0, "g": 0, "b": 1, "a": 1, "w": 7]],
                     forKey: "tools.penSettings")
        let tools = DrawingToolState(defaults: defaults)
        XCTAssertEqual(tools.settings(for: .pen).width, 7)
        for (kind, ink) in [(PenKind.pen, PKInkingTool.InkType.fountainPen), (.ballpoint, .monoline),
                            (.brush, .watercolor), (.pencil, .pencil), (.marker, .marker)] {
            tools.select(kind)
            let pen = try XCTUnwrap(tools.tool(on: .white) as? PKInkingTool)
            XCTAssertEqual(pen.inkType, ink)
            if kind == .marker { XCTAssertEqual(pen.color.cgColor.alpha, 0.38, accuracy: 0.01) }
        }
        XCTAssertEqual(tools.settings(for: .brush).width, 4.2)
        XCTAssertEqual(PenKind.toolbarCases, [.ballpoint, .pen, .pencil, .marker])
        for kind in PenKind.allCases {
            XCTAssertNotNil(UIImage(systemName: kind.systemImage), "\(kind.rawValue) 必须使用存在的 SF Symbol")
        }
    }

    func testSlotsPersistIndependently() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.penWidthSlots, [1.8, 3.2, 5.2])
        XCTAssertEqual(settings.markerWidthSlots, [10, 16, 22])
        XCTAssertFalse(settings.highlighterStraightLine, "荧光笔默认应关闭自动拉直，保持自由手绘")
        let originalMarkerColors = settings.markerColorSlots
        settings.penWidthSlots[0] = 3.5
        settings.penColorSlots[0] = try XCTUnwrap(RecentInkColor(color: .purple))
        settings.markerWidthSlots[1] = 24
        settings.markerColorSlots[1] = try XCTUnwrap(RecentInkColor(color: .cyan))
        settings.highlighterStraightLine = true
        let loaded = AppSettings(defaults: defaults)
        XCTAssertTrue(loaded.highlighterStraightLine)
        XCTAssertEqual(loaded.penWidthSlots, [3.5, 3.2, 5.2])
        XCTAssertEqual(loaded.markerWidthSlots, [10, 24, 22])
        XCTAssertEqual(loaded.penColorSlots, settings.penColorSlots)
        XCTAssertEqual(loaded.markerColorSlots, settings.markerColorSlots)
        XCTAssertEqual(loaded.markerColorSlots[0], originalMarkerColors[0])
    }

    func testMarkerFitsHorizontalAndDiagonalInEitherDirection() throws {
        for end in [CGPoint(x: 100, y: 8), CGPoint(x: -100, y: 8), CGPoint(x: 100, y: 60)] {
            let points = [CGPoint.zero, CGPoint(x: 48, y: 23), end].enumerated().map { index, point in
                PKStrokePoint(location: point, timeOffset: Double(index), size: CGSize(width: 20, height: 20),
                              opacity: 1, force: 1, azimuth: 0, altitude: 1)
            }
            let stroke = PKStroke(ink: PKInk(.marker, color: .yellow),
                                  path: PKStrokePath(controlPoints: points, creationDate: Date()))
            let line = try XCTUnwrap(HighlighterLine.fitted(stroke))
            for (index, point) in line.path.enumerated() {
                let t = CGFloat(index) / 2
                XCTAssertEqual(point.location.x, end.x * t, accuracy: 0.01)
                XCTAssertEqual(point.location.y, end.y == 8 ? 4 : t * end.y, accuracy: 0.01)
            }
        }
    }

    func testEraseRestoresPreviousToolAndPersistsPreference() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.eraserAutoDeselect)
        settings.eraserAutoDeselect = true
        let tools = DrawingToolState(defaults: defaults)
        for kind in PenKind.allCases {
            tools.select(kind)
            tools.select(.eraser)
            tools.select(.eraser)
            if AppSettings(defaults: defaults).eraserAutoDeselect { tools.restoreAfterAutoErase() }
            XCTAssertEqual(tools.mode, .ink)
            XCTAssertEqual(tools.kind, kind)
        }
        tools.select(.lasso)
        tools.toggleEraser()
        tools.restoreAfterAutoErase()
        XCTAssertEqual(tools.mode, .lasso)
    }

    @MainActor
    func testEraserUsesOnePageCursorAcrossHoverContactAndToolChanges() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        let tools = DrawingToolState(defaults: defaults)
        XCTAssertEqual(settings.eraserSize, .medium)
        XCTAssertEqual(tools.eraserWidth, 36)

        let viewport = UIView(frame: CGRect(x: 0, y: 0, width: 700, height: 700))
        let page = DrawingCanvas.PageDrawingView(frame: CGRect(x: 50, y: 50, width: 280, height: 250))
        page.applyInitialDrawing(PKDrawing())
        viewport.addSubview(page)
        let cursor = try XCTUnwrap(page.subviews.first { $0.accessibilityIdentifier == "canvas.eraserCursor" })
        let coordinator = DrawingCanvas.Coordinator(controller: CanvasController()) { _ in }
        coordinator.page = page
        let center = CGPoint(x: 100, y: 120)
        let hover = HoverGestureStub()
        let contact = EraseGestureStub()
        hover.point = center
        contact.point = center
        let presets: [(EraserSize, CGFloat, CGFloat)] = [(.small, 16, 0.75), (.medium, 36, 1), (.large, 72, 2.5)]

        func assertCursor(_ visible: Bool, width: CGFloat, zoom: CGFloat,
                          file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(page.subviews.filter { $0 !== page.canvas }, [cursor], file: file, line: line)
            XCTAssertEqual(!cursor.isHidden, visible, file: file, line: line)
            guard visible else { return }
            XCTAssertEqual(cursor.bounds.size, CGSize(width: width, height: width), file: file, line: line)
            XCTAssertEqual(cursor.layer.cornerRadius, width / 2, file: file, line: line)
            XCTAssertEqual(cursor.convert(cursor.bounds, to: viewport).width, width * zoom, accuracy: 0.001,
                           file: file, line: line)
        }

        for (size, width, zoom) in presets {
            settings.eraserSize = size
            tools.eraserWidth = AppSettings(defaults: defaults).eraserSize.width
            XCTAssertEqual(tools.eraserWidth, width)
            page.transform = CGAffineTransform(scaleX: zoom, y: zoom)
            // Inner backing scale is independent of the visible viewport scale.
            page.canvas.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
            for (mode, markerOnly) in [(EraserMode.partial, false), (.whole, false), (.partial, true)] {
                tools.select(.eraser)
                tools.eraserMode = mode
                tools.eraseHighlighterOnly = markerOnly
                coordinator.configureTool(tools.tool(on: .white), highlightEraserActive: markerOnly,
                                          eraserWidth: tools.eraserWidth)
                XCTAssertTrue(page.canvas.tool is PKLassoTool)
                XCTAssertFalse(page.canvas.isUserInteractionEnabled)
                XCTAssertFalse(page.canvas.drawingGestureRecognizer.isEnabled)
                XCTAssertTrue(coordinator.eraseGesture.isEnabled)
                assertCursor(false, width: width, zoom: zoom)

                hover.state = .began
                coordinator.handleHover(hover)
                assertCursor(true, width: width, zoom: zoom)
                XCTAssertEqual(cursor.center, center)

                contact.state = .began
                coordinator.handleErase(contact)
                hover.state = .ended
                coordinator.handleHover(hover) // A pending hover exit must not hide the drag cursor.
                assertCursor(true, width: width, zoom: zoom)

                contact.state = .changed
                contact.point = CGPoint(x: center.x + 25, y: center.y)
                coordinator.handleErase(contact)
                hover.state = .changed
                coordinator.handleHover(hover) // A stale hover update must not move the drag cursor.
                assertCursor(true, width: width, zoom: zoom)
                XCTAssertEqual(cursor.center, contact.point)

                contact.state = .ended
                coordinator.handleErase(contact)
                assertCursor(false, width: width, zoom: zoom)
                coordinator.handleHover(hover) // A continued .changed must not resurrect a finished hover.
                assertCursor(false, width: width, zoom: zoom)
                hover.state = .began
                coordinator.handleHover(hover)
                assertCursor(true, width: width, zoom: zoom)
                hover.state = .cancelled
                coordinator.handleHover(hover)
                assertCursor(false, width: width, zoom: zoom)

                hover.state = .began
                coordinator.handleHover(hover)
                hover.point = CGPoint(x: -1, y: center.y)
                hover.state = .changed
                coordinator.handleHover(hover)
                assertCursor(false, width: width, zoom: zoom)
                hover.point = center
                coordinator.handleHover(hover)
                assertCursor(true, width: width, zoom: zoom)

                contact.state = .began
                coordinator.handleErase(contact)
                contact.state = .cancelled
                coordinator.handleErase(contact)
                assertCursor(false, width: width, zoom: zoom)

                hover.state = .began
                coordinator.handleHover(hover)
                tools.select(.pen)
                coordinator.configureTool(tools.tool(on: .white), highlightEraserActive: false,
                                          eraserWidth: tools.eraserWidth)
                assertCursor(false, width: width, zoom: zoom)
                coordinator.handleHover(hover)
                assertCursor(false, width: width, zoom: zoom)
                XCTAssertTrue(page.canvas.isUserInteractionEnabled)
                XCTAssertTrue(page.canvas.drawingGestureRecognizer.isEnabled)
                XCTAssertFalse(coordinator.eraseGesture.isEnabled)
            }
        }
        XCTAssertEqual(try XCTUnwrap(cursor.backgroundColor?.cgColor.alpha), 0.18, accuracy: 0.001)
        XCTAssertEqual(cursor.layer.borderWidth, 1.25)
    }

    @MainActor
    func testPartialEraserCutsAtTheDisplayedRadiusForEveryPreset() throws {
        let original = PKDrawing(strokes: [eraserTestStroke(throughY: 100)])
        let center = CGPoint(x: 100, y: 100)
        for size in EraserSize.allCases {
            let width = size.width
            let eraser = PageEraser(mode: .partial, width: width)
            let updated = try XCTUnwrap(eraser.apply(to: original, from: center, to: center), "\(size)")
            XCTAssertEqual(updated.strokes.count, 2)
            for side in [-1.0, 1.0] {
                let inside = CGPoint(x: center.x + side * (width / 2 - 2), y: center.y)
                let outside = CGPoint(x: center.x + side * (width / 2 + 2), y: center.y)
                XCTAssertGreaterThan(try inkAlpha(at: inside, in: original), 0)
                XCTAssertEqual(try inkAlpha(at: inside, in: updated), 0, "Inside \(width) pt footprint")
                XCTAssertGreaterThan(try inkAlpha(at: outside, in: updated), 0, "Outside \(width) pt footprint")
            }
        }
    }

    @MainActor
    func testEraserUsesTheSameSweptRadiusForWholeAndMarkerOnlyModes() throws {
        let pen = eraserTestStroke(throughY: 100)
        let marker = eraserTestStroke(throughY: 104, ink: .marker)
        let untouched = eraserTestStroke(throughY: 145)
        let original = PKDrawing(strokes: [pen, marker, untouched])
        let from = CGPoint(x: 100, y: 65)
        let to = CGPoint(x: 100, y: 120)
        let whole = PageEraser(mode: .whole, width: 36)
        let highlighter = PageEraser(mode: .highlighterOnly, width: 36)
        let wholeResult = try XCTUnwrap(whole.apply(to: original, from: from, to: to))
        let highlighterResult = try XCTUnwrap(highlighter.apply(to: original, from: from, to: to))
        XCTAssertEqual(wholeResult.strokes.map(\.renderBounds), [untouched.renderBounds])
        XCTAssertEqual(highlighterResult.strokes.map(\.renderBounds), [pen.renderBounds, untouched.renderBounds])
        XCTAssertNil(whole.apply(to: original, from: from, to: from))
    }

    @MainActor
    func testEraserLeavesInkOutsideTheCircleAndUndoesAnEntireDrag() throws {
        let corner = eraserTestStroke(throughY: 116, transform: CGAffineTransform(translationX: 96, y: 0))
        let center = CGPoint(x: 100, y: 100)
        let untouched = PKDrawing(strokes: [corner])
        let whole = PageEraser(mode: .whole, width: 36)
        XCTAssertTrue(corner.renderBounds.intersects(CGRect(x: 82, y: 82, width: 36, height: 36)))
        XCTAssertNil(whole.apply(to: untouched, from: center, to: center))

        let page = DrawingCanvas.PageDrawingView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        var commits: [Int] = []
        let coordinator = DrawingCanvas.Coordinator(controller: CanvasController()) {
            commits.append($0.strokes.count)
        }
        coordinator.page = page
        page.canvas.delegate = coordinator
        let original = PKDrawing(strokes: [eraserTestStroke(throughY: 75), eraserTestStroke(throughY: 140)])
        page.applyInitialDrawing(original)
        coordinator.configureTool(PKEraserTool(.vector), highlightEraserActive: false, eraserWidth: 36)

        let undo = try XCTUnwrap(page.canvas.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        let contact = EraseGestureStub()
        contact.state = .began
        contact.point = CGPoint(x: 100, y: 75)
        coordinator.handleErase(contact)
        contact.state = .changed
        contact.point = CGPoint(x: 100, y: 130)
        coordinator.handleErase(contact)
        XCTAssertTrue(page.canvas.drawing.strokes.isEmpty)
        XCTAssertEqual(commits, [], "Render immediately without persisting partial drag frames")
        contact.state = .ended
        coordinator.handleErase(contact)
        undo.endUndoGrouping()
        XCTAssertTrue(page.canvas.drawing.strokes.isEmpty)
        XCTAssertEqual(commits, [0])

        undo.undo()
        XCTAssertEqual(page.canvas.drawing.strokes.map(\.renderBounds), original.strokes.map(\.renderBounds))
        XCTAssertFalse(undo.canUndo)
        undo.redo()
        XCTAssertTrue(page.canvas.drawing.strokes.isEmpty)
    }

    @MainActor
    func testPartialCutUsesPageCoordinatesForTransformedStrokes() throws {
        let stroke = eraserTestStroke(throughY: 0, transform: CGAffineTransform(translationX: 0, y: 100))
        let center = CGPoint(x: 100, y: 100)
        let eraser = PageEraser(mode: .partial, width: 36)
        let updated = try XCTUnwrap(eraser.apply(to: PKDrawing(strokes: [stroke]), from: center, to: center))
        XCTAssertEqual(updated.strokes.count, 2)
        XCTAssertEqual(try inkAlpha(at: CGPoint(x: 116, y: 100), in: updated), 0)
        XCTAssertGreaterThan(try inkAlpha(at: CGPoint(x: 120, y: 100), in: updated), 0)
    }

    @MainActor
    func testLoadingCanvasSuppressesInitialChangeAndAppliesDrawingOnlyOnce() {
        let page = DrawingCanvas.PageDrawingView()
        var committedDrawings: [PKDrawing] = []
        let coordinator = DrawingCanvas.Coordinator(controller: CanvasController()) {
            committedDrawings.append($0)
        }
        coordinator.page = page
        page.canvas.delegate = coordinator
        let pen = PKInkingTool(.monoline, color: .black, width: 3)
        coordinator.configureTool(pen, highlightEraserActive: false, eraserWidth: 36)
        XCTAssertFalse(page.isUserInteractionEnabled)
        XCTAssertFalse(page.canvas.drawingGestureRecognizer.isEnabled)

        let original = PKDrawing(strokes: [eraserTestStroke(throughY: 100)])
        page.applyInitialDrawing(original)
        coordinator.configureTool(pen, highlightEraserActive: false, eraserWidth: 36)
        XCTAssertTrue(page.isUserInteractionEnabled)
        XCTAssertTrue(page.canvas.drawingGestureRecognizer.isEnabled)
        XCTAssertEqual(page.canvas.drawing, original)
        XCTAssertTrue(committedDrawings.isEmpty)

        page.canvas.drawing = PKDrawing()
        page.applyInitialDrawing(original)
        XCTAssertEqual(committedDrawings.count, 1)
        XCTAssertTrue(page.canvas.drawing.strokes.isEmpty)
    }

    @MainActor
    func testDashReplacementLeavesNativeStrokeWhenNextContactBegins() async {
        let page = DrawingCanvas.PageDrawingView()
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = CanvasController(settings: AppSettings(defaults: defaults))
        controller.toolState.select(.ballpoint)
        controller.settings.penStyleSlots[1] = .dashed
        let coordinator = DrawingCanvas.Coordinator(controller: controller) { _ in }
        let previous = eraserTestStroke(throughY: 50)
        let first = eraserTestStroke(throughY: 100)
        let firstDrawing = PKDrawing(strokes: [previous, first])
        page.applyInitialDrawing(PKDrawing(strokes: [previous]))
        coordinator.page = page
        page.canvas.delegate = coordinator
        coordinator.configureTool(controller.toolState.tool(on: .white),
                                  highlightEraserActive: false, eraserWidth: 36)

        coordinator.canvasViewDidBeginUsingTool(page.canvas)
        page.canvas.drawing = firstDrawing
        coordinator.canvasViewDidEndUsingTool(page.canvas)
        XCTAssertTrue(coordinator.hasPendingInk)
        coordinator.canvasViewDidBeginUsingTool(page.canvas)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertEqual(page.canvas.drawing, firstDrawing)

        let second = eraserTestStroke(throughY: 130)
        coordinator.canvasViewDidEndUsingTool(page.canvas)
        XCTAssertTrue(coordinator.hasPendingInk, "Lift can precede PencilKit's final drawing update")
        page.canvas.drawing = PKDrawing(strokes: [previous, first, second])
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        XCTAssertFalse(coordinator.hasPendingInk)
        XCTAssertGreaterThan(page.canvas.drawing.strokes.count, 3)
        XCTAssertEqual(page.canvas.drawing.strokes.prefix(2).map(\.randomSeed), firstDrawing.strokes.map(\.randomSeed))

        coordinator.canvasViewDidBeginUsingTool(page.canvas)
        coordinator.canvasViewDidEndUsingTool(page.canvas)
        coordinator.touchObserver.onContact?()
        XCTAssertTrue(coordinator.hasPendingInk)
        let deadline = ContinuousClock.now + .seconds(1)
        while coordinator.hasPendingInk, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(coordinator.hasPendingInk, "A cancelled stroke cannot leave history disabled")
    }

    @MainActor
    func testGeometryFitsFrameBudgetOnDensePage() throws {
        let strokes = (0..<1000).map {
            eraserTestStroke(throughY: CGFloat($0 * 6), ink: $0.isMultiple(of: 2) ? .monoline : .marker)
        }
        let drawing = PKDrawing(strokes: strokes)
        let clock = ContinuousClock()
        for mode: PageEraser.Mode in [.partial, .whole, .highlighterOnly] {
            let eraser = PageEraser(mode: mode, width: 16)
            var drag = PageEraser.Drag(drawing)
            var measurements: [Duration] = []
            for frame in 1...80 {
                let start = CGPoint(x: 100, y: frame * 6)
                let end = CGPoint(x: 100, y: (frame + 1) * 6)
                let before = clock.now
                _ = drag.apply(eraser, from: start, to: end)
                measurements.append(before.duration(to: clock.now))
            }
            let p95 = measurements.sorted()[75]
            print("PageEraser 1000 strokes, \(mode), p95 \(p95)")
            XCTAssertLessThan(p95, .milliseconds(4), "95th-percentile geometry time: \(mode)")
        }
    }

    private func eraserTestStroke(throughY y: CGFloat, ink: PKInk.InkType = .monoline,
                                  transform: CGAffineTransform = .identity) -> PKStroke {
        let points = [20.0, 90.0, 160.0, 230.0].enumerated().map { index, x in
            PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(index) * 0.01,
                          size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(ink, color: .black),
                        path: PKStrokePath(controlPoints: points, creationDate: Date()), transform: transform)
    }

    private func inkAlpha(at point: CGPoint, in drawing: PKDrawing) throws -> UInt8 {
        guard !drawing.strokes.isEmpty else { return 0 }
        let rect = CGRect(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1)
        let image = try XCTUnwrap(drawing.literalImage(from: rect, scale: 1).cgImage)
        var rgba = [UInt8](repeating: 0, count: 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue
                                                    | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        }
        return rgba[3]
    }

    private final class HoverGestureStub: UIHoverGestureRecognizer {
        var point: CGPoint = .zero
        private var stubState: UIGestureRecognizer.State = .possible

        override var state: UIGestureRecognizer.State {
            get { stubState }
            set { stubState = newValue }
        }

        override func location(in view: UIView?) -> CGPoint { point }
    }

    private final class EraseGestureStub: UILongPressGestureRecognizer {
        var point: CGPoint = .zero
        private var stubState: UIGestureRecognizer.State = .possible

        override var state: UIGestureRecognizer.State {
            get { stubState }
            set { stubState = newValue }
        }

        override func location(in view: UIView?) -> CGPoint { point }
    }

    func testFavoritePenMatchesColorSpaceRoundTripDriftWithinTolerance() {
        let environment = EnvironmentValues()
        let sRGB = Color(.sRGB, red: 0.4, green: 0.5, blue: 0.6, opacity: 0.8).resolve(in: environment)
        let pen = FavoritePen(kind: .pen, width: 4, color: sRGB)
        let linear = Color(.sRGBLinear, red: Double(sRGB.linearRed) + 0.00001,
                           green: Double(sRGB.linearGreen) - 0.00001,
                           blue: Double(sRGB.linearBlue) + 0.00001,
                           opacity: Double(sRGB.opacity) - 0.00001).resolve(in: environment)

        XCTAssertTrue(pen.hasSameSettings(as: FavoritePen(kind: .pen, width: 4.009, color: linear)))
        XCTAssertFalse(pen.hasSameSettings(as: FavoritePen(kind: .pen, width: 4.011, color: linear)))
        XCTAssertFalse(pen.hasSameSettings(as: FavoritePen(kind: .pencil, width: 4, color: linear)))

        let rgba = [sRGB.linearRed, sRGB.linearGreen, sRGB.linearBlue, sRGB.opacity].map(Double.init)
        for component in rgba.indices {
            for delta in [0.004, 0.006] {
                var shifted = rgba
                shifted[component] -= delta
                let color = Color(.sRGBLinear, red: shifted[0], green: shifted[1], blue: shifted[2],
                                  opacity: shifted[3]).resolve(in: environment)
                let matching = pen.hasSameSettings(as: FavoritePen(kind: .pen, width: 4, color: color))
                XCTAssertEqual(matching, delta <= 0.005, "RGBA component \(component), difference \(delta)")
            }
        }
    }

    func testToggleFavoritePenAddsAndRemovesMatchingSettingsAcrossReloads() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        let color = Color(.sRGBLinear, red: 0.1, green: 0.2, blue: 0.3).resolve(in: EnvironmentValues())
        let favorite = FavoritePen(kind: .pen, width: 4, color: color)
        let query = FavoritePen(kind: .pen, width: 4.005, color: favorite.color.resolve(in: EnvironmentValues()))
        let distinct = FavoritePen(kind: .pen, width: 6, color: color)
        XCTAssertNotEqual(favorite.id, query.id)
        XCTAssertFalse(settings.isFavoritePen(query))
        XCTAssertNil(settings.matchingFavoritePen(for: query))

        XCTAssertTrue(settings.toggleFavoritePen(favorite))
        XCTAssertTrue(settings.toggleFavoritePen(distinct))
        XCTAssertTrue(settings.isFavoritePen(query))
        settings.addFavoritePen(query)
        XCTAssertEqual(settings.favoritePens.map(\.id), [favorite.id, distinct.id])

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.matchingFavoritePen(for: query)?.id, favorite.id)
        XCTAssertFalse(reloaded.toggleFavoritePen(query))
        XCTAssertFalse(reloaded.isFavoritePen(favorite))
        XCTAssertNil(reloaded.matchingFavoritePen(for: query))
        let afterRemoval = AppSettings(defaults: defaults)
        XCTAssertFalse(afterRemoval.isFavoritePen(query))
        XCTAssertEqual(afterRemoval.favoritePens.map(\.id), [distinct.id])
    }

    func testBlackInkStaysBlackInDarkModeLiteralImage() throws {
        let points = (0...20).map { i in
            PKStrokePoint(location: CGPoint(x: 10 + i * 3, y: 20), timeOffset: Double(i) * 0.01,
                          size: CGSize(width: 8, height: 8), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black),
                              path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let drawing = PKDrawing(strokes: [stroke])

        var darkTraitImage = UIImage()
        UITraitCollection(userInterfaceStyle: .dark).performAsCurrent {
            darkTraitImage = drawing.literalImage(from: CGRect(x: 0, y: 0, width: 80, height: 40), scale: 1)
        }
        let cg = try XCTUnwrap(darkTraitImage.cgImage)
        var rgba = [UInt8](repeating: 0, count: 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &rgba, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        ctx.draw(cg, in: CGRect(x: -40, y: -20, width: 80, height: 40))
        XCTAssertLessThan(rgba[0], 60, "深色模式下白底合成黑色笔迹必须保持深黑而非被反相成白色，实际 RGB=\(rgba)")
    }

    func testHoldToStraightenAndDashedDottedStrokeSlicing() throws {
        // 1. 略带手抖的横向手绘轨迹应识别为可停留拉直候选，并吸附水平终点
        let wavyLine = [
            CGPoint(x: 20, y: 100),
            CGPoint(x: 60, y: 105),
            CGPoint(x: 110, y: 97),
            CGPoint(x: 160, y: 103)
        ]
        XCTAssertTrue(StraightInkStroke.isLinearCandidate(wavyLine))
        let snapped = StraightInkStroke.snappedEndpoint(from: wavyLine.first!, to: wavyLine.last!)
        XCTAssertEqual(snapped.y, 100, accuracy: 0.01, "小于 5.5° 倾角应自动水平对齐")

        let controlPts = wavyLine.enumerated().map { idx, pt in
            PKStrokePoint(location: pt, timeOffset: Double(idx) * 0.05,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 0.8, azimuth: 0, altitude: .pi / 2)
        }
        let rawStroke = PKStroke(ink: PKInk(.monoline, color: .red),
                                 path: PKStrokePath(controlPoints: controlPts, creationDate: Date()))
        let straightened = try XCTUnwrap(StraightInkStroke.fitted(rawStroke, start: wavyLine.first!, end: snapped))
        for pt in straightened.path {
            XCTAssertEqual(pt.location.y, 100, accuracy: 0.05, "拉直后所有采样点均应位于同一水平线上")
        }

        // 2. 圆珠笔「虚线 / 点线」切分与槽位持久化
        let dashedSegments = DashedInkStroke.sliced(straightened, style: .dashed, width: 3)
        let dottedSegments = DashedInkStroke.sliced(straightened, style: .dotted, width: 3)
        XCTAssertGreaterThan(dashedSegments.count, 3, "虚线模式应将长笔画切分为多段均匀短划")
        XCTAssertGreaterThan(dottedSegments.count, dashedSegments.count, "点线模式段数应密于虚线")

        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.penStyleSlots, [.solid, .solid, .solid])
        settings.penStyleSlots[1] = .dashed
        XCTAssertEqual(AppSettings(defaults: defaults).penStyleSlots, [.solid, .dashed, .solid])
    }
}
