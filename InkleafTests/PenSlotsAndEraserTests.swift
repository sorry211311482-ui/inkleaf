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
        XCTAssertEqual(tools.settings(for: .brush).width, 6)
        XCTAssertEqual(PenKind.toolbarCases, [.ballpoint, .pen, .pencil, .marker])
        for kind in PenKind.allCases {
            XCTAssertNotNil(UIImage(systemName: kind.systemImage), "\(kind.rawValue) 必须使用存在的 SF Symbol")
        }
    }

    func testSlotsPersistIndependently() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.penWidthSlots, [2, 5, 9])
        XCTAssertEqual(settings.markerWidthSlots, [12, 20, 32])
        XCTAssertFalse(settings.highlighterStraightLine, "荧光笔默认应关闭自动拉直，保持自由手绘")
        let originalMarkerColors = settings.markerColorSlots
        settings.penWidthSlots[0] = 3.5
        settings.penColorSlots[0] = try XCTUnwrap(RecentInkColor(color: .purple))
        settings.markerWidthSlots[1] = 24
        settings.markerColorSlots[1] = try XCTUnwrap(RecentInkColor(color: .cyan))
        settings.highlighterStraightLine = true
        let loaded = AppSettings(defaults: defaults)
        XCTAssertTrue(loaded.highlighterStraightLine)
        XCTAssertEqual(loaded.penWidthSlots, [3.5, 5, 9])
        XCTAssertEqual(loaded.markerWidthSlots, [12, 24, 32])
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
    func testEraserPresetWidthsBindToNativeToolAndCursors() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        let tools = DrawingToolState(defaults: defaults)
        XCTAssertEqual(settings.eraserSize, .medium)
        XCTAssertEqual(tools.eraserWidth, 36)
        tools.select(.eraser)

        let page = DrawingCanvas.PageDrawingView()
        let cursor = try XCTUnwrap(page.subviews.first { $0.accessibilityIdentifier == "canvas.eraserCursor" })
        let coordinator = DrawingCanvas.Coordinator(controller: CanvasController(), onPencilChanged: nil) { _ in }
        coordinator.page = page
        let center = CGPoint(x: 100, y: 120)
        let hover = HoverGestureStub()
        hover.point = center
        let presets: [(EraserSize, CGFloat)] = [(.small, 16), (.medium, 36), (.large, 72)]
        for (size, width) in presets {
            settings.eraserSize = size
            tools.eraserWidth = AppSettings(defaults: defaults).eraserSize.width
            XCTAssertEqual(tools.eraserWidth, width)

            for (mode, type) in [(EraserMode.partial, PKEraserTool.EraserType.fixedWidthBitmap), (.whole, .vector)] {
                tools.eraserMode = mode
                let nativeTool = try XCTUnwrap(tools.tool(on: .white) as? PKEraserTool)
                XCTAssertEqual(nativeTool.eraserType, type)
                // PencilKit clamps bitmap widths and ignores width for the vector tool.
                let range = type.validWidthRange
                let supportedWidth = min(max(width, range.lowerBound), range.upperBound)
                XCTAssertEqual(nativeTool.width, supportedWidth, accuracy: 0.001, "Requested \(width) pt for \(mode)")
            }

            page.showCursor(at: center, width: tools.eraserWidth)
            XCTAssertEqual(cursor.bounds.size, CGSize(width: width, height: width))
            XCTAssertEqual(cursor.layer.cornerRadius, width / 2)
            XCTAssertEqual(cursor.center, center)
            XCTAssertFalse(cursor.isHidden)

            page.canvas.tool = tools.tool(on: .white)
            XCTAssertTrue(page.canvas.tool is PKEraserTool)
            coordinator.hoverPreviewWidth = tools.eraserWidth
            coordinator.handleHover(hover)
            let preview = try XCTUnwrap(page.subviews.first { $0 !== page.canvas && $0 !== cursor })
            XCTAssertEqual(preview.bounds.size, CGSize(width: width, height: width))
            XCTAssertEqual(preview.layer.cornerRadius, width / 2)
            XCTAssertEqual(preview.center, center)
            XCTAssertEqual(try XCTUnwrap(preview.backgroundColor?.cgColor.alpha), 0.18, accuracy: 0.001)
            XCTAssertEqual(preview.layer.borderWidth, 1.25)
            XCTAssertFalse(preview.isHidden)
            XCTAssertTrue(cursor.isHidden)
        }
        XCTAssertEqual(try XCTUnwrap(cursor.backgroundColor?.cgColor.alpha), 0.18, accuracy: 0.001)
        XCTAssertEqual(cursor.layer.borderWidth, 1.25)
    }

    private final class HoverGestureStub: UIHoverGestureRecognizer {
        var point: CGPoint = .zero

        override var state: UIGestureRecognizer.State {
            get { .began }
            set { }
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
