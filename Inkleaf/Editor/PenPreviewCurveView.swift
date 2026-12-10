import SwiftUI

/// #150 GoodNotes 风格实时白色 S 型笔迹预览曲线。
///
/// 按笔种实时响应滑块参数变化：
/// - 钢笔（`.pen`）：优雅 S 曲线，起收笔带笔尖收锋，中段随「笔尖」「压力灵敏度」「笔尖扁平度」「画笔稳定性」实时变化；
/// - 圆珠笔（`.ballpoint`）：均匀等宽白色 S 曲线；
/// - 画笔（`.brush`）：高对比度粗细变化的毛笔/水彩感白色 S 曲线，随「压力灵敏度」实时变化；
/// - 标准型铅笔（`.pencil`）：带细腻石墨颗粒噪点纹理的 S 曲线。
struct PenPreviewCurveView: View {
    let kind: PenKind
    var tipSharpness: Double = 0.50
    var pressureSensitivity: Double = 0.50
    var tipFlatness: Double = 0.0
    var stabilization: Double = 0.0

    var body: some View {
        Canvas { context, size in
            let samples = sampleSCurve(in: size, count: 140)
            guard samples.count >= 2 else { return }

            switch kind {
            case .pen:
                drawVariableRibbon(
                    in: &context,
                    samples: samples,
                    color: .white,
                    halfWidth: { sample in
                        fountainHalfWidth(sample: sample)
                    }
                )
            case .ballpoint:
                var path = Path()
                path.move(to: samples[0].point)
                for s in samples.dropFirst() {
                    path.addLine(to: s.point)
                }
                context.stroke(
                    path,
                    with: .color(.white.opacity(0.96)),
                    style: StrokeStyle(lineWidth: 4.4, lineCap: .round, lineJoin: .round)
                )
            case .brush:
                // 柔和外缘晕染层 + 核心高对比度压感笔触
                drawVariableRibbon(
                    in: &context,
                    samples: samples,
                    color: .white.opacity(0.24),
                    halfWidth: { sample in
                        brushHalfWidth(sample: sample) * 1.18
                    }
                )
                drawVariableRibbon(
                    in: &context,
                    samples: samples,
                    color: .white.opacity(0.96),
                    halfWidth: { sample in
                        brushHalfWidth(sample: sample)
                    }
                )
            case .pencil:
                drawPencilGraphiteCurve(in: &context, samples: samples)
            case .marker:
                var path = Path()
                path.move(to: samples[0].point)
                for s in samples.dropFirst() {
                    path.addLine(to: s.point)
                }
                context.stroke(
                    path,
                    with: .color(.white.opacity(0.65)),
                    style: StrokeStyle(lineWidth: 11, lineCap: .butt, lineJoin: .round)
                )
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 76)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.title)笔迹预览曲线")
        .accessibilityIdentifier("penPopover.previewCurve.\(kind.rawValue)")
    }

    // MARK: - S 型样条采样

    private struct CurveSample {
        let t: CGFloat
        let point: CGPoint
        let tangent: CGPoint
        let normal: CGPoint
    }

    private func sampleSCurve(in size: CGSize, count: Int) -> [CurveSample] {
        let padX = max(24, size.width * 0.11)
        let spanX = max(40, size.width - padX * 2)
        let midY = size.height * 0.50
        let ampY = min(22, size.height * 0.30)
        // 稳定性越低时附加极轻微的手绘自然波动，调节稳定性滑块时肉眼可见平滑收敛
        let wobbleAmp: CGFloat = CGFloat(max(0, 1.0 - stabilization)) * 0.9

        var points: [CGPoint] = []
        points.reserveCapacity(count + 1)

        for i in 0...count {
            let t = CGFloat(i) / CGFloat(count)
            // 舒展的双弧 S 曲线：左起优雅上扬，中段倾斜下行，右侧柔顺回勾
            let x = padX + spanX * t
            let baseWave = sin(t * .pi * 2.0 - .pi * 0.08) * ampY
            let microWobble = sin(t * .pi * 13.0) * wobbleAmp * sin(t * .pi)
            let y = midY - baseWave + microWobble
            points.append(CGPoint(x: x, y: y))
        }

        var result: [CurveSample] = []
        result.reserveCapacity(points.count)
        for i in 0..<points.count {
            let prev = points[max(0, i - 1)]
            let next = points[min(points.count - 1, i + 1)]
            let dx = next.x - prev.x
            let dy = next.y - prev.y
            let len = max(0.0001, hypot(dx, dy))
            let tx = dx / len
            let ty = dy / len
            result.append(CurveSample(
                t: CGFloat(i) / CGFloat(count),
                point: points[i],
                tangent: CGPoint(x: tx, y: ty),
                normal: CGPoint(x: -ty, y: tx)
            ))
        }
        return result
    }

    // MARK: - 钢笔 / 画笔可变宽度丝带绘制

    private func fountainHalfWidth(sample: CurveSample) -> CGFloat {
        let t = sample.t
        let sharp = CGFloat(tipSharpness)
        let pressure = CGFloat(pressureSensitivity)
        let flatness = CGFloat(tipFlatness)

        // 起收笔收锋（由「笔尖」控制收锋长度与锐度）
        let taperSpan: CGFloat = 0.10 + sharp * 0.16
        let startTaper = smoothstep(0.0, taperSpan, t)
        let endTaper = smoothstep(0.0, taperSpan, 1.0 - t)
        let endEnvelope = min(startTaper, endTaper)
        let minTip = max(0.35, 1.4 - sharp * 1.05)

        // 中段压感变化（在波峰与波谷拐点处自然加压）
        let pressureWave = 0.5 + 0.5 * sin(t * .pi * 2.0 - .pi * 0.35)
        let pressureFactor = (1.0 - pressure * 0.55) + pressure * 1.15 * pressureWave

        // 笔尖扁平度：0 = 圆头（各方向等宽），1 = 扁头（按 38° 书法扁笔角度随切线方向剧烈变化）
        let nibAngle: CGFloat = .pi * 0.21
        let cross = abs(sample.tangent.x * sin(nibAngle) - sample.tangent.y * cos(nibAngle))
        let flatFactor = (1.0 - flatness) + flatness * (0.38 + 1.18 * cross)

        let baseHalf: CGFloat = 2.65
        let modulated = baseHalf * pressureFactor * flatFactor
        return minTip + (modulated - minTip) * endEnvelope
    }

    private func brushHalfWidth(sample: CurveSample) -> CGFloat {
        let t = sample.t
        let pressure = CGFloat(pressureSensitivity)

        // 高对比度水彩/毛笔压感曲线：起笔细入、下压饱满、回锋收尖
        let startTaper = smoothstep(0.0, 0.16, t)
        let endTaper = smoothstep(0.0, 0.20, 1.0 - t)
        let envelope = min(startTaper, endTaper)

        let swell = pow(0.5 + 0.5 * sin(t * .pi * 2.0 - .pi * 0.25), 1.35)
        let minWidth: CGFloat = 0.7
        let lowBase: CGFloat = 2.8 - pressure * 1.75
        let highPeak: CGFloat = 3.8 + pressure * 5.2
        let width = lowBase + (highPeak - lowBase) * swell
        return minWidth + (width - minWidth) * envelope
    }

    private func drawVariableRibbon(
        in context: inout GraphicsContext,
        samples: [CurveSample],
        color: Color,
        halfWidth: (CurveSample) -> CGFloat
    ) {
        var leftEdge: [CGPoint] = []
        var rightEdge: [CGPoint] = []
        leftEdge.reserveCapacity(samples.count)
        rightEdge.reserveCapacity(samples.count)

        for s in samples {
            let hw = max(0.3, halfWidth(s))
            leftEdge.append(CGPoint(x: s.point.x + s.normal.x * hw, y: s.point.y + s.normal.y * hw))
            rightEdge.append(CGPoint(x: s.point.x - s.normal.x * hw, y: s.point.y - s.normal.y * hw))
        }

        var ribbon = Path()
        guard let firstLeft = leftEdge.first else { return }
        ribbon.move(to: firstLeft)
        for p in leftEdge.dropFirst() {
            ribbon.addLine(to: p)
        }
        for p in rightEdge.reversed() {
            ribbon.addLine(to: p)
        }
        ribbon.closeSubpath()
        context.fill(ribbon, with: .color(color))

        // 柔和圆帽封口
        if let first = samples.first {
            let r = max(0.35, halfWidth(first))
            context.fill(
                Path(ellipseIn: CGRect(x: first.point.x - r, y: first.point.y - r, width: r * 2, height: r * 2)),
                with: .color(color)
            )
        }
        if let last = samples.last {
            let r = max(0.35, halfWidth(last))
            context.fill(
                Path(ellipseIn: CGRect(x: last.point.x - r, y: last.point.y - r, width: r * 2, height: r * 2)),
                with: .color(color)
            )
        }
    }

    // MARK: - 标准型铅笔石墨颗粒 S 曲线

    private func drawPencilGraphiteCurve(in context: inout GraphicsContext, samples: [CurveSample]) {
        // 底层极淡石墨雾面芯
        var core = Path()
        core.move(to: samples[0].point)
        for s in samples.dropFirst() {
            core.addLine(to: s.point)
        }
        context.stroke(
            core,
            with: .color(.white.opacity(0.26)),
            style: StrokeStyle(lineWidth: 5.4, lineCap: .round, lineJoin: .round)
        )

        // 确定性多层石墨颗粒噪点
        let halfBand: CGFloat = 3.6
        for (idx, s) in samples.enumerated() {
            let edgeFade = min(smoothstep(0.0, 0.08, s.t), smoothstep(0.0, 0.08, 1.0 - s.t))
            let grainCount = 9
            for g in 0..<grainCount {
                let r1 = Self.hash(idx * 47 + g * 19 + 3)
                let r2 = Self.hash(idx * 83 + g * 31 + 11)
                let r3 = Self.hash(idx * 109 + g * 43 + 23)
                let signed = (r1 - 0.5) * 2.0
                // 高斯近似：中心密实，边缘散落颗粒
                let radial = signed * abs(signed) * 0.55 + signed * 0.45
                if abs(radial) > 0.72 && r2 < 0.42 { continue }
                let offset = radial * halfBand * (0.45 + 0.55 * edgeFade)
                let along = (r2 - 0.5) * 1.8
                let px = s.point.x + s.normal.x * offset + s.tangent.x * along
                let py = s.point.y + s.normal.y * offset + s.tangent.y * along
                let radius = 0.55 + r3 * 0.75
                let alpha = (0.35 + 0.60 * (1.0 - abs(radial) * 0.65)) * (0.4 + 0.6 * edgeFade)
                let rect = CGRect(x: px - radius, y: py - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(alpha)))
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
