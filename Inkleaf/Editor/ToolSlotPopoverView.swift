import SwiftUI

/// GoodNotes 风格高辨识度矢量笔尖插画：
/// 分别针对「圆珠笔 / 钢笔 / 铅笔 / 荧光笔」绘制截然不同的笔头几何轮廓与实时墨色点缀，彻底告别小图标难区分或符号缺失。
struct PenNibIllustration: View {
    let kind: PenKind
    let inkColor: Color
    var isSelected: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var strokeTint: Color {
        isSelected ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.88 : 0.78)
    }

    private var bodyFill: Color {
        isSelected
            ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
            : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07)
    }

    /// 深色背景下纯黑墨水加上微亮描边衬底，保证笔尖墨色环在深浅外观下都清晰醒目。
    private var visibleInkFill: Color {
        guard colorScheme == .dark, let rgb = RecentInkColor(color: inkColor),
              rgb.red < 0.12, rgb.green < 0.12, rgb.blue < 0.12 else {
            return inkColor
        }
        return Color(white: 0.16)
    }

    private var needsLightInkRim: Bool {
        guard colorScheme == .dark, let rgb = RecentInkColor(color: inkColor) else { return false }
        return rgb.red < 0.18 && rgb.green < 0.18 && rgb.blue < 0.18
    }

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * w, y: y * h) }
            let lineWidth = max(1.2, min(w, h) * 0.062)
            let thinLine = max(0.9, lineWidth * 0.78)
            let strokeStyle = StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)

            switch kind {
            case .ballpoint:
                // 圆珠笔：顺滑圆锥金属笔咀 + 彩色护握环 + 顶部圆珠笔头
                var barrel = Path()
                barrel.move(to: pt(0.31, 0.95))
                barrel.addLine(to: pt(0.31, 0.56))
                barrel.addLine(to: pt(0.69, 0.56))
                barrel.addLine(to: pt(0.69, 0.95))
                context.fill(barrel, with: .color(bodyFill))

                let gripRect = CGRect(x: 0.31 * w, y: 0.56 * h, width: 0.38 * w, height: 0.16 * h)
                context.fill(Path(gripRect), with: .color(visibleInkFill))
                if needsLightInkRim {
                    context.stroke(Path(gripRect), with: .color(.white.opacity(0.55)), lineWidth: 0.8)
                }

                var cone = Path()
                cone.move(to: pt(0.31, 0.56))
                cone.addLine(to: pt(0.45, 0.21))
                cone.addLine(to: pt(0.55, 0.21))
                cone.addLine(to: pt(0.69, 0.56))
                cone.closeSubpath()
                context.fill(cone, with: .color(bodyFill))
                context.stroke(cone, with: .color(strokeTint), style: strokeStyle)

                var sideWalls = Path()
                sideWalls.move(to: pt(0.31, 0.95))
                sideWalls.addLine(to: pt(0.31, 0.56))
                sideWalls.move(to: pt(0.69, 0.56))
                sideWalls.addLine(to: pt(0.69, 0.95))
                context.stroke(sideWalls, with: .color(strokeTint), style: strokeStyle)

                let ballRadius = min(w, h) * 0.085
                let ballRect = CGRect(x: 0.50 * w - ballRadius, y: 0.145 * h - ballRadius,
                                      width: ballRadius * 2, height: ballRadius * 2)
                context.fill(Path(ellipseIn: ballRect), with: .color(visibleInkFill))
                context.stroke(Path(ellipseIn: ballRect),
                               with: .color(needsLightInkRim ? .white.opacity(0.75) : strokeTint),
                               lineWidth: thinLine)

            case .pen:
                // 钢笔：经典外扩肩翼万年笔尖 + 中央气孔与笔缝 + 墨色笔环
                let collarRect = CGRect(x: 0.33 * w, y: 0.73 * h, width: 0.34 * w, height: 0.22 * h)
                context.fill(Path(collarRect), with: .color(bodyFill))
                let inkBand = CGRect(x: 0.33 * w, y: 0.73 * h, width: 0.34 * w, height: 0.11 * h)
                context.fill(Path(inkBand), with: .color(visibleInkFill))
                if needsLightInkRim {
                    context.stroke(Path(inkBand), with: .color(.white.opacity(0.55)), lineWidth: 0.8)
                }

                var nib = Path()
                nib.move(to: pt(0.33, 0.73))
                nib.addLine(to: pt(0.18, 0.47))
                nib.addLine(to: pt(0.50, 0.08))
                nib.addLine(to: pt(0.82, 0.47))
                nib.addLine(to: pt(0.67, 0.73))
                nib.closeSubpath()
                context.fill(nib, with: .color(bodyFill))
                context.stroke(nib, with: .color(strokeTint), style: strokeStyle)

                var collarStroke = Path()
                collarStroke.move(to: pt(0.33, 0.95))
                collarStroke.addLine(to: pt(0.33, 0.73))
                collarStroke.move(to: pt(0.67, 0.73))
                collarStroke.addLine(to: pt(0.67, 0.95))
                context.stroke(collarStroke, with: .color(strokeTint), style: strokeStyle)

                var slit = Path()
                slit.move(to: pt(0.50, 0.09))
                slit.addLine(to: pt(0.50, 0.44))
                context.stroke(slit, with: .color(strokeTint), lineWidth: thinLine)

                let holeR = min(w, h) * 0.072
                let holeRect = CGRect(x: 0.50 * w - holeR, y: 0.48 * h - holeR, width: holeR * 2, height: holeR * 2)
                context.fill(Path(ellipseIn: holeRect), with: .color(visibleInkFill))
                context.stroke(Path(ellipseIn: holeRect),
                               with: .color(needsLightInkRim ? .white.opacity(0.75) : strokeTint),
                               lineWidth: thinLine)

            case .pencil:
                // 铅笔：六棱木杆棱线 + 锯齿削木纹 + 实心锥形铅芯尖
                var body = Path()
                body.move(to: pt(0.27, 0.95))
                body.addLine(to: pt(0.27, 0.54))
                body.addLine(to: pt(0.50, 0.08))
                body.addLine(to: pt(0.73, 0.54))
                body.addLine(to: pt(0.73, 0.95))
                context.fill(body, with: .color(bodyFill))

                var lead = Path()
                lead.move(to: pt(0.50, 0.08))
                lead.addLine(to: pt(0.39, 0.30))
                lead.addLine(to: pt(0.61, 0.30))
                lead.closeSubpath()
                context.fill(lead, with: .color(visibleInkFill))
                if needsLightInkRim {
                    context.stroke(lead, with: .color(.white.opacity(0.6)), lineWidth: 0.8)
                }

                var outline = Path()
                outline.move(to: pt(0.27, 0.95))
                outline.addLine(to: pt(0.27, 0.54))
                outline.addLine(to: pt(0.50, 0.08))
                outline.addLine(to: pt(0.73, 0.54))
                outline.addLine(to: pt(0.73, 0.95))
                context.stroke(outline, with: .color(strokeTint), style: strokeStyle)

                var zigzag = Path()
                zigzag.move(to: pt(0.27, 0.54))
                zigzag.addLine(to: pt(0.38, 0.60))
                zigzag.addLine(to: pt(0.50, 0.52))
                zigzag.addLine(to: pt(0.62, 0.60))
                zigzag.addLine(to: pt(0.73, 0.54))
                context.stroke(zigzag, with: .color(strokeTint), lineWidth: thinLine)

                var facets = Path()
                facets.move(to: pt(0.42, 0.57))
                facets.addLine(to: pt(0.42, 0.94))
                facets.move(to: pt(0.58, 0.57))
                facets.addLine(to: pt(0.58, 0.94))
                context.stroke(facets, with: .color(strokeTint.opacity(0.65)), lineWidth: thinLine * 0.85)

            case .marker:
                // 荧光笔：加宽笔杆 + 30° 鲜明斜平头宽刷头
                var chisel = Path()
                chisel.move(to: pt(0.31, 0.46))
                chisel.addLine(to: pt(0.31, 0.23))
                chisel.addLine(to: pt(0.69, 0.09))
                chisel.addLine(to: pt(0.69, 0.46))
                chisel.closeSubpath()
                context.fill(chisel, with: .color(inkColor.opacity(0.90)))
                context.stroke(chisel, with: .color(strokeTint), style: strokeStyle)

                let neck = CGRect(x: 0.26 * w, y: 0.46 * h, width: 0.48 * w, height: 0.12 * h)
                context.fill(Path(roundedRect: neck, cornerRadius: 2), with: .color(bodyFill))
                context.stroke(Path(roundedRect: neck, cornerRadius: 2), with: .color(strokeTint), style: strokeStyle)

                var barrel = Path()
                barrel.move(to: pt(0.21, 0.95))
                barrel.addLine(to: pt(0.21, 0.58))
                barrel.addLine(to: pt(0.79, 0.58))
                barrel.addLine(to: pt(0.79, 0.95))
                context.fill(barrel, with: .color(inkColor.opacity(0.28)))
                context.stroke(barrel, with: .color(strokeTint), style: strokeStyle)

            case .brush:
                var tuft = Path()
                tuft.move(to: pt(0.50, 0.08))
                tuft.addQuadCurve(to: pt(0.32, 0.52), control: pt(0.26, 0.30))
                tuft.addLine(to: pt(0.68, 0.52))
                tuft.addQuadCurve(to: pt(0.50, 0.08), control: pt(0.74, 0.30))
                context.fill(tuft, with: .color(visibleInkFill))
                context.stroke(tuft, with: .color(strokeTint), style: strokeStyle)
                let ferrule = CGRect(x: 0.34 * w, y: 0.52 * h, width: 0.32 * w, height: 0.42 * h)
                context.fill(Path(ferrule), with: .color(bodyFill))
                context.stroke(Path(ferrule), with: .color(strokeTint), style: strokeStyle)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Nonmodal tool settings keep neighboring toolbar controls and the canvas available.
struct ToolSlotPopoverView: View {
    enum Content {
        case width(Binding<CGFloat>, ClosedRange<CGFloat>, Color)
        case color(Binding<Color>)
    }

    let title: String
    let detail: String?
    let content: Content
    var selectedPen: PenKind? = nil
    var penColorForKind: ((PenKind) -> Color)? = nil
    var choosePen: ((PenKind) -> Void)? = nil
    var markerStraightLine: Binding<Bool>? = nil
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("完成", action: dismiss)
                    .font(.subheadline.weight(.semibold))
            }

            if let choosePen {
                HStack(spacing: 8) {
                    ForEach(PenKind.toolbarCases) { pen in
                        let isSelected = selectedPen == pen
                        let previewColor = penColorForKind?(pen) ?? .accentColor
                        Button {
                            choosePen(pen)
                        } label: {
                            VStack(spacing: 5) {
                                PenNibIllustration(kind: pen, inkColor: previewColor, isSelected: isSelected)
                                    .frame(width: 30, height: 30)
                                Text(pen.title)
                                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05))
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.08),
                                                  lineWidth: isSelected ? 1.5 : 0.8)
                            }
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
                    .foregroundStyle(.secondary)
            }

            switch content {
            case let .width(width, range, color):
                VStack(spacing: 8) {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.white)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.8)
                                )
                            PenStrokeSampleView(
                                kind: selectedPen ?? .pen,
                                color: color,
                                width: width.wrappedValue
                            )
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                        }
                        .frame(height: 44)

                        Text("\(width.wrappedValue, specifier: "%g") pt")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .frame(minWidth: 52, alignment: .trailing)
                    }

                    Slider(value: width, in: range, step: 0.5)
                        .accessibilityLabel("笔粗")
                        .accessibilityIdentifier("tool.slot.widthSlider")
                }

                if selectedPen == .marker, let markerStraightLine {
                    Divider()
                    Toggle("自动拉直为直线", isOn: markerStraightLine)
                        .font(.subheadline)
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
                                .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(entry.0)
                    }
                }
                ColorPalette(selected: color.wrappedValue) { color.wrappedValue = $0 }
            }
        }
        .padding(16)
        .frame(width: 348)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.20), radius: 12, y: 5)
    }
}

/// 在白纸微缩卡上实时绘制符合当前笔种特征的 S 形笔触预览（即便系统处于深色模式，黑墨也在白纸卡上清晰显示）。
private struct PenStrokeSampleView: View {
    let kind: PenKind
    let color: Color
    let width: CGFloat

    var body: some View {
        Canvas { context, size in
            let midY = size.height / 2
            let w = size.width
            var curve = Path()
            curve.move(to: CGPoint(x: 4, y: midY + 5))
            curve.addCurve(
                to: CGPoint(x: w - 4, y: midY - 4),
                control1: CGPoint(x: w * 0.34, y: midY - 14),
                control2: CGPoint(x: w * 0.66, y: midY + 14)
            )
            let clamped = max(1, min(26, width))
            switch kind {
            case .marker:
                context.stroke(
                    curve,
                    with: .color(color.opacity(0.45)),
                    style: StrokeStyle(lineWidth: clamped, lineCap: .butt, lineJoin: .round)
                )
            case .pencil:
                context.stroke(
                    curve,
                    with: .color(color.opacity(0.78)),
                    style: StrokeStyle(lineWidth: clamped, lineCap: .round, lineJoin: .round, dash: [clamped * 1.8, 0.6])
                )
            case .pen:
                context.stroke(
                    curve,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: clamped, lineCap: .round, lineJoin: .round)
                )
            case .ballpoint, .brush:
                context.stroke(
                    curve,
                    with: .color(color),
                    style: StrokeStyle(lineWidth: clamped, lineCap: .round, lineJoin: .round)
                )
            }
        }
        .accessibilityHidden(true)
    }
}
