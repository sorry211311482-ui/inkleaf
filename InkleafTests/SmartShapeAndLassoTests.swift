import PencilKit
import SwiftUI
import XCTest
@testable import Inkleaf

final class SmartShapeAndLassoTests: XCTestCase {
    private let color = ElementColor(Color.blue.resolve(in: EnvironmentValues()))

    func testSmartFitAndAutomaticFill() throws {
        let tools = DrawingToolState()
        tools.selectShape(.arrow)
        tools.selectAutoShape()
        XCTAssertEqual(tools.mode, .shape)
        XCTAssertTrue(tools.isAutoShape)

        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        XCTAssertFalse(settings.shapeAutoFill)
        settings.shapeAutoFill = true
        XCTAssertTrue(AppSettings(defaults: defaults).shapeAutoFill)

        let line = [CGPoint.zero, CGPoint(x: 31, y: 12), CGPoint(x: 70, y: 25)]
        let rect = [CGPoint.zero, CGPoint(x: 85, y: 2), CGPoint(x: 84, y: 60),
                    CGPoint(x: 1, y: 62), CGPoint(x: 0, y: 1)]
        let triangle = [CGPoint(x: 42, y: 1), CGPoint(x: 86, y: 59), CGPoint(x: 1, y: 61), CGPoint(x: 42, y: 0)]
        let ellipse = (0...64).map { i in
            let angle = Double(i) * .pi / 32
            return CGPoint(x: 51 * cos(angle) + sin(angle * 3), y: 35 * sin(angle))
        }
        for (kind, trace) in [(ShapeKind.line, line), (.rectangle, rect), (.ellipse, ellipse), (.triangle, triangle)] {
            var shape = try XCTUnwrap(ShapeFitter.fit(trace, stroke: color, lineWidth: 3))
            XCTAssertEqual(shape.kind, kind)
            shape.applyAutoFill(settings.shapeAutoFill)
            if kind.isClosed {
                let fill = try XCTUnwrap(shape.fill).color.resolve(in: EnvironmentValues())
                XCTAssertEqual(fill.opacity, 0.18, accuracy: 0.001)
                XCTAssertEqual(fill.linearBlue, 1, accuracy: 0.001)
            } else { XCTAssertNil(shape.fill) }
        }
    }

    func testUpdatedEndpointPersistsAndUndoes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directory: directory)
        let notebook = Notebook(name: "形状", cover: .forest, paper: .lined)
        let model = EditorModel(notebook: notebook, store: store)
        let page = try XCTUnwrap(model.currentPageID)
        let original = ShapeElement(kind: .line, start: .zero, end: CGPoint(x: 70, y: 20), stroke: color, lineWidth: 3)
        model.addElement(.shape(original), to: page, undoManager: nil)
        var adjusted = original
        adjusted.end = CGPoint(x: 90, y: 30)
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        model.updateElement(.shape(adjusted), on: page, undoManager: undo)
        undo.endUndoGrouping()
        model.saveNow()
        XCTAssertEqual(EditorModel(notebook: notebook, store: store).pages.first?.elements, [.shape(adjusted)])
        undo.undo()
        XCTAssertEqual(model.pages.first?.elements, [.shape(original)])
    }

    func testImageFilterLeavesOnlyInk() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let image = PageElement.image(ImageElement(assetID: UUID(), frame: CGRect(x: 5, y: 5, width: 65, height: 65)))
        let loop = Path(CGRect(x: 0, y: 0, width: 100, height: 100))
        let points = (10...60).map { x in
            PKStrokePoint(location: CGPoint(x: x, y: 30), timeOffset: Double(x) / 100,
                          size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .blue), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        func selection() -> PageLassoSelection? {
            .enclosed(on: UUID(), by: loop, elements: [image], drawing: PKDrawing(strokes: [stroke]), settings: settings)
        }
        XCTAssertEqual(selection()?.elements, [image])
        settings.lassoFilterImages = false
        XCTAssertEqual(selection()?.strokes, IndexSet(integer: 0))
        XCTAssertEqual(selection()?.elements, [])
        settings.lassoFilterHandwriting = false
        XCTAssertNil(selection())
    }
}
