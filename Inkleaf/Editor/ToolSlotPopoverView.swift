import SwiftUI

/// GoodNotes 真机同款 45° 左下斜置矢量笔头图标（严格参考图 1 铅笔、图 3 圆珠笔及钢笔/荧光笔造型）。
struct PenNibIllustration: View {
    let kind: PenKind
    let inkColor: Color
    var isSelected: Bool = false

    private var visibleTipColor: Color {
        guard let rgb = RecentInkColor(color: inkColor) else { return inkColor }
        // 在深炭灰胶囊底色上，若当前墨色为纯黑，内部用深石板色配亮白描边，既体现黑色墨水又清晰可见。
        if rgb.red < 0.12 && rgb.green < 0.12 && rgb.blue < 0.12 {
            return Color(red: 0.12, green: 0.13, blue: 0.16)
        }
        return inkColor
    }

    var body: some View {
        Canvas { context, size in
            let side = min(size.width, size.height)
            // 在居中正方形内先绘制朝上（y: 0.08 笔尖 → y: 0.94 笔身）的标准比例笔头，再统一旋转 -135°（指向左下角，与图 1/图 3 完全一致）。
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(-135))
            context.translateBy(x: -side / 2, y: -side / 2)

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * side, y: y * side) }
            let outlineColor = Color.white.opacity(isSelected ? 0.96 : 0.86)
            let lineWidth = max(1.25, side * 0.068)
            let thinLine = max(0.95, lineWidth * 0.76)
            let strokeStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

            switch kind {
            case .ballpoint:
                // 参考图 3 第 1 支「圆珠笔」：流畅斜切笔身 + 醒目实心彩色锥形笔尖 + 分界环线
                var barrel = Path()
                barrel.move(to: pt(0.32, 0.94))
                barrel.addLine(to: pt(0.32, 0.44))
                barrel.addLine(to: pt(0.50, 0.10))
                barrel.addLine(to: pt(0.68, 0.44))
                barrel.addLine(to: pt(0.68, 0.94))
                if isSelected {
                    context.fill(barrel, with: .color(.white.opacity(0.14)))
                }

                var tipFill = Path()
                tipFill.move(to: pt(0.50, 0.10))
                tipFill.addLine(to: pt(0.35, 0.39))
                tipFill.addLine(to: pt(0.65, 0.39))
                tipFill.closeSubpath()
                context.fill(tipFill, with: .color(visibleTipColor))

                context.stroke(barrel, with: .color(outlineColor), style: strokeStyle)

                var collar = Path()
                collar.move(to: pt(0.33, 0.42))
                collar.addLine(to: pt(0.67, 0.42))
                context.stroke(collar, with: .color(outlineColor), lineWidth: thinLine)

            case .pencil:
                // 参考图 1 第 2 支「铅笔」：整段彩色铅笔木杆 + 波浪削木颈线 + 深色锐利铅芯尖
                var shaft = Path()
                shaft.move(to: pt(0.31, 0.94))
                shaft.addLine(to: pt(0.31, 0.48))
                shaft.addLine(to: pt(0.69, 0.48))
                shaft.addLine(to: pt(0.69, 0.94))
                shaft.closeSubpath()
                context.fill(shaft, with: .color(isSelected ? visibleTipColor : .white.opacity(0.10)))

                var cone = Path()
                cone.move(to: pt(0.31, 0.48))
                cone.addLine(to: pt(0.50, 0.09))
                cone.addLine(to: pt(0.69, 0.48))
                cone.closeSubpath()
                if isSelected {
                    context.fill(cone, with: .color(Color(red: 0.95, green: 0.86, blue: 0.70).opacity(0.85)))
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

            case .pen:
                // 参考图 1/图 3「钢笔」：菱形外扩万年笔尖 + 中缝开槽与圆形呼吸孔
                var collar = Path()
                collar.move(to: pt(0.35, 0.94))
                collar.addLine(to: pt(0.35, 0.72))
                collar.addLine(to: pt(0.65, 0.72))
                collar.addLine(to: pt(0.65, 0.94))
                if isSelected {
                    context.fill(collar, with: .color(visibleTipColor))
                }
                context.stroke(collar, with: .color(outlineColor), style: strokeStyle)

                var nib = Path()
                nib.move(to: pt(0.35, 0.72))
                nib.addLine(to: pt(0.20, 0.46))
                nib.addLine(to: pt(0.50, 0.08))
                nib.addLine(to: pt(0.80, 0.46))
                nib.addLine(to: pt(0.65, 0.72))
                nib.closeSubpath()
                if isSelected {
                    context.fill(nib, with: .color(.white.opacity(0.18)))
                }
                context.stroke(nib, with: .color(outlineColor), style: strokeStyle)

                var slit = Path()
                slit.move(to: pt(0.50, 0.09))
                slit.addLine(to: pt(0.50, 0.44))
                context.stroke(slit, with: .color(outlineColor), lineWidth: thinLine)

                let holeR = side * 0.065
                let hole = CGRect(x: 0.50 * side - holeR, y: 0.48 * side - holeR, width: holeR * 2, height: holeR * 2)
                context.fill(Path(ellipseIn: hole), with: .color(visibleTipColor))
                context.stroke(Path(ellipseIn: hole), with: .color(outlineColor), lineWidth: thinLine)

            case .marker:
                // 参考图 1/图 3「荧光笔」：矩形宽笔身 + 鲜明 30° 斜切宽荧光笔头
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

            case .brush:
                // 柔润毛笔/水彩画笔：水滴毛锋 + 金属箍环 + 笔杆
                var tuft = Path()
                tuft.move(to: pt(0.50, 0.08))
                tuft.addQuadCurve(to: pt(0.33, 0.48), control: pt(0.25, 0.28))
                tuft.addLine(to: pt(0.67, 0.48))
                tuft.addQuadCurve(to: pt(0.50, 0.08), control: pt(0.75, 0.28))
                tuft.closeSubpath()
                context.fill(tuft, with: .color(visibleTipColor))
                context.stroke(tuft, with: .color(outlineColor), style: strokeStyle)

                var ferrule = Path()
                ferrule.addRect(CGRect(x: 0.34 * side, y: 0.48 * side, width: 0.32 * side, height: 0.14 * side))
                if isSelected {
                    context.fill(ferrule, with: .color(.white.opacity(0.22)))
                }
                context.stroke(ferrule, with: .color(outlineColor), style: strokeStyle)

                var handle = Path()
                handle.move(to: pt(0.35, 0.62))
                handle.addLine(to: pt(0.38, 0.94))
                handle.addLine(to: pt(0.62, 0.94))
                handle.addLine(to: pt(0.65, 0.62))
                if isSelected {
                    context.fill(handle, with: .color(.white.opacity(0.12)))
                }
                context.stroke(handle, with: .color(outlineColor), style: strokeStyle)
            }
        }
        .accessibilityHidden(true)
    }
}

/// 对齐图 1「笔头粗细度」与图 3「笔画设置（纯色 / 虚线 / 点线 + mm 滑杆）」的深色圆角悬浮气泡。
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

    private static let cardBg = Color(red: 0.110, green: 0.110, blue: 0.118)
    private static let selectedCardBg = Color(red: 0.141, green: 0.141, blue: 0.149)
    private static let skyAccent = Color(red: 0.24, green: 0.62, blue: 1.0)

    private func millimeterText(for ptWidth: CGFloat) -> String {
        let mm: CGFloat
        if selectedPen == .marker {
            mm = max(1.0, (ptWidth * 0.25 * 10).rounded() / 10)
        } else {
            mm = max(0.1, (ptWidth * 0.15 * 10).rounded() / 10)
        }
        return String(format: "%.1f mm", mm)
    }

    var body: some View {
        VStack(spacing: 0) {
            PopoverUpTriangle()
                .fill(Self.cardBg)
                .frame(width: 18, height: 9)

            VStack(alignment: .leading, spacing: 14) {
                // 顶部栏：参考图 1 / 图 3，左侧圆形调节图标 + 居中标题
                ZStack {
                    Text(title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)

                    HStack {
                        Button(action: dismiss) {
                            Image(systemName: "slider.horizontal.2.gobackward")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.85))
                                .frame(width: 30, height: 30)
                                .background(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1))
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
                            let previewColor = penColorForKind?(pen) ?? Self.skyAccent
                            Button {
                                choosePen(pen)
                            } label: {
                                VStack(spacing: 5) {
                                    PenNibIllustration(kind: pen, inkColor: previewColor, isSelected: isSelected)
                                        .frame(width: 28, height: 28)
                                    Text(pen.title)
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? Self.skyAccent : .white.opacity(0.82))
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(isSelected ? Self.selectedCardBg : Color.white.opacity(0.04))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(isSelected ? Self.skyAccent.opacity(0.75) : .clear, lineWidth: 1.2)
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
                        .foregroundStyle(.white.opacity(0.60))
                }

                switch content {
                case let .width(width, range, _):
                    // 参考图 3「笔画设置」：当圆珠笔/钢笔调整槽位时展示「纯色 / 虚线 / 点线」三宫格卡片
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
                                            color: active ? Self.skyAccent : .white.opacity(0.55)
                                        )
                                        .frame(width: 34, height: 10)

                                        Text(style.title)
                                            .font(.system(size: 13, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? .white : .white.opacity(0.65))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(active ? Self.selectedCardBg : .clear)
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
                            .foregroundStyle(.white.opacity(0.62))
                            .padding(.top, 2)
                    }

                    // 参考图 1 & 图 3：左侧毫米数值（如 0.9 mm / 0.1 mm）+ 右侧亮白滑杆
                    HStack(spacing: 14) {
                        Text(millimeterText(for: width.wrappedValue))
                            .font(.system(size: 13, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 52, alignment: .leading)

                        Slider(value: width, in: range, step: 0.5)
                            .tint(.white)
                            .accessibilityLabel("笔粗")
                            .accessibilityIdentifier("tool.slot.widthSlider")
                    }
                    .padding(.top, strokeStyle == nil ? 6 : 0)

                    if selectedPen == .marker, let markerStraightLine {
                        Divider().overlay(.white.opacity(0.12))
                        Toggle("自动拉直为直线", isOn: markerStraightLine)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white.opacity(0.88))
                            .tint(Self.skyAccent)
                    }

                case let .color(color):
                    HStack(spacing: 10) {
                        ForEach(AppSettings.markerPalette, id: \.0) { entry in
                            Button {
                                color.wrappedValue = entry.1
                            } label: {
                                Circle()
                                    .fill(entry.1)
                                    .frame(width: 30, height: 30)
                                    .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(entry.0)
                        }
                    }
                    ColorPalette(selected: color.wrappedValue) { color.wrappedValue = $0 }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(width: choosePen != nil ? 336 : 284)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Self.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.8)
            )
            .shadow(color: .black.opacity(0.38), radius: 18, y: 8)
        }
        .environment(\.colorScheme, .dark)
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
                    context.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [4, 3.2]))
                case .dotted:
                    context.stroke(path, with: .color(color),
                                   style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [0.6, 3.8]))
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
