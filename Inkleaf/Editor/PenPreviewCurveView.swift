import SwiftUI

/// #170 高精度抗锯齿 S 型笔迹示例曲线（对标 GoodNotes 原生预览质感）。
///
/// 采用双段 G2 连续三次贝塞尔样条（128 阶高精度采样 + 解析切线/法线）与
/// 封闭抗锯齿可变宽度丝带（二次中点平滑边缘 + 一体化半圆封帽，无折线、无重叠接缝），
/// 按笔种实时响应滑块参数变化并自适应浅色与深色模式：
/// - 钢笔（`.pen`）：优雅书法收锋 S 曲线，起收笔自然尖锐收锋，中段随「笔尖」「压力灵敏度」「笔尖扁平度」「画笔稳定性」细腻变化；
/// - 圆珠笔（`.ballpoint`）：极其顺滑的等宽圆头 S 曲线，毫无锯齿；
/// - 画笔（`.brush`）：富有张力的粗细大幅变化 S 曲线（转折丰盈、收尾轻盈飞白感），随「压力灵敏度」实时丝滑响应；
/// - 标准型铅笔（`.pencil`）：基于平滑 S 曲线的多层精细有机石墨微粒纹理与柔和边缘衰减。
struct PenPreviewCurveView: View {
    let kind: PenKind
    var tipSharpness: Double = 0.50
    var pressureSensitivity: Double = 0.50
    var tipFlatness: Double = 0.0
    var stabilization: Double = 0.0

    @Environment(\.colorScheme) private var colorScheme

    private var strokeColor: Color {
        colorScheme == .dark ? .white : Color(red: 0.14, green: 0.16, blue: 0.22)
    }

    var body: some View {
        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, size in
            let samples = sampleCubicBezierSCurve(in: size, count: 128)
            guard samples.count >= 4 else { return }

            switch kind {
            case .pen:
                drawSmoothVariableRibbon(
                    in: &context,
                    samples: samples,
                    color: strokeColor.opacity(0.97),
                    halfWidth: { sample in
                        fountainHalfWidth(sample: sample)
                    }
                )

            case .ballpoint:
                let path = smoothCenterlinePath(samples: samples)
                context.stroke(
                    path,
                    with: .color(strokeColor.opacity(0.96)),
                    style: StrokeStyle(lineWidth: 4.0, lineCap: .round, lineJoin: .round)
                )

            case .brush:
                // 柔和弹性外缘晕染层（一体化封闭丝带，无双层透明度接缝）
                drawSmoothVariableRibbon(
                    in: &context,
                    samples: samples,
                    color: strokeColor.opacity(0.16),
                    halfWidth: { sample in
                        brushHalfWidth(sample: sample) * 1.13
                    }
                )
                // 核心高张力压感主笔触
                drawSmoothVariableRibbon(
                    in: &context,
                    samples: samples,
                    color: strokeColor.opacity(0.97),
                    halfWidth: { sample in
                        brushHalfWidth(sample: sample)
                    }
                )
                // 收尾轻盈飞白细丝（仅在压力对比明显时呈现柔和笔锋延伸）
                drawBrushDryTipHighlight(in: &context, samples: samples)

            case .pencil:
                drawPencilGraphiteCurve(in: &context, samples: samples)

            case .marker:
                let path = smoothCenterlinePath(samples: samples)
                context.stroke(
                    path,
                    with: .color(strokeColor.opacity(0.62)),
                    style: StrokeStyle(lineWidth: 10.5, lineCap: .butt, lineJoin: .round)
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title)笔迹预览曲线")
        .accessibilityIdentifier("penPopover.previewCurve.\(kind.rawValue)")
    }

    // MARK: - 高精度双段 G2 连续三次贝塞尔 S 曲线采样

    private struct CurveSample {
        let t: CGFloat
        let point: CGPoint
        let tangent: CGPoint
        let normal: CGPoint
    }

    private struct CubicSegment {
        let p0: CGPoint
        let c1: CGPoint
        let c2: CGPoint
        let p3: CGPoint

        func point(at u: CGFloat) -> CGPoint {
            let inv = 1 - u
            let inv2 = inv * inv
            let u2 = u * u
            let a = inv2 * inv
            let b = 3 * inv2 * u
            let c = 3 * inv * u2
            let d = u2 * u
            return CGPoint(
                x: a * p0.x + b * c1.x + c * c2.x + d * p3.x,
                y: a * p0.y + b * c1.y + c * c2.y + d * p3.y
            )
        }

        func derivative(at u: CGFloat) -> CGPoint {
            let inv = 1 - u
            let a = 3 * inv * inv
            let b = 6 * inv * u
            let c = 3 * u * u
            return CGPoint(
                x: a * (c1.x - p0.x) + b * (c2.x - c1.x) + c * (p3.x - c2.x),
                y: a * (c1.y - p0.y) + b * (c2.y - c1.y) + c * (p3.y - c2.y)
            )
        }
    }

    private func sampleCubicBezierSCurve(in size: CGSize, count: Int) -> [CurveSample] {
        let padX = max(22, size.width * 0.095)
        let spanX = max(60, size.width - padX * 2)
        let midY = size.height * 0.50
        let ampY = min(24, size.height * 0.34)

        // 双段中心对称三次贝塞尔 S 曲线：左起优雅上扬 → 饱满弧顶 → 舒展斜下行 → 柔顺回勾收锋
        let p0 = CGPoint(x: padX, y: midY + ampY * 0.16)
        let c1 = CGPoint(x: padX + spanX * 0.10, y: midY - ampY * 1.18)
        let c2 = CGPoint(x: padX + spanX * 0.34, y: midY - ampY * 1.16)
        let p1 = CGPoint(x: padX + spanX * 0.50, y: midY)
        let c3 = CGPoint(x: padX + spanX * 0.66, y: midY + ampY * 1.16)
        let c4 = CGPoint(x: padX + spanX * 0.90, y: midY + ampY * 1.18)
        let p2 = CGPoint(x: padX + spanX, y: midY - ampY * 0.16)

        let seg1 = CubicSegment(p0: p0, c1: c1, c2: c2, p3: p1)
        let seg2 = CubicSegment(p0: p1, c1: c3, c2: c4, p3: p2)

        // 画笔稳定性反馈：低稳定性时仅附加极柔和的低频手绘微颤（≤0.45 pt），
        // 调高「画笔稳定性」滑块时丝滑收敛为绝对纯净的贝塞尔弧线，绝不产生锯齿折线。
        let microAmplitude = CGFloat(max(0, 1.0 - stabilization)) * 0.45

        var rawPoints: [CGPoint] = []
        var rawTangents: [CGPoint] = []
        rawPoints.reserveCapacity(count + 1)
        rawTangents.reserveCapacity(count + 1)

        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            let basePoint: CGPoint
            let baseDeriv: CGPoint
            if t <= 0.5 {
                let u = t * 2.0
                basePoint = seg1.point(at: u)
                baseDeriv = seg1.derivative(at: u)
            } else {
                let u = (t - 0.5) * 2.0
                basePoint = seg2.point(at: u)
                baseDeriv = seg2.derivative(at: u)
            }

            let dLen = max(0.0001, hypot(baseDeriv.x, baseDeriv.y))
            let tx = baseDeriv.x / dLen
            let ty = baseDeriv.y / dLen
            let nx = -ty
            let ny = tx

            let hann = sin(t * .pi)
            let envelope = hann * hann
            let microOffset = (sin(t * .pi * 7.0) * 0.65 + sin(t * .pi * 11.0 + 0.8) * 0.35) * microAmplitude * envelope

            rawPoints.append(CGPoint(x: basePoint.x + nx * microOffset, y: basePoint.y + ny * microOffset))
            rawTangents.append(CGPoint(x: tx, y: ty))
        }

        var result: [CurveSample] = []
        result.reserveCapacity(rawPoints.count)
        for i in 0..<rawPoints.count {
            // 将解析切线与相邻差分做极平滑融合，保证微颤时的法线也 100% 光顺无折角
            let prev = rawPoints[max(0, i - 1)]
            let next = rawPoints[min(rawPoints.count - 1, i + 1)]
            let dx = next.x - prev.x
            let dy = next.y - prev.y
            let len = max(0.0001, hypot(dx, dy))
            let fdTx = dx / len
            let fdTy = dy / len

            let anT = rawTangents[i]
            let blendTx = anT.x * 0.72 + fdTx * 0.28
            let blendTy = anT.y * 0.72 + fdTy * 0.28
            let bLen = max(0.0001, hypot(blendTx, blendTy))
            let tx = blendTx / bLen
            let ty = blendTy / bLen

            result.append(CurveSample(
                t: CGFloat(i) / CGFloat(count),
                point: rawPoints[i],
                tangent: CGPoint(x: tx, y: ty),
                normal: CGPoint(x: -ty, y: tx)
            ))
        }
        return result
    }

    private func smoothCenterlinePath(samples: [CurveSample]) -> Path {
        var path = Path()
        guard let first = samples.first else { return path }
        path.move(to: first.point)
        if samples.count == 2 {
            path.addLine(to: samples[1].point)
            return path
        }
        for i in 1..<(samples.count - 1) {
            let curr = samples[i].point
            let next = samples[i + 1].point
            let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
            path.addQuadCurve(to: mid, control: curr)
        }
        if let last = samples.last {
            path.addLine(to: last.point)
        }
        return path
    }

    // MARK: - 笔种粗细曲线分布函数

    private func fountainHalfWidth(sample: CurveSample) -> CGFloat {
        let t = sample.t
        let sharp = CGFloat(tipSharpness)
        let pressure = CGFloat(pressureSensitivity)
        let flatness = CGFloat(tipFlatness)

        // 起笔与收笔自然尖锐收锋（由「笔尖」实时控制收锋长度与尖锐度）
        let startSpan: CGFloat = 0.09 + sharp * 0.15
        let endSpan: CGFloat = 0.11 + sharp * 0.17
        let startTaper = smoothstep(0.0, startSpan, t)
        let endTaper = smoothstep(0.0, endSpan, 1.0 - t)
        let endEnvelope = min(startTaper, endTaper)
        let minTip = max(0.32, 1.35 - sharp * 0.98)

        // 中段书法行笔压感：在主斜下行段自然加压饱满，转折上提段轻盈收细
        let downstrokeBell = exp(-pow((t - 0.50) / 0.28, 2.0))
        let secondaryAccent = 0.22 * exp(-pow((t - 0.22) / 0.16, 2.0))
        let pressureProfile = min(1.0, downstrokeBell + secondaryAccent)
        let pressureFactor = (1.0 - pressure * 0.42) + pressure * 0.98 * pressureProfile

        // 笔尖扁平度：0 = 圆头等宽，1 = 38° 书法椭圆扁尖，随解析切线方向呈现优雅粗细对比
        let nibAngle: CGFloat = .pi * 0.21
        let cross = abs(sample.tangent.x * sin(nibAngle) - sample.tangent.y * cos(nibAngle))
        let flatFactor = (1.0 - flatness) + flatness * (0.42 + 1.06 * cross)

        let baseHalf: CGFloat = 2.55
        let modulated = baseHalf * pressureFactor * flatFactor
        return minTip + (modulated - minTip) * endEnvelope
    }

    private func brushHalfWidth(sample: CurveSample) -> CGFloat {
        let t = sample.t
        let pressure = CGFloat(pressureSensitivity)

        // 富有书法张力的毛笔/画笔粗细曲线：轻盈入锋 → 转折与中段丰盈饱满 → 优雅提笔飞白收尖
        let startTaper = smoothstep(0.0, 0.15, t)
        let endTaper = smoothstep(0.0, 0.22, 1.0 - t)
        let envelope = min(startTaper, endTaper)

        // 双重饱满波腹：上弧蓄势 + 中段下行顿笔丰盈
        let primarySwell = exp(-pow((t - 0.48) / 0.24, 2.0))
        let entrySwell = 0.48 * exp(-pow((t - 0.21) / 0.15, 2.0))
        let swell = min(1.0, pow(primarySwell + entrySwell, 1.15))

        let minTip: CGFloat = 0.45
        let lowBase: CGFloat = 2.6 - pressure * 1.45
        let highPeak: CGFloat = 3.8 + pressure * 5.0
        let width = lowBase + (highPeak - lowBase) * swell
        return minTip + (width - minTip) * envelope
    }

    // MARK: - 封闭抗锯齿可变宽度丝带（二次平滑边缘 + 一体化半圆封帽）

    private func drawSmoothVariableRibbon(
        in context: inout GraphicsContext,
        samples: [CurveSample],
        color: Color,
        halfWidth: (CurveSample) -> CGFloat
    ) {
        let n = samples.count
        guard n >= 3 else { return }

        var halfWidths: [CGFloat] = []
        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        halfWidths.reserveCapacity(n)
        leftEdge.reserveCapacity(n)
        rightEdge.reserveCapacity(n)

        for s in samples {
            let hw = max(0.30, halfWidth(s))
            halfWidths.append(hw)
            leftEdge.append(CGPoint(x: s.point.x + s.normal.x * hw, y: s.point.y + s.normal.y * hw))
            rightEdge.append(CGPoint(x: s.point.x - s.normal.x * hw, y: s.point.y - s.normal.y * hw))
        }

        var ribbon = Path()
        ribbon.move(to: leftEdge[0])

        // 1. 左侧边缘：二次贝塞尔中点平滑插值（彻底消除折线棱角）
        for i in 1..<(n - 1) {
            let curr = leftEdge[i]
            let next = leftEdge[i + 1]
            let mid = CGPoint(x: (curr.x + next.x) * 0.5, y: (curr.y + next.y) * 0.5)
            ribbon.addQuadCurve(to: mid, control: curr)
        }
        ribbon.addLine(to: leftEdge[n - 1])

        // 2. 终点一体化半圆封帽（沿 +tangent 外凸，从 +normal 平滑过渡到 -normal）
        let last = samples[n - 1]
        let endR = halfWidths[n - 1]
        let capSteps = 8
        for step in 1...capSteps {
            let theta = CGFloat(step) / CGFloat(capSteps) * .pi
            let c = cos(theta)
            let sn = sin(theta)
            let p = CGPoint(
                x: last.point.x + (last.normal.x * c + last.tangent.x * sn) * endR,
                y: last.point.y + (last.normal.y * c + last.tangent.y * sn) * endR
            )
            ribbon.addLine(to: p)
        }

        // 3. 右侧边缘回程：二次贝塞尔中点平滑插值
        for i in stride(from: n - 2, through: 1, by: -1) {
            let curr = rightEdge[i]
            let prev = rightEdge[i - 1]
            let mid = CGPoint(x: (curr.x + prev.x) * 0.5, y: (curr.y + prev.y) * 0.5)
            ribbon.addQuadCurve(to: mid, control: curr)
        }
        ribbon.addLine(to: rightEdge[0])

        // 4. 起点一体化半圆封帽（沿 -tangent 外凸，从 -normal 平滑过渡到 +normal）
        let first = samples[0]
        let startR = halfWidths[0]
        for step in 1...capSteps {
            let theta = CGFloat(step) / CGFloat(capSteps) * .pi
            let c = cos(theta)
            let sn = sin(theta)
            let p = CGPoint(
                x: first.point.x + (-first.normal.x * c - first.tangent.x * sn) * startR,
                y: first.point.y + (-first.normal.y * c - first.tangent.y * sn) * startR
            )
            ribbon.addLine(to: p)
        }

        ribbon.closeSubpath()
        context.fill(ribbon, with: .color(color))
    }

    private func drawBrushDryTipHighlight(in context: inout GraphicsContext, samples: [CurveSample]) {
        guard pressureSensitivity > 0.25 else { return }
        let tailStart = Int(Double(samples.count) * 0.78)
        guard tailStart < samples.count - 2 else { return }
        let tailSamples = Array(samples[tailStart...])
        var whisker = Path()
        for (idx, s) in tailSamples.enumerated() {
            let localT = CGFloat(idx) / CGFloat(max(1, tailSamples.count - 1))
            let offset = (0.85 - localT * 0.55) * 1.15
            let p = CGPoint(x: s.point.x + s.normal.x * offset, y: s.point.y + s.normal.y * offset)
            if idx == 0 { whisker.move(to: p) } else { whisker.addLine(to: p) }
        }
        context.stroke(
            whisker,
            with: .color(strokeColor.opacity(0.28 * pressureSensitivity)),
            style: StrokeStyle(lineWidth: 0.75, lineCap: .round, lineJoin: .round)
        )
    }

    // MARK: - 标准型铅笔精细有机石墨颗粒 S 曲线

    private func drawPencilGraphiteCurve(in context: inout GraphicsContext, samples: [CurveSample]) {
        // 1. 柔和收锋的半透明石墨雾面底层丝带
        drawSmoothVariableRibbon(
            in: &context,
            samples: samples,
            color: strokeColor.opacity(0.22),
            halfWidth: { s in
                let endFade = min(smoothstep(0.0, 0.12, s.t), smoothstep(0.0, 0.12, 1.0 - s.t))
                return 1.0 + 1.85 * endFade
            }
        )

        // 2. 极细石墨核心柔光脊
        let corePath = smoothCenterlinePath(samples: samples)
        context.stroke(
            corePath,
            with: .color(strokeColor.opacity(0.26)),
            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
        )

        // 3. 多层精细有机微粒石墨纹理（细腻微粒半径 0.26–0.64 pt + 高斯边缘衰减，告别大圆点噪点）
        let halfBand: CGFloat = 3.2
        for (idx, s) in samples.enumerated() {
            let edgeFade = min(smoothstep(0.0, 0.10, s.t), smoothstep(0.0, 0.10, 1.0 - s.t))
            let grainCount = 11
            for g in 0..<grainCount {
                let r1 = Self.hash(idx * 53 + g * 23 + 7)
                let r2 = Self.hash(idx * 89 + g * 37 + 13)
                let r3 = Self.hash(idx * 113 + g * 47 + 29)
                let r4 = Self.hash(idx * 131 + g * 61 + 41)

                let signed = (r1 - 0.5) * 2.0
                // 钟形聚集分布：中心致密、边缘自然散落
                let radial = signed * abs(signed) * 0.58 + signed * 0.42
                if abs(radial) > 0.74 && r2 < 0.48 { continue }

                let offset = radial * halfBand * (0.42 + 0.58 * edgeFade)
                let along = (r2 - 0.5) * 1.6
                let px = s.point.x + s.normal.x * offset + s.tangent.x * along
                let py = s.point.y + s.normal.y * offset + s.tangent.y * along

                // 细腻微粒（核心略实、边缘更细微）
                let radius = (0.26 + r3 * 0.36) * (1.0 - abs(radial) * 0.28)
                let alpha = (0.26 + 0.58 * (1.0 - abs(radial) * 0.70)) * (0.38 + 0.62 * edgeFade) * (0.75 + 0.25 * r4)
                let rect = CGRect(x: px - radius, y: py - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(strokeColor.opacity(alpha)))
            }
        }
    }

    private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(max((x - edge0) / max(0.0001, edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func hash(_ seed: Int) -> CGFloat {
        var x = UInt32(truncatingIfNeeded: seed &* 747796405 &+ 2891336453)
        x = ((x >> ((x >> 28) &+ 4)) ^ x) &* 277803737
        x = (x >> 22) ^ x
        return CGFloat(x % 10000) / 10000.0
    }
}
