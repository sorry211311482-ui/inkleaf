import XCTest
import SwiftUI
import PencilKit
@testable import Inkleaf

final class PenParametersAndStrokeTests: XCTestCase {
    // MARK: - PenParameters 默认值与钳制

    func testDefaultParametersPerKind() {
        let pen = PenParameters.defaults(for: .pen)
        XCTAssertEqual(pen.tipSharpness, 0.5)
        XCTAssertEqual(pen.pressureSensitivity, 0.5)

        let ballpoint = PenParameters.defaults(for: .ballpoint)
        XCTAssertEqual(ballpoint.stabilization, 0)
        XCTAssertEqual(ballpoint.pressureSensitivity, 0.5, "圆珠笔默认不启用压感改宽")

        let brush = PenParameters.defaults(for: .brush)
        XCTAssertEqual(brush.pressureSensitivity, 0.5)

        let pencil = PenParameters.defaults(for: .pencil)
        XCTAssertTrue(pencil.reduceLag)
        XCTAssertTrue(pencil.drawAndHoldEnabled)

        let marker = PenParameters.defaults(for: .marker)
        XCTAssertTrue(marker.reduceLag)
        XCTAssertTrue(marker.straightLineEnabled)

        for kind in PenKind.allCases {
            XCTAssertEqual(PenParameters.defaults[kind], PenParameters.defaults(for: kind))
        }
    }

    func testParametersClampToValidRange() {
        let clamped = PenParameters(
            tipSharpness: 5,
            pressureSensitivity: -1,
            tipFlatness: .nan,
            stabilization: 2
        ).clamped()
        XCTAssertEqual(clamped.tipSharpness, 1)
        XCTAssertEqual(clamped.pressureSensitivity, 0)
        XCTAssertEqual(clamped.tipFlatness, 0, "NaN 应被收敛为 0")
        XCTAssertEqual(clamped.stabilization, 1)
    }

    // MARK: - 持久化与笔种隔离

    func testWidthSpecsAndHistoricalValuesClampPerKind() throws {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let pastPen = ["r": 0.0, "g": 0, "b": 0, "a": 1, "w": 40]
        defaults.set(Dictionary(uniqueKeysWithValues: PenKind.allCases.map { ($0.rawValue, pastPen) }),
                     forKey: "tools.penSettings")
        for key in ["penWidthSlots", "pencilWidthSlots", "markerWidthSlots"] {
            defaults.set(try JSONEncoder().encode([0.1, 7, 40]), forKey: "settings." + key)
        }

        let tools = DrawingToolState(defaults: defaults)
        let settings = AppSettings(defaults: defaults)
        let specs: [(PenKind, ClosedRange<CGFloat>, [CGFloat])] = [
            (.pen, 0.5...8, [1.8, 3.2, 5.2]), (.ballpoint, 0.5...8, [1.8, 3.2, 5.2]),
            (.brush, 0.5...10, [2.2, 4.2, 7]), (.pencil, 0.5...8, [1.6, 3, 5]),
            (.marker, 6...28, [10, 16, 22])
        ]
        for (kind, limits, presets) in specs {
            XCTAssertEqual(PenWidthSpec.range(for: kind), limits)
            XCTAssertEqual(PenSettings.presetWidths(for: kind), presets)
            XCTAssertEqual(tools.settings(for: kind).width, limits.upperBound)
            tools.update(width: 0.1, for: kind)
            XCTAssertEqual(tools.settings(for: kind).width, limits.lowerBound)
        }
        XCTAssertEqual(settings.penWidthSlots, [0.5, 7, 8])
        XCTAssertEqual(settings.pencilWidthSlots, [0.5, 7, 8])
        XCTAssertEqual(settings.markerWidthSlots, [6, 7, 28])
        XCTAssertEqual(PenWidthSpec.millimeterValue(for: 8), 1.2, accuracy: 0.0001)
        XCTAssertEqual(PenWidthSpec.millimeterValue(for: 28), 4.2, accuracy: 0.0001)
    }

    func testPenParametersPersistPerKind() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let tools = DrawingToolState(defaults: defaults)
        for kind in PenKind.allCases {
            XCTAssertEqual(tools.penParameters(for: kind), PenParameters.defaults(for: kind))
        }

        tools.updateParameters(for: .pen) {
            $0.tipSharpness = 0.9
            $0.stabilization = 0.7
        }
        tools.updateParameters(for: .brush) { $0.pressureSensitivity = 0.15 }

        let reloaded = DrawingToolState(defaults: defaults)
        XCTAssertEqual(reloaded.penParameters(for: .pen).tipSharpness, 0.9, accuracy: 0.0001)
        XCTAssertEqual(reloaded.penParameters(for: .pen).stabilization, 0.7, accuracy: 0.0001)
        XCTAssertEqual(reloaded.penParameters(for: .brush).pressureSensitivity, 0.15, accuracy: 0.0001)
        XCTAssertEqual(reloaded.penParameters(for: .pencil), PenParameters.defaults(for: .pencil))
    }

    func testLastSelectedWritingPenIgnoresPencilAndMarker() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let tools = DrawingToolState(defaults: defaults)
        XCTAssertEqual(tools.lastSelectedWritingPen, .pen)

        tools.select(.ballpoint)
        XCTAssertEqual(tools.lastSelectedWritingPen, .ballpoint)
        tools.select(.pencil)
        tools.select(.marker)
        XCTAssertEqual(tools.lastSelectedWritingPen, .ballpoint, "铅笔与荧光笔不属于共享书写笔族")

        XCTAssertEqual(DrawingToolState(defaults: defaults).lastSelectedWritingPen, .ballpoint)
    }

    func testPencilSlotsAreIndependentFromWritingAndMarker() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.pencilWidthSlots, [1.6, 3, 5])
        XCTAssertEqual(settings.pencilColorSlots.count, 5)
        XCTAssertFalse(settings.toolbarShortcutExperimentalEnabled)

        settings.penWidthSlots[0] = 4
        settings.markerWidthSlots[0] = 14
        settings.pencilWidthSlots[0] = 2.5
        settings.pencilColorSlots[0] = try! XCTUnwrap(RecentInkColor(color: .orange))
        settings.toolbarShortcutExperimentalEnabled = true

        let loaded = AppSettings(defaults: defaults)
        XCTAssertEqual(loaded.penWidthSlots, [4, 3.2, 5.2])
        XCTAssertEqual(loaded.markerWidthSlots, [14, 16, 22])
        XCTAssertEqual(loaded.pencilWidthSlots, [2.5, 3, 5])
        XCTAssertTrue(loaded.toolbarShortcutExperimentalEnabled)
    }

    // MARK: - Feature #151 二级设置与 Apple Pencil 快捷能力

    func testWritingAssistAndMathAssistSettingsPersist() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(settings.writingAssistSpellCheckEnabled)
        XCTAssertFalse(settings.mathAssistEnabled)
        XCTAssertFalse(settings.toolbarShortcutExperimentalEnabled)

        settings.writingAssistSpellCheckEnabled = false
        settings.mathAssistEnabled = true
        settings.toolbarShortcutExperimentalEnabled = true

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertFalse(reloaded.writingAssistSpellCheckEnabled)
        XCTAssertTrue(reloaded.mathAssistEnabled)
        XCTAssertTrue(reloaded.toolbarShortcutExperimentalEnabled)
    }

    func testDisconnectApplePencilEnablesFingerDrawingAndRestoresOnReconnect() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let settings = AppSettings(defaults: defaults)
        settings.fingerDrawingEnabled = false
        XCTAssertFalse(settings.applePencilDisconnected)

        settings.toggleApplePencilConnection()
        XCTAssertTrue(settings.applePencilDisconnected)
        XCTAssertTrue(settings.fingerDrawingEnabled, "断开 Apple Pencil 后应自动启用手指书写")

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertTrue(reloaded.applePencilDisconnected)
        XCTAssertTrue(reloaded.fingerDrawingEnabled)

        settings.toggleApplePencilConnection()
        XCTAssertFalse(settings.applePencilDisconnected)
        XCTAssertFalse(settings.fingerDrawingEnabled, "重新连接后应恢复断开前的手指书写设置")
    }

    func testPencilDrawAndHoldAndMarkerParametersPersist() {
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let tools = DrawingToolState(defaults: defaults)
        XCTAssertTrue(tools.penParameters(for: .pencil).drawAndHoldEnabled)
        XCTAssertTrue(tools.penParameters(for: .pencil).reduceLag)

        tools.updateParameters(for: .pencil) {
            $0.drawAndHoldEnabled = false
            $0.reduceLag = false
        }
        tools.updateParameters(for: .marker) {
            $0.stabilization = 0.6
            $0.straightLineEnabled = false
        }

        let reloaded = DrawingToolState(defaults: defaults)
        XCTAssertFalse(reloaded.penParameters(for: .pencil).drawAndHoldEnabled)
        XCTAssertFalse(reloaded.penParameters(for: .pencil).reduceLag)
        XCTAssertEqual(reloaded.penParameters(for: .marker).stabilization, 0.6, accuracy: 0.0001)
        XCTAssertFalse(reloaded.penParameters(for: .marker).straightLineEnabled)
    }

    // MARK: - 笔触后处理

    func testShortNativeInkRemainsVisibleAfterProcessing() throws {
        let samples: [(PenKind, CGFloat, [CGPoint])] = [
            (.pen, 3, [CGPoint(x: 48, y: 48)]),
            (.pen, 3, [CGPoint(x: 48, y: 48), CGPoint(x: 50, y: 48)]),
            (.pencil, 4, [CGPoint(x: 48, y: 48), CGPoint(x: 48.2, y: 48.22), CGPoint(x: 48, y: 48)]),
            (.marker, 18, [CGPoint(x: 48, y: 48), CGPoint(x: 48.2, y: 48.22), CGPoint(x: 48, y: 48)])
        ]
        for (kind, width, locations) in samples {
            let points = locations.enumerated().map { index, location in
                PKStrokePoint(location: location, timeOffset: Double(index) * 0.01,
                              size: CGSize(width: width, height: width), opacity: 1,
                              force: 0.15, azimuth: 0, altitude: .pi / 2)
            }
            let stroke = PKStroke(ink: PKInk(kind.inkType, color: .black),
                                  path: PKStrokePath(controlPoints: points, creationDate: Date()),
                                  transform: .identity, mask: nil, randomSeed: 123)
            let processed = StrokePostProcessor.processed(stroke, kind: kind, parameters: .defaults(for: kind))
            for scale: CGFloat in [1, 2, 4] {
                let rect = CGRect(x: 32, y: 32, width: 32, height: 32)
                let image = PKDrawing(strokes: [processed ?? stroke]).image(from: rect, scale: scale)
                let cgImage = try XCTUnwrap(image.cgImage)
                let context = try XCTUnwrap(CGContext(data: nil, width: cgImage.width, height: cgImage.height,
                                                     bitsPerComponent: 8, bytesPerRow: cgImage.width * 4,
                                                     space: CGColorSpaceCreateDeviceRGB(),
                                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(cgImage, in: CGRect(origin: .zero, size: CGSize(width: cgImage.width, height: cgImage.height)))
                let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
                XCTAssertTrue(stride(from: 3, to: context.bytesPerRow * context.height, by: 4)
                    .contains { pixels[$0] > 0 }, "\(kind), \(points.count) points, \(scale)×")
            }
            XCTAssertNil(processed, "Short native strokes should retain their original controls")
        }
    }

    func testStabilizationReducesJitterAndKeepsEndpoints() {
        let raw = makePoints((0..<40).map { $0 % 2 == 0 ? 103 : 97 })
        let smoothed = StrokePostProcessor.smoothed(raw, stabilization: 1)

        XCTAssertEqual(smoothed.first!.location.y, raw.first!.location.y, accuracy: 0.0001)
        XCTAssertEqual(smoothed.last!.location.y, raw.last!.location.y, accuracy: 0.0001)
        XCTAssertGreaterThan(
            StrokePostProcessor.verticalVariance(raw),
            StrokePostProcessor.verticalVariance(smoothed),
            "稳定性平滑应降低纵向抖动"
        )
    }

    func testPressureSensitivityWidensDynamicRange() {
        let low = makePoint(x: 0, force: 0.1, size: 5)
        let high = makePoint(x: 20, force: 1.0, size: 5)

        let neutral = StrokePostProcessor.remappedPressure([low, high], sensitivity: 0)
        XCTAssertEqual(neutral[0].force, 0.1, accuracy: 0.0001, "灵敏度为 0 时不改变笔触")

        let sensitive = StrokePostProcessor.remappedPressure([low, high], sensitivity: 1)
        XCTAssertLessThan(sensitive[0].force, neutral[0].force)
        XCTAssertLessThan(
            sensitive[0].size.width / sensitive[1].size.width,
            neutral[0].size.width / neutral[1].size.width,
            "高灵敏度应扩大粗细差异"
        )
    }

    func testTipFlatnessAndSharpnessReshapeNib() {
        let round = makePoints([0, 10, 20], size: 4)
        let flat = StrokePostProcessor.tapered(round, sharpness: 0, flatness: 1)
        XCTAssertGreaterThan(flat[1].size.width / flat[1].size.height, 2.5, "扁平度应拉宽笔尖横向比例")

        let line = makePoints((0..<20).map { CGFloat($0) * 3 }, size: 4)
        let tapered = StrokePostProcessor.tapered(line, sharpness: 1, flatness: 0)
        XCTAssertLessThan(tapered.first!.size.width, line.first!.size.width)
        XCTAssertLessThan(tapered.last!.size.width, line.last!.size.width)
        XCTAssertEqual(tapered[10].size.width, line[10].size.width, accuracy: 0.0001, "中段不应被收锋")
    }

    func testReducedLagDropsDuplicatePointsAndKeepsEndpoints() {
        let repeated = [
            makePoint(x: 0),
            makePoint(x: 0.05),
            makePoint(x: 0.10),
            makePoint(x: 20),
            makePoint(x: 40)
        ]
        let reduced = StrokePostProcessor.reducedLag(repeated)
        XCTAssertLessThan(reduced.count, repeated.count)
        XCTAssertEqual(reduced.first!.location.x, 0, accuracy: 0.0001)
        XCTAssertEqual(reduced.last!.location.x, 40, accuracy: 0.0001)
    }

    func testReducedLagKeepsFarthestTurnAndFinalControlEvenWithDuplicateTimestamps() {
        let points = [
            makePoint(x: 48), makePoint(x: 48.1, y: 100.05),
            makePoint(x: 48.2, y: 100.2), makePoint(x: 48.15, y: 100.1), makePoint(x: 48)
        ]
        let reduced = StrokePostProcessor.reducedLag(points)
        XCTAssertEqual(reduced.map(\.location), [points[0].location, points[2].location, points[4].location])
    }

    func testProcessedReturnsNilWhenParametersAreNeutral() {
        let stroke = makeStroke(makePoints([100, 102, 98, 101]))
        let neutral = PenParameters(tipSharpness: 0, pressureSensitivity: 0, tipFlatness: 0, stabilization: 0)
        XCTAssertNil(StrokePostProcessor.processed(stroke, kind: .pen, parameters: neutral))
    }

    func testProcessedAppliesPenPipelineAndKeepsEndpoints() throws {
        let raw = makePoints((0..<30).map { $0 % 2 == 0 ? 104 : 96 })
        let stroke = makeStroke(raw)
        let parameters = PenParameters(
            tipSharpness: 0.8,
            pressureSensitivity: 0.8,
            tipFlatness: 0.5,
            stabilization: 0.8
        )
        let processed = try XCTUnwrap(StrokePostProcessor.processed(stroke, kind: .pen, parameters: parameters))

        XCTAssertEqual(processed.path.count, raw.count, "平滑 / 压感 / 收锋应保持控制点数量")
        XCTAssertEqual(processed.path[0].location.y, raw[0].location.y, accuracy: 0.01)
        XCTAssertEqual(processed.path[raw.count - 1].location.y, raw[raw.count - 1].location.y, accuracy: 0.01)
        XCTAssertLessThan(processed.path[0].size.width, raw[0].size.width, "首端应被收锋变细")
        XCTAssertNotEqual(processed.ink.inkType, PKInkingTool.InkType.marker)
    }

    // MARK: - 辅助

    private func makePoints(_ ys: [CGFloat], size: CGFloat = 4, force: CGFloat = 0.6) -> [PKStrokePoint] {
        ys.enumerated().map { index, y in
            makePoint(x: CGFloat(index) * 4, y: y, force: force, size: size)
        }
    }

    private func makePoint(
        x: CGFloat,
        y: CGFloat = 100,
        force: CGFloat = 0.6,
        size: CGFloat = 4
    ) -> PKStrokePoint {
        PKStrokePoint(
            location: CGPoint(x: x, y: y),
            timeOffset: Double(x) * 0.001,
            size: CGSize(width: size, height: size),
            opacity: 1,
            force: force,
            azimuth: 0,
            altitude: .pi / 2
        )
    }

    private func makeStroke(_ points: [PKStrokePoint]) -> PKStroke {
        PKStroke(
            ink: PKInk(.pen, color: .black),
            path: PKStrokePath(controlPoints: points, creationDate: Date())
        )
    }
}
