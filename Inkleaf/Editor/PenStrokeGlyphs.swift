import SwiftUI

/// #149 顶部悬浮暗色胶囊条使用的笔触图标集合：
/// - 书写笔族（钢笔 / 圆珠笔 / 画笔）：3 档线条粗细图标（细线 / 中线 / 粗线），并兼容虚线/点线样式；
/// - 标准型铅笔：3 档带石墨颗粒质感的斜向笔触条；
/// - 荧光笔：3 档不同直径的实心圆点。
struct PenWidthSlotGlyph: View {
    let penKind: PenKind
    let slotIndex: Int
    var strokeStyle: InkStrokeStyle = .solid
    var isSelected: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var clampedIndex: Int { min(max(0, slotIndex), 2) }
    private var inkOpacity: Double { isSelected ? 0.98 : 0.76 }
    private var strokeBaseColor: Color {
        colorScheme == .dark ? .white : Color(red: 0.16, green: 0.18, blue: 0.23)
    }

    var body: some View {
        switch penKind {
        case .marker:
            highlighterDot
        case .pencil:
            PencilGraphiteStrokeGlyph(
                thickness: [2.4, 4.1, 6.2][clampedIndex],
                opacity: inkOpacity
            )
            .frame(width: 18, height: 14)
        case .pen, .ballpoint, .brush:
            writingLineGlyph
        }
    }

    private var highlighterDot: some View {
        let diameter: CGFloat = [7.5, 11.5, 15.5][clampedIndex]
        return Circle()
            .fill(strokeBaseColor.opacity(inkOpacity))
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var writingLineGlyph: some View {
        let lineWidth: CGFloat = [1.8, 3.1, 4.9][clampedIndex]
        if strokeStyle == .solid {
            Canvas { context, size in
                var path = Path()
                let insetX: CGFloat = 2.5
                let insetY: CGFloat = 3.2
                // 略微向右上扬起的 3 档线宽笔触，与 GoodNotes 胶囊条视觉一致
                path.move(to: CGPoint(x: insetX, y: size.height - insetY))
                path.addLine(to: CGPoint(x: size.width - insetX, y: insetY))
                context.stroke(
                    path,
                    with: .color(strokeBaseColor.opacity(inkOpacity)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
            .frame(width: 18, height: 14)
            .accessibilityHidden(true)
        } else {
            StrokeStylePreviewGlyph(
                style: strokeStyle,
                color: strokeBaseColor.opacity(inkOpacity),
                lineWidth: lineWidth,
                isTexturedPencil: false
            )
            .frame(width: 18, height: 12)
        }
    }
}

/// 标准型铅笔专属：3 档带细腻石墨颗粒质感的笔触条（确定性伪随机分布，无闪烁，深浅色自适应）。
struct PencilGraphiteStrokeGlyph: View {
    let thickness: CGFloat
    var opacity: Double = 0.92
    @Environment(\.colorScheme) private var colorScheme

    private var strokeBaseColor: Color {
        colorScheme == .dark ? .white : Color(red: 0.16, green: 0.18, blue: 0.23)
    }

    var body: some View {
        Canvas { context, size in
            let start = CGPoint(x: 2.5, y: size.height - 3.2)
            let end = CGPoint(x: size.width - 2.5, y: 3.2)
            let dx = end.x - start.x
            let dy = end.y - start.y
            let length = max(1, hypot(dx, dy))
            let nx = -dy / length
            let ny = dx / length

            // 底层半透明石墨芯底带
            var basePath = Path()
            basePath.move(to: start)
            basePath.addLine(to: end)
            context.stroke(
                basePath,
                with: .color(strokeBaseColor.opacity(opacity * 0.42)),
                style: StrokeStyle(lineWidth: thickness, lineCap: .round)
            )

            // 确定性石墨颗粒噪点
            let steps = Int(length * 2.4)
            let bandSamples = max(3, Int(thickness * 1.4))
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(max(1, steps))
                let cx = start.x + dx * t
                let cy = start.y + dy * t
                for j in 0..<bandSamples {
                    let h1 = Self.hash(i * 31 + j * 17)
                    let h2 = Self.hash(i * 53 + j * 29 + 7)
                    let h3 = Self.hash(i * 71 + j * 41 + 13)
                    // 越靠近边缘颗粒越稀疏
                    let offsetRatio = (h1 - 0.5) * 2.0
                    if abs(offsetRatio) > 0.72 && h2 < 0.45 { continue }
                    let offset = offsetRatio * (thickness * 0.52)
                    let jitterAlong = (h2 - 0.5) * 1.1
                    let px = cx + nx * offset + (dx / length) * jitterAlong
                    let py = cy + ny * offset + (dy / length) * jitterAlong
                    let dotR = 0.48 + h3 * 0.62
                    let dotAlpha = opacity * (0.45 + 0.55 * (1.0 - abs(offsetRatio) * 0.6))
                    let rect = CGRect(x: px - dotR, y: py - dotR, width: dotR * 2, height: dotR * 2)
                    context.fill(Path(ellipseIn: rect), with: .color(strokeBaseColor.opacity(dotAlpha)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private static func hash(_ seed: Int) -> CGFloat {
        var x = UInt32(truncatingIfNeeded: seed &* 747796405 &+ 2891336453)
        x = ((x >> ((x >> 28) &+ 4)) ^ x) &* 277803737
        x = (x >> 22) ^ x
        return CGFloat(x % 10000) / 10000.0
    }
}

/// 笔具 Popover 顶部三宫格笔型切换卡片专用的精简矢量图标（钢笔 / 圆珠笔 / 画笔）。
/// 选中态呈现现代强调蓝，未选中态随深浅色自适应。
struct PenPopoverTypeIcon: View {
    let kind: PenKind
    let isSelected: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var accentColor: Color {
        if isSelected {
            return colorScheme == .dark
                ? Color(red: 0.30, green: 0.66, blue: 1.0)
                : Color(red: 0.08, green: 0.46, blue: 0.96)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.72)
            : Color(red: 0.24, green: 0.27, blue: 0.33).opacity(0.78)
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(-35))
            context.translateBy(x: -side / 2, y: -side / 2)

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y * side) }
            let lw = max(1.4, side * 0.068)
            let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)

            switch kind {
            case .pen:
                // 经典万年钢笔尖：菱形外扩笔片 + 中缝 + 呼吸圆孔 + 笔颈
                var nib = Path()
                nib.move(to: pt(0.50, 0.08))
                nib.addLine(to: pt(0.76, 0.44))
                nib.addLine(to: pt(0.64, 0.72))
                nib.addLine(to: pt(0.36, 0.72))
                nib.addLine(to: pt(0.24, 0.44))
                nib.closeSubpath()
                if isSelected {
                    context.fill(nib, with: .color(accentColor.opacity(0.22)))
                }
                context.stroke(nib, with: .color(accentColor), style: style)

                var slit = Path()
                slit.move(to: pt(0.50, 0.10))
                slit.addLine(to: pt(0.50, 0.44))
                context.stroke(slit, with: .color(accentColor), style: StrokeStyle(lineWidth: lw * 0.85, lineCap: .round))

                let r = side * 0.065
                let hole = CGRect(x: 0.50 * side - r, y: 0.48 * side - r, width: r * 2, height: r * 2)
                context.fill(Path(ellipseIn: hole), with: .color(accentColor))

                var collar = Path()
                collar.move(to: pt(0.36, 0.72))
                collar.addLine(to: pt(0.36, 0.92))
                collar.addLine(to: pt(0.64, 0.92))
                collar.addLine(to: pt(0.64, 0.72))
                context.stroke(collar, with: .color(accentColor), style: style)

            case .ballpoint:
                // 流畅锥形圆珠笔：细锐笔尖 + 颈环 + 直笔身
                var cone = Path()
                cone.move(to: pt(0.50, 0.09))
                cone.addLine(to: pt(0.66, 0.44))
                cone.addLine(to: pt(0.66, 0.92))
                cone.addLine(to: pt(0.34, 0.92))
                cone.addLine(to: pt(0.34, 0.44))
                cone.closeSubpath()
                if isSelected {
                    context.fill(cone, with: .color(accentColor.opacity(0.18)))
                }
                context.stroke(cone, with: .color(accentColor), style: style)

                var tip = Path()
                tip.move(to: pt(0.50, 0.09))
                tip.addLine(to: pt(0.58, 0.28))
                tip.addLine(to: pt(0.42, 0.28))
                tip.closeSubpath()
                context.fill(tip, with: .color(accentColor))

                var ring = Path()
                ring.move(to: pt(0.34, 0.45))
                ring.addLine(to: pt(0.66, 0.45))
                context.stroke(ring, with: .color(accentColor), style: StrokeStyle(lineWidth: lw * 0.9, lineCap: .round))

            case .brush:
                // 柔润毛笔/水彩画笔：水滴状毛锋 + 金属箍环 + 笔杆
                var tuft = Path()
                tuft.move(to: pt(0.50, 0.07))
                tuft.addCurve(to: pt(0.66, 0.48), control1: pt(0.68, 0.22), control2: pt(0.72, 0.36))
                tuft.addLine(to: pt(0.34, 0.48))
                tuft.addCurve(to: pt(0.50, 0.07), control1: pt(0.28, 0.36), control2: pt(0.32, 0.22))
                tuft.closeSubpath()
                context.fill(tuft, with: .color(accentColor.opacity(isSelected ? 0.90 : 0.72)))
                context.stroke(tuft, with: .color(accentColor), style: style)

                var ferrule = Path()
                ferrule.addRect(CGRect(x: 0.35 * side, y: 0.48 * side, width: 0.30 * side, height: 0.14 * side))
                context.stroke(ferrule, with: .color(accentColor), style: style)

                var handle = Path()
                handle.move(to: pt(0.36, 0.62))
                handle.addLine(to: pt(0.39, 0.93))
                handle.addLine(to: pt(0.61, 0.93))
                handle.addLine(to: pt(0.64, 0.62))
                context.stroke(handle, with: .color(accentColor), style: style)

            default:
                PenNibIllustration(kind: kind, inkColor: accentColor, isSelected: isSelected)
                    .frame(width: side, height: side)
            }
        }
        .accessibilityHidden(true)
    }
}
