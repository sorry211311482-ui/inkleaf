import XCTest
import SwiftUI
import PencilKit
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
    }

    func testSlotsPersistIndependently() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.penWidthSlots, [2, 5, 9])
        XCTAssertEqual(settings.markerWidthSlots, [12, 20, 32])
        let originalMarkerColors = settings.markerColorSlots
        settings.penWidthSlots[0] = 3.5
        settings.penColorSlots[0] = try XCTUnwrap(RecentInkColor(color: .purple))
        settings.markerWidthSlots[1] = 24
        settings.markerColorSlots[1] = try XCTUnwrap(RecentInkColor(color: .cyan))
        settings.highlighterStraightLine = false
        let loaded = AppSettings(defaults: defaults)
        XCTAssertFalse(loaded.highlighterStraightLine)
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
}
