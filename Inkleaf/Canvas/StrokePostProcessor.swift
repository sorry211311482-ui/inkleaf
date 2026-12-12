import CoreGraphics
import PencilKit

/// PencilKit 笔触后处理引擎（Feature #148）。
///
/// 对需要重建的笔触，按笔种与 `PenParameters` 加工 `PKStrokePath` 的控制点：
/// - 稳定性：对控制点位置做加权移动平均，削弱手抖，同时保持首尾点不动；
/// - 压力灵敏度：重映射 `force` 与 `size`，扩大或收窄笔宽动态范围；
/// - 笔尖收锋 / 扁平度：调整首尾粗细与椭圆纵横比；
/// - 减少滞后：对预测/重复控制点降采样，降低跟手延迟。
///
/// 所有变换均为纯函数，便于单元测试验证，不依赖 PencilKit 渲染管线。
enum StrokePostProcessor {
    /// 依据笔种与参数返回处理后的笔触；无实际变化时返回 `nil`，避免无谓替换与撤销噪声。
    static func processed(_ stroke: PKStroke, kind: PenKind, parameters: PenParameters) -> PKStroke? {
        let params = parameters.clamped()
        guard params.requiresPostProcessing(for: kind) else { return nil }
        // PencilKit can render native dots and short hooks whose reconstructed controls would disappear.
        guard stroke.path.count > 3, let first = stroke.path.first else { return nil }
        var points = Array(stroke.path)
        let origin = first.location.applying(stroke.transform)
        guard points.dropFirst().contains(where: {
            let location = $0.location.applying(stroke.transform)
            return hypot(location.x - origin.x, location.y - origin.y) >= 2
        }) else { return nil }
        let original = points

        switch kind {
        case .pen:
            points = smoothed(points, stabilization: params.stabilization)
            points = remappedPressure(points, sensitivity: params.pressureSensitivity)
            points = tapered(points, sharpness: params.tipSharpness, flatness: params.tipFlatness)
        case .ballpoint:
            points = smoothed(points, stabilization: params.stabilization)
        case .brush:
            points = smoothed(points, stabilization: params.stabilization)
            points = remappedPressure(points, sensitivity: params.pressureSensitivity)
        case .pencil:
            if params.reduceLag { points = reducedLag(points) }
            points = smoothed(points, stabilization: params.stabilization)
        case .marker:
            if params.reduceLag { points = reducedLag(points) }
            points = smoothed(points, stabilization: params.stabilization)
        }

        guard !points.isEmpty, !isUnchanged(points, original) else { return nil }
        return PKStroke(
            ink: stroke.ink,
            path: PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate),
            transform: stroke.transform,
            mask: stroke.mask,
            randomSeed: stroke.randomSeed
        )
    }

    // MARK: - 稳定性平滑

    /// 对控制点位置做加权移动平均。首尾点严格保持原位，避免笔触端点漂移。
    static func smoothed(_ points: [PKStrokePoint], stabilization: Double) -> [PKStrokePoint] {
        let strength = clamp01(stabilization)
        guard strength > 0, points.count >= 3 else { return points }

        let passes = max(1, Int((1 + strength * 3).rounded()))
        let weight = min(0.45, 0.25 + strength * 0.2)
        var current = points

        for _ in 0..<passes {
            var next = current
            for index in 1..<(current.count - 1) {
                let previous = current[index - 1].location
                let middle = current[index].location
                let following = current[index + 1].location
                let smoothedLocation = CGPoint(
                    x: middle.x * (1 - 2 * weight) + (previous.x + following.x) * weight,
                    y: middle.y * (1 - 2 * weight) + (previous.y + following.y) * weight
                )
                next[index] = rebuild(current[index], location: smoothedLocation)
            }
            current = next
        }
        return current
    }

    /// 位置抖动方差（以纵向坐标衡量），用于验证稳定性平滑确实降低抖动。
    static func verticalVariance(_ points: [PKStrokePoint]) -> CGFloat {
        guard points.count > 1 else { return 0 }
        let values = points.map { $0.location.y }
        let mean = values.reduce(0, +) / CGFloat(values.count)
        return values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / CGFloat(values.count)
    }

    // MARK: - 压力灵敏度

    /// 按灵敏度重映射力值与尺寸：灵敏度越高，低压力笔迹越细，动态范围越大。
    static func remappedPressure(_ points: [PKStrokePoint], sensitivity: Double) -> [PKStrokePoint] {
        let strength = clamp01(sensitivity)
        guard strength > 0 else { return points }
        let gain = 1 + strength * 2
        return points.map { point in
            let force = clamp01(point.force)
            let shapedForce = max(min(force * 0.65, 0.12), CGFloat(pow(Double(force), Double(gain))))
            let scale = 0.45 + 0.55 * shapedForce
            let size = visibleSize(CGSize(width: point.size.width * scale, height: point.size.height * scale),
                                   relativeTo: point.size)
            return rebuild(point, size: size, force: shapedForce)
        }
    }

    // MARK: - 笔尖收锋与扁平度

    /// 钢笔墨水收锋（首尾更细）并调整椭圆纵横比（扁平度越高越扁）。
    static func tapered(_ points: [PKStrokePoint], sharpness: Double, flatness: Double) -> [PKStrokePoint] {
        let sharp = clamp01(sharpness)
        let flat = clamp01(flatness)
        guard (sharp > 0 || flat > 0), points.count >= 2 else { return points }

        let lastIndex = CGFloat(points.count - 1)
        let edgeWindow = max(1, CGFloat(points.count) * 0.15)
        return points.enumerated().map { index, point in
            var width = point.size.width
            var height = point.size.height

            if flat > 0 {
                width *= 1 + flat * 0.25
                height *= 1 - flat * 0.6
            }
            if sharp > 0 {
                let distanceToEdge = min(CGFloat(index), lastIndex - CGFloat(index))
                let edgeFactor = min(distanceToEdge / edgeWindow, 1)
                let taper = 1 - sharp * 0.75 * (1 - edgeFactor)
                width *= taper
                height *= taper
            }
            return rebuild(point, size: visibleSize(CGSize(width: width, height: height), relativeTo: point.size))
        }
    }

    // MARK: - 减少滞后

    /// 去掉过近的重复/预测控制点，减少渲染点数量以降低跟手延迟；保留首尾点。
    static func reducedLag(_ points: [PKStrokePoint], threshold: CGFloat = 0.35) -> [PKStrokePoint] {
        guard points.count > 3, let first = points.first, let last = points.last else { return points }
        let dx = last.location.x - first.location.x
        let dy = last.location.y - first.location.y
        let chordSquared = dx * dx + dy * dy
        var farthestIndex: Int?
        var farthestDistance: CGFloat = 0
        for index in 1..<(points.count - 1) {
            let x = points[index].location.x - first.location.x
            let y = points[index].location.y - first.location.y
            let t = chordSquared > 0 ? min(1, max(0, (x * dx + y * dy) / chordSquared)) : 0
            let distance = hypot(x - dx * t, y - dy * t)
            if distance > farthestDistance {
                farthestDistance = distance
                farthestIndex = index
            }
        }
        var result = [first]
        var previous = first.location
        for index in 1..<(points.count - 1) {
            let point = points[index]
            if index == farthestIndex || hypot(point.location.x - previous.x, point.location.y - previous.y) >= threshold {
                result.append(point)
                previous = point.location
            }
        }
        result.append(last)
        return result
    }

    // MARK: - 辅助

    private static func visibleSize(_ size: CGSize, relativeTo original: CGSize) -> CGSize {
        let narrowSide = min(size.width, size.height)
        guard narrowSide > 0 else { return original }
        let minimum = min(1.5, original.width, original.height)
        let correction = max(1, minimum / narrowSide)
        return CGSize(width: size.width * correction, height: size.height * correction)
    }

    private static func rebuild(
        _ point: PKStrokePoint,
        location: CGPoint? = nil,
        size: CGSize? = nil,
        force: CGFloat? = nil
    ) -> PKStrokePoint {
        PKStrokePoint(
            location: location ?? point.location,
            timeOffset: point.timeOffset,
            size: size ?? point.size,
            opacity: point.opacity,
            force: force ?? point.force,
            azimuth: point.azimuth,
            altitude: point.altitude,
            secondaryScale: point.secondaryScale
        )
    }

    private static func isUnchanged(_ left: [PKStrokePoint], _ right: [PKStrokePoint]) -> Bool {
        guard left.count == right.count else { return false }
        let epsilon: CGFloat = 0.0005
        for (first, second) in zip(left, right) {
            if abs(first.location.x - second.location.x) > epsilon
                || abs(first.location.y - second.location.y) > epsilon
                || abs(first.size.width - second.size.width) > epsilon
                || abs(first.size.height - second.size.height) > epsilon
                || abs(first.force - second.force) > epsilon {
                return false
            }
        }
        return true
    }

    private static func clamp01(_ value: Double) -> Double {
        min(1, max(0, value.isFinite ? value : 0))
    }

    private static func clamp01(_ value: CGFloat) -> CGFloat {
        min(1, max(0, value.isFinite ? value : 0))
    }
}
