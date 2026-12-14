import SwiftUI

/// #169 顶部悬浮胶囊条使用的笔触粗细图标集合：
/// - 书写笔族（钢笔 / 圆珠笔 / 画笔）：GoodNotes 6 风格 3 档水平圆头笔触线（细 1.6 pt / 中 3.0 pt / 粗 4.8 pt），并兼容虚线/点线样式；
/// - 标准型铅笔：3 档细腻柔和的水平石墨质感条（清晰区分细 / 中 / 粗，无杂乱黑块）；
/// - 荧光笔：3 档比例克制的实心圆点。
struct PenWidthSlotGlyph: View {
    let penKind: PenKind
    let slotIndex: Int
    var strokeStyle: InkStrokeStyle = .solid
    var isSelected: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var clampedIndex: Int { min(max(0, slotIndex), 2) }
    private var inkOpacity: Double { isSelected ? 0.96 : 0.72 }
    private var strokeBaseColor: Color {
        colorScheme == .dark ? .white : Color(red: 0.14, green: 0.16, blue: 0.22)
    }

    var body: some View {
        switch penKind {
        case .marker:
            highlighterDot
        case .pencil:
            PencilGraphiteStrokeGlyph(
                thickness: [1.9, 3.3, 5.0][clampedIndex],
                opacity: inkOpacity
            )
            .frame(width: 19, height: 14)
        case .pen, .ballpoint, .brush:
            writingLineGlyph
        }
    }

    private var highlighterDot: some View {
        let diameter: CGFloat = [6.8, 10.6, 14.8][clampedIndex]
        return Circle()
            .fill(strokeBaseColor.opacity(inkOpacity))
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var writingLineGlyph: some View {
        let lineWidth: CGFloat = [1.6, 3.0, 4.8][clampedIndex]
        if strokeStyle == .solid {
            Canvas { context, size in
                let halfStroke = lineWidth * 0.5
                let insetX = max(1.2, halfStroke + 0.6)
                let midY = size.height * 0.5
                var path = Path()
                path.move(to: CGPoint(x: insetX, y: midY))
                path.addLine(to: CGPoint(x: size.width - insetX, y: midY))
                context.stroke(
                    path,
                    with: .color(strokeBaseColor.opacity(inkOpacity)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
            .frame(width: 19, height: 14)
            .accessibilityHidden(true)
        } else {
            StrokeStylePreviewGlyph(
                style: strokeStyle,
                color: strokeBaseColor.opacity(inkOpacity),
                lineWidth: min(lineWidth, 3.6),
                isTexturedPencil: false
            )
            .frame(width: 19, height: 14)
        }
    }
}

/// 标准型铅笔专属：3 档细腻柔和的水平石墨质感条（确定性微粒分布，清晰区分细/中/粗，深浅色自适应）。
struct PencilGraphiteStrokeGlyph: View {
    let thickness: CGFloat
    var opacity: Double = 0.92
    @Environment(\.colorScheme) private var colorScheme

    private var strokeBaseColor: Color {
        colorScheme == .dark ? .white : Color(red: 0.14, green: 0.16, blue: 0.22)
    }

    var body: some View {
        Canvas { context, size in
            let insetX = max(1.8, thickness * 0.5 + 0.6)
            let midY = size.height * 0.5
            let startX = insetX
            let endX = size.width - insetX
            let length = max(1, endX - startX)

            // 1. 柔和半透明水平石墨底带
            var basePath = Path()
            basePath.move(to: CGPoint(x: startX, y: midY))
            basePath.addLine(to: CGPoint(x: endX, y: midY))
            context.stroke(
                basePath,
                with: .color(strokeBaseColor.opacity(opacity * 0.34)),
                style: StrokeStyle(lineWidth: thickness, lineCap: .round)
            )

            // 2. 极细石墨芯主脊（保证细/中/粗三档一眼可辨）
            context.stroke(
                basePath,
                with: .color(strokeBaseColor.opacity(opacity * 0.42)),
                style: StrokeStyle(lineWidth: max(0.8, thickness * 0.46), lineCap: .round)
            )

            // 3. 细腻有机微粒石墨纹理（小粒径 + 边缘自然衰减，告别杂乱大黑块）
            let steps = Int(length * 2.6)
            let bandSamples = max(3, Int(thickness * 1.5))
            let halfBand = thickness * 0.48
            for i in 0...steps {
                let t = CGFloat(i) / CGFloat(max(1, steps))
                let cx = startX + length * t
                // 两端极柔和收口
                let endFade = min(min(t * 7.0, 1.0), min((1.0 - t) * 7.0, 1.0))
                for j in 0..<bandSamples {
                    let h1 = Self.hash(i * 37 + j * 19 + 5)
                    let h2 = Self.hash(i * 59 + j * 31 + 11)
                    let h3 = Self.hash(i * 73 + j * 43 + 17)
                    let signed = (h1 - 0.5) * 2.0
                    let radial = signed * abs(signed) * 0.45 + signed * 0.55
                    if abs(radial) > 0.78 && h2 < 0.50 { continue }
                    let px = cx + (h2 - 0.5) * 0.9
                    let py = midY + radial * halfBand * (0.55 + 0.45 * endFade)
                    let dotR = 0.28 + h3 * 0.34
                    let dotAlpha = opacity * (0.32 + 0.50 * (1.0 - abs(radial) * 0.65)) * (0.45 + 0.55 * endFade)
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

/// #169 钢笔 / 圆珠笔 / 画笔统一精致矢量图形渲染器。
///
/// 在归一化 `[0, 1] × [0, 1]` 坐标系内绘制朝上笔尖（`y = 0.06` 笔尖 → `y = 0.94` 笔身），
/// 供顶部悬浮二级工具栏（`PenNibIllustration`）与笔具 Popover 顶部三张切换卡片（`PenPopoverTypeIcon`）共用，
/// 保持三支书写笔的视觉家族比例、线条粗细与细节层次完全一致。
enum WritingPenVectorRenderer {
    struct Palette {
        let outline: Color
        let primaryFill: Color
        let secondaryFill: Color
        let accent: Color
        let highlight: Color
        let isSelected: Bool
    }

    static func draw(
        kind: PenKind,
        in context: inout GraphicsContext,
        side: CGFloat,
        palette: Palette
    ) {
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: x * side, y: y * side)
        }

        let lw = max(1.15, side * 0.056)
        let fineLW = max(0.85, lw * 0.72)
        let strokeStyle = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)
        let fineStyle = StrokeStyle(lineWidth: fineLW, lineCap: .round, lineJoin: .round)

        switch kind {
        case .pen:
            drawFountainPen(in: &context, side: side, pt: pt, palette: palette, strokeStyle: strokeStyle, fineStyle: fineStyle)
        case .ballpoint:
            drawBallpointPen(in: &context, side: side, pt: pt, palette: palette, strokeStyle: strokeStyle, fineStyle: fineStyle)
        case .brush:
            drawBrushPen(in: &context, side: side, pt: pt, palette: palette, strokeStyle: strokeStyle, fineStyle: fineStyle)
        default:
            break
        }
    }

    // MARK: - 钢笔（Fountain Pen）：弧面菱形金属笔尖 + 清晰中缝 + 中央气孔 + 笔颈肩线

    private static func drawFountainPen(
        in context: inout GraphicsContext,
        side: CGFloat,
        pt: (CGFloat, CGFloat) -> CGPoint,
        palette: Palette,
        strokeStyle: StrokeStyle,
        fineStyle: StrokeStyle
    ) {
        // 1. 笔颈与笔握底座
        var grip = Path()
        grip.move(to: pt(0.35, 0.70))
        grip.addLine(to: pt(0.65, 0.70))
        grip.addLine(to: pt(0.67, 0.78))
        grip.addLine(to: pt(0.63, 0.93))
        grip.addLine(to: pt(0.37, 0.93))
        grip.addLine(to: pt(0.33, 0.78))
        grip.closeSubpath()

        context.fill(
            grip,
            with: .linearGradient(
                Gradient(colors: [
                    palette.isSelected ? palette.accent.opacity(0.88) : palette.secondaryFill,
                    palette.isSelected ? palette.accent.opacity(0.58) : palette.secondaryFill.opacity(0.65)
                ]),
                startPoint: pt(0.33, 0.70),
                endPoint: pt(0.67, 0.93)
            )
        )
        context.stroke(grip, with: .color(palette.outline), style: strokeStyle)

        // 笔颈肩部装饰细线
        var shoulder = Path()
        shoulder.move(to: pt(0.34, 0.78))
        shoulder.addLine(to: pt(0.66, 0.78))
        context.stroke(shoulder, with: .color(palette.outline.opacity(0.75)), style: fineStyle)

        // 2. 标志性微弧菱形金属笔尖（柔顺贝塞尔肩翼，告别生硬折线）
        var nib = Path()
        nib.move(to: pt(0.50, 0.06))
        nib.addCurve(to: pt(0.79, 0.43), control1: pt(0.61, 0.19), control2: pt(0.75, 0.32))
        nib.addCurve(to: pt(0.65, 0.70), control1: pt(0.77, 0.54), control2: pt(0.70, 0.63))
        nib.addLine(to: pt(0.35, 0.70))
        nib.addCurve(to: pt(0.21, 0.43), control1: pt(0.30, 0.63), control2: pt(0.23, 0.54))
        nib.addCurve(to: pt(0.50, 0.06), control1: pt(0.25, 0.32), control2: pt(0.39, 0.19))
        nib.closeSubpath()

        context.fill(
            nib,
            with: .linearGradient(
                Gradient(colors: [
                    palette.primaryFill,
                    palette.secondaryFill
                ]),
                startPoint: pt(0.26, 0.14),
                endPoint: pt(0.76, 0.68)
            )
        )
        context.stroke(nib, with: .color(palette.outline), style: strokeStyle)

        // 3. 笔尖中缝
        var slit = Path()
        slit.move(to: pt(0.50, 0.09))
        slit.addLine(to: pt(0.50, 0.41))
        context.stroke(slit, with: .color(palette.outline), style: fineStyle)

        // 4. 中央气孔圆点
        let holeR = max(1.15, side * 0.056)
        let holeRect = CGRect(
            x: 0.50 * side - holeR,
            y: 0.46 * side - holeR,
            width: holeR * 2,
            height: holeR * 2
        )
        context.fill(Path(ellipseIn: holeRect), with: .color(palette.isSelected ? palette.accent : palette.outline))
        context.stroke(Path(ellipseIn: holeRect), with: .color(palette.outline), style: fineStyle)

        // 5. 金属笔片左侧微高光
        if palette.isSelected {
            var sheen = Path()
            sheen.move(to: pt(0.42, 0.24))
            sheen.addQuadCurve(to: pt(0.31, 0.45), control: pt(0.34, 0.34))
            context.stroke(sheen, with: .color(palette.highlight), style: fineStyle)
        }
    }

    // MARK: - 圆珠笔（Ballpoint Pen）：流线锥形金属笔头 + 微圆滚珠 + 简洁装饰环

    private static func drawBallpointPen(
        in context: inout GraphicsContext,
        side: CGFloat,
        pt: (CGFloat, CGFloat) -> CGPoint,
        palette: Palette,
        strokeStyle: StrokeStyle,
        fineStyle: StrokeStyle
    ) {
        // 1. 笔尖微圆滚珠
        let ballR = max(1.0, side * 0.040)
        let ballRect = CGRect(
            x: 0.50 * side - ballR,
            y: 0.095 * side - ballR,
            width: ballR * 2,
            height: ballR * 2
        )
        context.fill(Path(ellipseIn: ballRect), with: .color(palette.accent))
        context.stroke(Path(ellipseIn: ballRect), with: .color(palette.outline), style: fineStyle)

        // 2. 流线型锥形笔头 + 干练直笔身外轮廓
        var body = Path()
        body.move(to: pt(0.45, 0.13))
        body.addLine(to: pt(0.55, 0.13))
        body.addQuadCurve(to: pt(0.69, 0.47), control: pt(0.64, 0.29))
        body.addLine(to: pt(0.67, 0.93))
        body.addLine(to: pt(0.33, 0.93))
        body.addLine(to: pt(0.31, 0.47))
        body.addQuadCurve(to: pt(0.45, 0.13), control: pt(0.36, 0.29))
        body.closeSubpath()

        context.fill(
            body,
            with: .linearGradient(
                Gradient(colors: [
                    palette.primaryFill,
                    palette.secondaryFill
                ]),
                startPoint: pt(0.30, 0.25),
                endPoint: pt(0.70, 0.90)
            )
        )

        // 3. 笔头墨色强调锥帽
        var tipCap = Path()
        tipCap.move(to: pt(0.45, 0.13))
        tipCap.addLine(to: pt(0.55, 0.13))
        tipCap.addLine(to: pt(0.61, 0.29))
        tipCap.addLine(to: pt(0.39, 0.29))
        tipCap.closeSubpath()
        context.fill(tipCap, with: .color(palette.accent.opacity(palette.isSelected ? 0.95 : 0.80)))

        // 4. 笔身双装饰环（圆珠笔经典干练识别特征）
        var ringBand = Path()
        ringBand.addRect(CGRect(x: 0.315 * side, y: 0.47 * side, width: 0.37 * side, height: 0.08 * side))
        context.fill(ringBand, with: .color(palette.accent.opacity(palette.isSelected ? 0.35 : 0.16)))

        context.stroke(body, with: .color(palette.outline), style: strokeStyle)

        var upperRing = Path()
        upperRing.move(to: pt(0.315, 0.47))
        upperRing.addLine(to: pt(0.685, 0.47))
        context.stroke(upperRing, with: .color(palette.outline), style: fineStyle)

        var lowerRing = Path()
        lowerRing.move(to: pt(0.318, 0.55))
        lowerRing.addLine(to: pt(0.682, 0.55))
        context.stroke(lowerRing, with: .color(palette.outline.opacity(0.72)), style: fineStyle)

        // 5. 笔身左侧干练竖向高光
        if palette.isSelected {
            var gloss = Path()
            gloss.move(to: pt(0.41, 0.62))
            gloss.addLine(to: pt(0.41, 0.85))
            context.stroke(gloss, with: .color(palette.highlight), style: fineStyle)
        }
    }

    // MARK: - 画笔（Brush Pen）：水滴弹性毛峰 + 金属箍环 + 优雅收束笔杆

    private static func drawBrushPen(
        in context: inout GraphicsContext,
        side: CGFloat,
        pt: (CGFloat, CGFloat) -> CGPoint,
        palette: Palette,
        strokeStyle: StrokeStyle,
        fineStyle: StrokeStyle
    ) {
        // 1. 水滴状弹性毛峰笔毫（柔顺有书法张力的 S 弧收峰）
        var tuft = Path()
        tuft.move(to: pt(0.50, 0.06))
        tuft.addCurve(to: pt(0.68, 0.48), control1: pt(0.66, 0.18), control2: pt(0.76, 0.34))
        tuft.addLine(to: pt(0.32, 0.48))
        tuft.addCurve(to: pt(0.50, 0.06), control1: pt(0.24, 0.34), control2: pt(0.34, 0.18))
        tuft.closeSubpath()

        context.fill(
            tuft,
            with: .linearGradient(
                Gradient(colors: [
                    palette.accent.opacity(palette.isSelected ? 0.98 : 0.82),
                    palette.accent.opacity(palette.isSelected ? 0.74 : 0.58)
                ]),
                startPoint: pt(0.50, 0.06),
                endPoint: pt(0.50, 0.48)
            )
        )
        context.stroke(tuft, with: .color(palette.outline), style: strokeStyle)

        // 毛峰内部柔润高光弧线
        var bristleHighlight = Path()
        bristleHighlight.move(to: pt(0.46, 0.17))
        bristleHighlight.addQuadCurve(to: pt(0.39, 0.38), control: pt(0.38, 0.27))
        context.stroke(bristleHighlight, with: .color(palette.highlight.opacity(0.85)), style: fineStyle)

        // 2. 金属箍环（Ferrule）
        var ferrule = Path()
        ferrule.move(to: pt(0.33, 0.48))
        ferrule.addLine(to: pt(0.67, 0.48))
        ferrule.addLine(to: pt(0.65, 0.62))
        ferrule.addLine(to: pt(0.35, 0.62))
        ferrule.closeSubpath()

        context.fill(ferrule, with: .color(palette.primaryFill))
        context.stroke(ferrule, with: .color(palette.outline), style: strokeStyle)

        var ferruleGroove = Path()
        ferruleGroove.move(to: pt(0.34, 0.55))
        ferruleGroove.addLine(to: pt(0.66, 0.55))
        context.stroke(ferruleGroove, with: .color(palette.outline.opacity(0.55)), style: fineStyle)

        // 3. 优雅收束笔杆
        var handle = Path()
        handle.move(to: pt(0.35, 0.62))
        handle.addLine(to: pt(0.65, 0.62))
        handle.addQuadCurve(to: pt(0.59, 0.93), control: pt(0.63, 0.78))
        handle.addLine(to: pt(0.41, 0.93))
        handle.addQuadCurve(to: pt(0.35, 0.62), control: pt(0.37, 0.78))
        handle.closeSubpath()

        context.fill(handle, with: .color(palette.secondaryFill))
        context.stroke(handle, with: .color(palette.outline), style: strokeStyle)
    }
}

/// 笔具 Popover 顶部三宫格笔型切换卡片专用的精致矢量图标（钢笔 / 圆珠笔 / 画笔）。
/// 复用 `WritingPenVectorRenderer`，选中态带质感强调蓝渐变与高光，未选中态随深浅色自适应。
struct PenPopoverTypeIcon: View {
    let kind: PenKind
    let isSelected: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var accentColor: Color {
        if isSelected {
            return colorScheme == .dark
                ? Color(red: 0.28, green: 0.65, blue: 1.0)
                : Color(red: 0.08, green: 0.46, blue: 0.96)
        }
        return colorScheme == .dark
            ? Color.white.opacity(0.76)
            : Color(red: 0.22, green: 0.25, blue: 0.32).opacity(0.80)
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(-36))
            context.translateBy(x: -side / 2, y: -side / 2)

            let palette = WritingPenVectorRenderer.Palette(
                outline: accentColor,
                primaryFill: isSelected
                    ? accentColor.opacity(colorScheme == .dark ? 0.28 : 0.20)
                    : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)),
                secondaryFill: isSelected
                    ? accentColor.opacity(colorScheme == .dark ? 0.14 : 0.10)
                    : (colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.03)),
                accent: accentColor,
                highlight: Color.white.opacity(isSelected ? 0.55 : 0.22),
                isSelected: isSelected
            )

            WritingPenVectorRenderer.draw(kind: kind, in: &context, side: side, palette: palette)
        }
        .accessibilityHidden(true)
    }
}
