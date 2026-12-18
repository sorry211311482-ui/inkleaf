import PencilKit
import SwiftUI
import XCTest
@testable import Inkleaf

final class SmartShapeAndLassoTests: XCTestCase {
    private let color = ElementColor(Color.blue.resolve(in: EnvironmentValues()))

    func testSmartFitAndAutomaticFill() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let tools = DrawingToolState(defaults: defaults)
        tools.selectShape(.arrow)
        tools.selectAutoShape()
        XCTAssertEqual(tools.mode, .shape)
        XCTAssertTrue(tools.isAutoShape)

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

    func testImageCornerResizeKeepsFixedCenterAndAspectRatioAndPageBounds() throws {
        let original = ImageElement(assetID: UUID(), frame: CGRect(x: 150, y: 200, width: 120, height: 80))
        let pageSize = CGSize(width: 500, height: 707)

        for corner in ImageCorner.allCases {
            let enlarged = ImageSelectionView.centerScaled(
                original,
                corner: corner,
                translation: CGSize(width: corner.isLeft ? -45 : 45, height: corner.isTop ? -30 : 30),
                pageSize: pageSize
            )
            XCTAssertEqual(enlarged.center.x, original.center.x, accuracy: 0.001, "任意角点放大应保持中心 X 固定")
            XCTAssertEqual(enlarged.center.y, original.center.y, accuracy: 0.001, "任意角点放大应保持中心 Y 固定")
            XCTAssertEqual(enlarged.frame.width / enlarged.frame.height,
                           original.frame.width / original.frame.height,
                           accuracy: 0.001, "应严格保持原始宽高比")
            XCTAssertGreaterThan(enlarged.frame.width, original.frame.width)
        }

        let clampedMax = ImageSelectionView.centerScaled(
            original,
            corner: .bottomRight,
            translation: CGSize(width: 2000, height: 2000),
            pageSize: pageSize
        )
        XCTAssertEqual(clampedMax.center.x, original.center.x, accuracy: 0.001)
        XCTAssertEqual(clampedMax.center.y, original.center.y, accuracy: 0.001)
        XCTAssertLessThanOrEqual(clampedMax.frame.width, pageSize.width + 0.001, "最大放大不应超出页宽")
        XCTAssertLessThanOrEqual(clampedMax.frame.height, pageSize.height + 0.001, "最大放大不应超出页高")

        let clampedMin = ImageSelectionView.centerScaled(
            original,
            corner: .bottomRight,
            translation: CGSize(width: -60, height: -40),
            pageSize: pageSize
        )
        XCTAssertEqual(clampedMin.center.x, original.center.x, accuracy: 0.001)
        XCTAssertEqual(clampedMin.center.y, original.center.y, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(min(clampedMin.frame.width, clampedMin.frame.height), 47.99, "最小缩小不应小于 48pt")
    }

    @MainActor
    func testTextBoxRemovalSupportsUndoAndPersistence() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = NotebookStore(directory: directory)
        let notebook = Notebook(name: "TextBoxDelete", cover: .forest, paper: .blank)
        let model = EditorModel(notebook: notebook, store: store)
        let pageID = try XCTUnwrap(model.currentPageID)
        let undo = UndoManager()
        undo.groupsByEvent = false

        let normalBox = TextElement(origin: CGPoint(x: 40, y: 40), width: 220, text: "普通文本框", color: color)
        let oversizedText = (1...24).map { "第 \($0) 行：用于验证超大长文本文本框删除与撤销恢复的测试内容。" }.joined(separator: "\n")
        let oversizedBox = TextElement(origin: CGPoint(x: 16, y: 120), width: 560, text: oversizedText, color: color)

        undo.beginUndoGrouping()
        model.addElement(.text(normalBox), to: pageID, undoManager: undo)
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
        model.addElement(.text(oversizedBox), to: pageID, undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertEqual(model.pages.first?.elements.count, 2)

        undo.beginUndoGrouping()
        model.removeElement(oversizedBox.id, on: pageID, undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertEqual(model.pages.first?.elements, [.text(normalBox)])
        model.saveNow()
        XCTAssertEqual(EditorModel(notebook: notebook, store: store).pages.first?.elements, [.text(normalBox)])

        undo.undo()
        XCTAssertEqual(model.pages.first?.elements, [.text(normalBox), .text(oversizedBox)])

        undo.beginUndoGrouping()
        model.removeElement(normalBox.id, on: pageID, undoManager: undo)
        undo.endUndoGrouping()
        XCTAssertEqual(model.pages.first?.elements, [.text(oversizedBox)])
        undo.undo()
        XCTAssertEqual(model.pages.first?.elements, [.text(normalBox), .text(oversizedBox)])
    }

    func testLassoEnclosesOversizedTextBoxWhenLoopCoversCenter() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)

        let oversizedText = (1...24).map { "超大文本框测试段落 \($0) —— 撑满整页内容。" }.joined(separator: "\n")
        let box = TextElement(origin: CGPoint(x: 10, y: 10), width: 580, text: oversizedText, color: color)
        let element = PageElement.text(box)
        let bounds = element.lassoBounds
        XCTAssertGreaterThan(bounds.height, 400)

        // Small loop around the center of the oversized text box (none of the 4 corners are inside)
        let centerLoop = Path(CGRect(x: bounds.midX - 40, y: bounds.midY - 40, width: 80, height: 80))
        let selected = PageLassoSelection.enclosed(on: UUID(), by: centerLoop, elements: [element],
                                                   drawing: PKDrawing(), settings: settings)
        XCTAssertEqual(selected?.elements, [element], "套索圈中超大文本框中心应能选中该文本框")

        settings.lassoFilterText = false
        let filteredOut = PageLassoSelection.enclosed(on: UUID(), by: centerLoop, elements: [element],
                                                      drawing: PKDrawing(), settings: settings)
        XCTAssertNil(filteredOut, "关闭文本套索过滤后不应选中文本框")
    }
}
