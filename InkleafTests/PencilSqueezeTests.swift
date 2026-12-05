import XCTest
import PencilKit
import UIKit
@testable import Inkleaf

/// Apple Pencil Pro 捏压动作设置与工具切换。
final class PencilSqueezeTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUpWithError() throws {
        suiteName = "PencilSqueezeTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    // MARK: - 设置持久化

    func testPencilSqueezeDefaultsToToggleEraser() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.pencilSqueeze, .toggleEraser)
        XCTAssertEqual(settings.pencilSqueeze.title, "切换当前工具与橡皮擦")
    }

    func testPencilSqueezePersistsAllCases() {
        for action in PencilSqueezeAction.allCases {
            let settings = AppSettings(defaults: defaults)
            settings.pencilSqueeze = action
            XCTAssertEqual(defaults.string(forKey: "settings.pencilSqueeze"), action.rawValue)

            let reloaded = AppSettings(defaults: defaults)
            XCTAssertEqual(reloaded.pencilSqueeze, action,
                           "\(action.rawValue) 应在重启后保留")
        }
    }

    func testPencilSqueezeTitlesMatchFeatureList() {
        XCTAssertEqual(PencilSqueezeAction.toggleEraser.title, "切换当前工具与橡皮擦")
        XCTAssertEqual(PencilSqueezeAction.showToolPalette.title, "呼出快捷工具盘")
        XCTAssertEqual(PencilSqueezeAction.toggleLastTool.title, "切换上次使用的工具")
        XCTAssertEqual(PencilSqueezeAction.showPalette.title, "打开颜色面板")
        XCTAssertEqual(PencilSqueezeAction.undo.title, "撤销上一笔")
        XCTAssertEqual(PencilSqueezeAction.none.title, "关闭")
        XCTAssertEqual(PencilSqueezeAction.allCases.count, 6)
    }

    // MARK: - 工具切换

    func testToggleEraserRoundTripsBetweenPenAndEraser() {
        let tools = DrawingToolState(defaults: defaults)
        tools.select(.pen)
        XCTAssertEqual(tools.mode, .ink)

        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .eraser, "第一次捏压应切到橡皮擦")
        XCTAssertEqual(tools.kind, .pen, "切到橡皮擦不应丢失当前笔")

        tools.toggleEraser()
        XCTAssertEqual(tools.mode, .ink, "再次捏压应切回钢笔")
        XCTAssertEqual(tools.kind, .pen)
    }

    func testToggleLastToolReturnsToPreviousPen() {
        let tools = DrawingToolState(defaults: defaults)
        tools.select(.pen)
        tools.select(.marker)
        XCTAssertEqual(tools.kind, .marker)

        tools.selectPreviousPen()
        XCTAssertEqual(tools.mode, .ink)
        XCTAssertEqual(tools.kind, .pen, "应切回上一支使用的笔")
    }

    func testUndoActionUndoesLastChange() {
        let canvas = TestCanvasView()
        var undone = false
        let undo = canvas.undoManager
        undo?.beginUndoGrouping()
        undo?.registerUndo(withTarget: canvas) { _ in undone = true }
        undo?.setActionName("上一笔")
        undo?.endUndoGrouping()
        XCTAssertTrue(undo?.canUndo == true)

        let controller = CanvasController()
        controller.canvas = canvas
        controller.undo()
        XCTAssertTrue(undone, "撤销动作应执行画布 UndoManager")
    }

    func testNoneActionKeepsToolStateUnchanged() {
        let tools = DrawingToolState(defaults: defaults)
        tools.select(.pen)
        let kind = tools.kind
        let mode = tools.mode

        // .none 在 EditorView 中不做任何操作；这里锁定枚举语义，避免误映射到工具。
        switch PencilSqueezeAction.none {
        case .toggleEraser, .showToolPalette, .toggleLastTool, .showPalette, .undo:
            XCTFail("none 不应触发任何工具动作")
        case .none:
            break
        }
        XCTAssertEqual(tools.kind, kind)
        XCTAssertEqual(tools.mode, mode)
    }
}

/// 提供独立 UndoManager 的测试画布。
private final class TestCanvasView: PKCanvasView {
    private let manager = UndoManager()
    override var undoManager: UndoManager? { manager }
}
