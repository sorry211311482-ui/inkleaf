import SwiftUI

/// GoodNotes 真机同款 45° 左下斜置矢量笔头图标（支持深浅色自适应描边）。
struct PenNibIllustration: View {
    let kind: PenKind
    let inkColor: Color
    var isSelected: Bool = false
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    private var visibleTipColor: Color {
        guard let rgb = RecentInkColor(color: inkColor) else { return inkColor }
        // 在深炭灰胶囊底色上，若当前墨色为纯黑，内部用深石板色配亮白描边，既体现黑色墨水又清晰可见。
        if isDark, rgb.red < 0.12 && rgb.green < 0.12 && rgb.blue < 0.12 {
            return Color(red: 0.16, green: 0.17, blue: 0.21)
        }
        // 浅色胶囊底色上，若墨色近纯白，给予极淡灰底避免笔尖完全融于背景。
        if !isDark, rgb.red > 0.94 && rgb.green > 0.94 && rgb.blue > 0.94 {
            return Color(red: 0.88, green: 0.90, blue: 0.93)
        }
        return inkColor
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            // 在居中正方形内先绘制朝上（y: 0.08 笔尖 → y: 0.94 笔身）的标准比例笔头，再统一旋转 -135°（指向左下角）。
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(-135))
            context.translateBy(x: -side / 2, y: -side / 2)

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y * side) }
            let outlineColor: Color = isDark
                ? Color.white.opacity(isSelected ? 0.96 : 0.84)
                : Color(red: 0.16, green: 0.18, blue: 0.23).opacity(isSelected ? 0.95 : 0.78)
            let subtleBodyFill: Color = isDark
                ? Color.white.opacity(0.14)
                : Color.black.opacity(0.06)
            let lineWidth = max(1.25, side * 0.068)
            let thinLine = max(0.95, lineWidth * 0.76)
            let strokeStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

            switch kind {
            case .pen, .ballpoint, .brush:
                let palette = WritingPenVectorRenderer.Palette(
                    outline: outlineColor,
                    primaryFill: isDark
                        ? Color.white.opacity(isSelected ? 0.24 : 0.12)
                        : Color.black.opacity(isSelected ? 0.10 : 0.05),
                    secondaryFill: isDark
                        ? Color.white.opacity(isSelected ? 0.12 : 0.06)
                        : Color.black.opacity(isSelected ? 0.05 : 0.025),
                    accent: visibleTipColor,
                    highlight: isDark ? Color.white.opacity(0.55) : Color.white.opacity(0.75),
                    isSelected: isSelected
                )
                WritingPenVectorRenderer.draw(kind: kind, in: &context, side: side, palette: palette)

            case .pencil:
                var shaft = Path()
                shaft.move(to: pt(0.31, 0.94))
                shaft.addLine(to: pt(0.31, 0.48))
                shaft.addLine(to: pt(0.69, 0.48))
                shaft.addLine(to: pt(0.69, 0.94))
                shaft.closeSubpath()
                context.fill(shaft, with: .color(isSelected ? visibleTipColor : subtleBodyFill))

                var cone = Path()
                cone.move(to: pt(0.31, 0.48))
                cone.addLine(to: pt(0.50, 0.09))
                cone.addLine(to: pt(0.69, 0.48))
                cone.closeSubpath()
                if isSelected {
                    context.fill(cone, with: .color(Color(red: 0.95, green: 0.86, blue: 0.70).opacity(0.88)))
                }

                var lead = Path()
                lead.move(to: pt(0.50, 0.09))
                lead.addLine(to: pt(0.41, 0.27))
                lead.addLine(to: pt(0.59, 0.27))
                lead.closeSubpath()
                context.fill(lead, with: .color(visibleTipColor))

                var fullOutline = Path()
                fullOutline.move(to: pt(0.31, 0.94))
                fullOutline.addLine(to: pt(0.31, 0.48))
                fullOutline.addLine(to: pt(0.50, 0.09))
                fullOutline.addLine(to: pt(0.69, 0.48))
                fullOutline.addLine(to: pt(0.69, 0.94))
                context.stroke(fullOutline, with: .color(outlineColor), style: strokeStyle)

                var scallop = Path()
                scallop.move(to: pt(0.31, 0.48))
                scallop.addLine(to: pt(0.41, 0.53))
                scallop.addLine(to: pt(0.50, 0.47))
                scallop.addLine(to: pt(0.59, 0.53))
                scallop.addLine(to: pt(0.69, 0.48))
                context.stroke(scallop, with: .color(outlineColor), lineWidth: thinLine)

            case .marker:
                var chisel = Path()
                chisel.move(to: pt(0.33, 0.45))
                chisel.addLine(to: pt(0.33, 0.23))
                chisel.addLine(to: pt(0.67, 0.09))
                chisel.addLine(to: pt(0.67, 0.45))
                chisel.closeSubpath()
                context.fill(chisel, with: .color(inkColor.opacity(0.92)))
                context.stroke(chisel, with: .color(outlineColor), style: strokeStyle)

                var body = Path()
                body.move(to: pt(0.26, 0.94))
                body.addLine(to: pt(0.26, 0.45))
                body.addLine(to: pt(0.74, 0.45))
                body.addLine(to: pt(0.74, 0.94))
                if isSelected {
                    context.fill(body, with: .color(inkColor.opacity(0.30)))
                }
                context.stroke(body, with: .color(outlineColor), style: strokeStyle)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 对齐「笔头粗细度 / 笔画设置 / 快捷颜色」的深浅色自适应现代圆角悬浮气泡。
struct ToolSlotPopoverView: View {
    enum Content {
        case width(Binding<CGFloat>, ClosedRange<CGFloat>, Color)
        case color(Binding<Color>)
    }

    let title: String
    let detail: String?
    let content: Content
    var selectedPen: PenKind? = nil
    var strokeStyle: Binding<InkStrokeStyle>? = nil
    var penColorForKind: ((PenKind) -> Color)? = nil
    var choosePen: ((PenKind) -> Void)? = nil
    var markerStraightLine: Binding<Bool>? = nil
    let dismiss: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var isColorMode: Bool {
        if case .color = content { return true }
        return false
    }

    private var cardBg: Color {
        isDark ? Color(red: 0.125, green: 0.133, blue: 0.149) : Color(red: 0.985, green: 0.988, blue: 0.996)
    }
    private var selectedCardBg: Color {
        isDark ? Color.white.opacity(0.10) : accentColor.opacity(0.12)
    }
    private var unselectedCardBg: Color {
        isDark ? Color.white.opacity(0.04) : Color.black.opacity(0.035)
    }
    private var accentColor: Color {
        isDark ? Color(red: 0.30, green: 0.66, blue: 1.0) : Color(red: 0.08, green: 0.46, blue: 0.96)
    }
    private var primaryText: Color {
        isDark ? Color.white.opacity(0.94) : Color(red: 0.12, green: 0.14, blue: 0.18)
    }
    private var secondaryText: Color {
        isDark ? Color.white.opacity(0.64) : Color(red: 0.38, green: 0.41, blue: 0.48)
    }
    private var hairlineBorder: Color {
        isDark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
    }

    private var cardWidth: CGFloat {
        if choosePen != nil { return 336 }
        if isColorMode { return 312 }
        return 284
    }

    // MARK: - #168 PenWidthSpec Wiring Hook
    // Wave 2 合入后端 #168 后可直接替换为 `PenWidthSpec.millimeters(for:kind:)` 与 `PenWidthSpec.step(for:)`。
    private var widthSliderStep: CGFloat {
        selectedPen == .marker ? 0.5 : 0.25
    }

    private func millimeterText(for ptWidth: CGFloat) -> String {
        if selectedPen == .marker {
            let mm = max(1.0, (ptWidth * 0.25 * 10).rounded() / 10)
            return String(format: "%.1f mm", mm)
        }
        // 0.5...8.0 pt → 0.08 mm – 1.20 mm；画笔 0.5...10.0 pt → 0.08 mm – 1.50 mm
        let mm = max(0.08, (ptWidth * 0.15 * 100).rounded() / 100)
        return String(format: "%.2f mm", mm)
    }

    var body: some View {
        VStack(spacing: 0) {
            PopoverUpTriangle()
                .fill(cardBg)
                .frame(width: 18, height: 9)

            VStack(alignment: .leading, spacing: 14) {
                // 顶部栏：左侧圆形关闭/完成图标 + 居中标题
                ZStack {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(primaryText)

                    HStack {
                        Button(action: dismiss) {
                            Image(systemName: "slider.horizontal.2.gobackward")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(primaryText.opacity(0.85))
                                .frame(width: 30, height: 30)
                                .background(Circle().strokeBorder(hairlineBorder, lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("完成")

                        Spacer()
                    }
                }

                if let choosePen {
                    HStack(spacing: 8) {
                        ForEach(PenKind.toolbarCases) { pen in
                            let isSelected = selectedPen == pen
                            let previewColor = penColorForKind?(pen) ?? accentColor
                            Button {
                                choosePen(pen)
                            } label: {
                                VStack(spacing: 5) {
                                    PenNibIllustration(kind: pen, inkColor: previewColor, isSelected: isSelected)
                                        .frame(width: 28, height: 28)
                                    Text(pen.title)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? accentColor : primaryText.opacity(0.82))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isSelected ? selectedCardBg : unselectedCardBg)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(isSelected ? accentColor.opacity(0.65) : .clear, lineWidth: 1.1)
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(pen.title)
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                        }
                    }
                }

                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                }

                switch content {
                case let .width(width, range, _):
                    if let strokeStyle {
                        HStack(spacing: 8) {
                            ForEach(InkStrokeStyle.allCases) { style in
                                let active = strokeStyle.wrappedValue == style
                                Button {
                                    strokeStyle.wrappedValue = style
                                } label: {
                                    VStack(spacing: 12) {
                                        StrokeStylePreviewGlyph(
                                            style: style,
                                            color: active ? accentColor : secondaryText
                                        )
                                        .frame(width: 34, height: 10)

                                        Text(style.title)
                                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? primaryText : secondaryText)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(active ? selectedCardBg : .clear)
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(style.title)
                                .accessibilityAddTraits(active ? .isSelected : [])
                                .accessibilityIdentifier("tool.strokeStyle.\(style.rawValue)")
                            }
                        }

                        Text("笔粗细")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(secondaryText)
                            .padding(.top, 2)
                    }

                    HStack(spacing: 12) {
                        Text(millimeterText(for: width.wrappedValue))
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(primaryText.opacity(0.88))
                            .frame(width: 58, alignment: .leading)
                            .accessibilityIdentifier("tool.slot.widthValueLabel")

                        Slider(value: width, in: range, step: widthSliderStep)
                            .tint(isDark ? .white : accentColor)
                            .accessibilityLabel("笔粗")
                            .accessibilityValue(millimeterText(for: width.wrappedValue))
                            .accessibilityIdentifier("tool.slot.widthSlider")
                    }
                    .padding(.top, strokeStyle == nil ? 6 : 0)

                    if selectedPen == .marker, let markerStraightLine {
                        Divider().overlay(hairlineBorder)
                        Toggle("自动拉直为直线", isOn: markerStraightLine)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(primaryText.opacity(0.90))
                            .tint(accentColor)
                    }

                case let .color(color):
                    HStack(spacing: 0) {
                        ForEach(AppSettings.markerPalette, id: \.0) { entry in
                            Button {
                                color.wrappedValue = entry.1
                            } label: {
                                Circle()
                                    .fill(entry.1)
                                    .frame(width: 30, height: 30)
                                    .overlay(
                                        Circle()
                                            .strokeBorder(
                                                isDark ? Color.white.opacity(0.28) : Color.black.opacity(0.14),
                                                lineWidth: 1
                                            )
                                    )
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(entry.0)
                        }
                    }

                    Divider().overlay(hairlineBorder)

                    ColorPalette(selected: color.wrappedValue, embedded: true) { color.wrappedValue = $0 }
                }
            }
            .padding(.horizontal, isColorMode ? 16 : 18)
            .padding(.vertical, 16)
            .frame(width: cardWidth)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(hairlineBorder, lineWidth: isDark ? 0.75 : 0.6)
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .clipped()
            .shadow(color: .black.opacity(isDark ? 0.38 : 0.14), radius: 18, y: 8)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tool.slotPopover.card")
        }
    }
}

struct StrokeStylePreviewGlyph: View {
    let style: InkStrokeStyle
    let color: Color
    var lineWidth: CGFloat = 2.2
    var isTexturedPencil: Bool = false

    var body: some View {
        Canvas { context, size in
            let y = size.height / 2
            var path = Path()
            path.move(to: CGPoint(x: 2, y: y))
            path.addLine(to: CGPoint(x: size.width - 2, y: y))
            if isTexturedPencil {
                // 图 1 铅笔颗粒质感笔刷条
                context.stroke(
                    path,
                    with: .color(color.opacity(0.88)),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [max(1.5, lineWidth * 0.9), 0.7])
                )
            } else {
                switch style {
                case .solid:
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                case .dashed:
                    let dashLen = max(3.2, lineWidth * 1.6)
                    let gapLen = max(3.0, lineWidth * 1.4)
                    context.stroke(
                        path,
                        with: .color(color),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [dashLen, gapLen])
                    )
                case .dotted:
                    let dotRadius = max(0.85, min(lineWidth * 0.52, 1.8))
                    let spacing = max(dotRadius * 3.1, 3.8)
                    let startX = dotRadius + 1.5
                    let endX = size.width - dotRadius - 1.5
                    let span = max(0, endX - startX)
                    let count = max(3, Int((span / spacing).rounded()) + 1)
                    for idx in 0..<count {
                        let t = count > 1 ? CGFloat(idx) / CGFloat(count - 1) : 0.5
                        let cx = startX + span * t
                        let rect = CGRect(x: cx - dotRadius, y: y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)
                        context.fill(Path(ellipseIn: rect), with: .color(color))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

private struct PopoverUpTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
