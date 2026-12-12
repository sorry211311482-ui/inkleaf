import Foundation

/// Shared width limits and presets for the editor and its tool controls.
public enum PenWidthSpec {
    public static func range(for kind: PenKind) -> ClosedRange<CGFloat> {
        switch kind {
        case .pen, .ballpoint, .pencil: return 0.5...8
        case .brush: return 0.5...10
        case .marker: return 6...28
        }
    }

    public static func presets(for kind: PenKind) -> [CGFloat] {
        switch kind {
        case .pen, .ballpoint: return [1.8, 3.2, 5.2]
        case .brush: return [2.2, 4.2, 7]
        case .pencil: return [1.6, 3, 5]
        case .marker: return [10, 16, 22]
        }
    }

    public static func clamped(_ width: CGFloat, for kind: PenKind) -> CGFloat {
        let limits = range(for: kind)
        return width.isNaN ? presets(for: kind)[1] : min(limits.upperBound, max(limits.lowerBound, width))
    }

    public static func millimeterValue(for width: CGFloat) -> Double {
        Double(width) * 0.15
    }
}

/// 单支笔的高级参数模型（Feature #148）。
///
/// 五种笔具共享同一个 `Codable, Equatable` 结构，但每种笔只使用与自己相关的字段：
/// - 钢笔 `.pen`：笔尖锐度、压力灵敏度、笔尖扁平度、稳定性；
/// - 圆珠笔 `.ballpoint`：稳定性；
/// - 画笔 `.brush`：压力灵敏度、稳定性；
/// - 标准型铅笔 `.pencil`：减少滞后、绘制并对齐；
/// - 荧光笔 `.marker`：稳定性、减少滞后、直线绘制。
///
/// 与具体笔种无关的字段保留默认值，不参与该笔种的后处理，方便按笔种整体持久化。
struct PenParameters: Codable, Equatable {
    /// 钢笔墨水在起止端的收锋强度（`0` 不收锋，`1` 收锋最强）。
    var tipSharpness: Double
    /// 压力对笔宽的影响程度（`0` 近乎等宽，`1` 动态范围最大）。
    var pressureSensitivity: Double
    /// 笔尖椭圆度（`0` 为圆头，`1` 为扁平）。
    var tipFlatness: Double
    /// 控制点位置平滑强度（`0` 不平滑，`1` 最强）。
    var stabilization: Double
    /// 减少滞后：下笔后对预测/重复控制点做降采样，降低跟手延迟。
    var reduceLag: Bool
    /// 铅笔「绘制并对齐」：落笔停顿后对齐为直线/图形。
    var drawAndHoldEnabled: Bool
    /// 荧光笔直线绘制：落笔停顿后对齐为直线。
    var straightLineEnabled: Bool

    init(
        tipSharpness: Double = 0.5,
        pressureSensitivity: Double = 0.5,
        tipFlatness: Double = 0.0,
        stabilization: Double = 0.0,
        reduceLag: Bool = true,
        drawAndHoldEnabled: Bool = true,
        straightLineEnabled: Bool = true
    ) {
        self.tipSharpness = tipSharpness
        self.pressureSensitivity = pressureSensitivity
        self.tipFlatness = tipFlatness
        self.stabilization = stabilization
        self.reduceLag = reduceLag
        self.drawAndHoldEnabled = drawAndHoldEnabled
        self.straightLineEnabled = straightLineEnabled
    }

    /// 按笔种给出符合产品默认值的参数。
    static func defaults(for kind: PenKind) -> PenParameters {
        switch kind {
        case .pen:
            return PenParameters(
                tipSharpness: 0.5,
                pressureSensitivity: 0.5,
                tipFlatness: 0.0,
                stabilization: 0.0
            )
        case .ballpoint:
            return PenParameters(stabilization: 0.0)
        case .brush:
            return PenParameters(pressureSensitivity: 0.5, stabilization: 0.0)
        case .pencil:
            return PenParameters(reduceLag: true, drawAndHoldEnabled: true)
        case .marker:
            return PenParameters(stabilization: 0.0, reduceLag: true, straightLineEnabled: true)
        }
    }

    /// 全部五种笔具的默认参数表。
    static let defaults: [PenKind: PenParameters] = {
        var table: [PenKind: PenParameters] = [:]
        for kind in PenKind.allCases {
            table[kind] = PenParameters.defaults(for: kind)
        }
        return table
    }()

    /// 将各字段限制在合法区间，避免越界值污染书写效果。
    func clamped() -> PenParameters {
        var copy = self
        copy.tipSharpness = Self.clamp01(tipSharpness)
        copy.pressureSensitivity = Self.clamp01(pressureSensitivity)
        copy.tipFlatness = Self.clamp01(tipFlatness)
        copy.stabilization = Self.clamp01(stabilization)
        return copy
    }

    /// 该笔种在当前参数下是否需要执行笔触后处理。
    func requiresPostProcessing(for kind: PenKind) -> Bool {
        let clamped = self.clamped()
        switch kind {
        case .pen:
            return clamped.stabilization > 0 || clamped.pressureSensitivity > 0
                || clamped.tipSharpness > 0 || clamped.tipFlatness > 0
        case .ballpoint:
            return clamped.stabilization > 0
        case .brush:
            return clamped.stabilization > 0 || clamped.pressureSensitivity > 0
        case .pencil:
            return clamped.reduceLag
        case .marker:
            return clamped.stabilization > 0 || clamped.reduceLag
        }
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value.isFinite ? value : 0))
    }
}
