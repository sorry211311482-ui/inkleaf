import SwiftUI
import UIKit

/// GoodNotes 风格矢量封面绘制引擎：同一套 CoreGraphics 绘制同时服务于新建面板、书架立体书卡、编辑器真封面页与 PDF/PNG 导出。
enum CoverArtworkRenderer {
    static func draw(
        style: CoverStyle,
        in context: CGContext,
        size: CGSize,
        customImage: UIImage? = nil
    ) {
        guard size.width > 1, size.height > 1 else { return }
        let bounds = CGRect(origin: .zero, size: size)
        context.saveGState()
        defer { context.restoreGState() }

        if let customImage {
            drawAspectFill(customImage, in: bounds, context: context)
            drawSpineCrease(in: bounds, context: context, strength: 0.22)
            return
        }

        switch style {
        // MARK: 1. 经典牛皮装订系列
        case .kraftClassic, .kraftBlue, .kraftSage, .kraftRose, .kraftCharcoal:
            let isCharcoal = style == .kraftCharcoal
            let bodyColor = isCharcoal
                ? UIColor(red: 0.16, green: 0.17, blue: 0.19, alpha: 1)
                : UIColor(red: 0.72, green: 0.63, blue: 0.51, alpha: 1)
            let spineColor: UIColor = switch style {
            case .kraftClassic: UIColor(red: 0.36, green: 0.28, blue: 0.21, alpha: 1)
            case .kraftBlue: UIColor(red: 0.36, green: 0.58, blue: 0.86, alpha: 1)
            case .kraftSage: UIColor(red: 0.42, green: 0.58, blue: 0.47, alpha: 1)
            case .kraftRose: UIColor(red: 0.79, green: 0.51, blue: 0.54, alpha: 1)
            default: UIColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1)
            }
            context.setFillColor(bodyColor.cgColor)
            context.fill(bounds)

            // 轻微纸张明暗层次
            drawLinearGradient(
                in: bounds,
                colors: [UIColor.white.withAlphaComponent(isCharcoal ? 0.04 : 0.08),
                         UIColor.black.withAlphaComponent(0.08)],
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: bounds.width, y: bounds.height),
                context: context
            )

            // 左侧布纹装订书脊条
            let spineW = max(8, bounds.width * 0.135)
            context.setFillColor(spineColor.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: spineW, height: bounds.height))

            context.setStrokeColor(UIColor.black.withAlphaComponent(0.22).cgColor)
            context.setLineWidth(max(0.6, bounds.width * 0.004))
            context.move(to: CGPoint(x: spineW, y: 0))
            context.addLine(to: CGPoint(x: spineW, y: bounds.height))
            context.strokePath()

            // 右下角 GoodNotes 同款三道手写标题横线
            let ruleColor = isCharcoal
                ? UIColor.white.withAlphaComponent(0.28)
                : UIColor(red: 0.34, green: 0.27, blue: 0.20, alpha: 0.48)
            context.setStrokeColor(ruleColor.cgColor)
            context.setLineWidth(max(0.8, min(size.width, size.height) * 0.0055))
            let lineStartX = bounds.width * 0.54
            let lineEndX = bounds.width * 0.89
            let baseLineY = bounds.height * 0.77
            let lineGap = bounds.height * 0.048
            for i in 0..<3 {
                let y = baseLineY + CGFloat(i) * lineGap
                context.move(to: CGPoint(x: lineStartX, y: y))
                context.addLine(to: CGPoint(x: lineEndX, y: y))
            }
            context.strokePath()

        // MARK: 2. 留白杂志系列（含既有 6 色升级）
        case .forest, .ocean, .sunset, .plum, .slate, .sand, .enclosedTeal, .enclosedNavy:
            let palette: (top: UIColor, bottom: UIColor) = switch style {
            case .forest:
                (UIColor(red: 0.19, green: 0.44, blue: 0.35, alpha: 1),
                 UIColor(red: 0.10, green: 0.26, blue: 0.21, alpha: 1))
            case .ocean:
                (UIColor(red: 0.20, green: 0.46, blue: 0.67, alpha: 1),
                 UIColor(red: 0.10, green: 0.25, blue: 0.42, alpha: 1))
            case .sunset:
                (UIColor(red: 0.87, green: 0.50, blue: 0.35, alpha: 1),
                 UIColor(red: 0.65, green: 0.28, blue: 0.31, alpha: 1))
            case .plum:
                (UIColor(red: 0.50, green: 0.31, blue: 0.54, alpha: 1),
                 UIColor(red: 0.29, green: 0.17, blue: 0.36, alpha: 1))
            case .slate:
                (UIColor(red: 0.37, green: 0.41, blue: 0.46, alpha: 1),
                 UIColor(red: 0.21, green: 0.24, blue: 0.28, alpha: 1))
            case .sand:
                (UIColor(red: 0.79, green: 0.69, blue: 0.53, alpha: 1),
                 UIColor(red: 0.61, green: 0.50, blue: 0.36, alpha: 1))
            case .enclosedTeal:
                (UIColor(red: 0.16, green: 0.52, blue: 0.53, alpha: 1),
                 UIColor(red: 0.09, green: 0.33, blue: 0.36, alpha: 1))
            default:
                (UIColor(red: 0.16, green: 0.25, blue: 0.46, alpha: 1),
                 UIColor(red: 0.09, green: 0.14, blue: 0.29, alpha: 1))
            }

            let splitY = bounds.height * 0.32
            // 上部米白留白标题栏
            context.setFillColor(UIColor(red: 0.976, green: 0.973, blue: 0.961, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: splitY))

            // 下部丝绒渐变主封皮
            let bodyRect = CGRect(x: 0, y: splitY, width: bounds.width, height: bounds.height - splitY)
            context.saveGState()
            context.clip(to: bodyRect)
            drawLinearGradient(
                in: bodyRect,
                colors: [palette.top, palette.bottom],
                start: CGPoint(x: 0, y: splitY),
                end: CGPoint(x: bounds.width, y: bounds.height),
                context: context
            )
            // 柔和几何半圆暗纹
            context.setFillColor(UIColor.white.withAlphaComponent(0.06).cgColor)
            let r = min(bounds.width, bounds.height) * 0.48
            context.fillEllipse(in: CGRect(x: bounds.width - r * 0.75, y: bounds.height - r * 0.75, width: r * 1.4, height: r * 1.4))
            context.restoreGState()

            // 标题下划线与精细分割条
            context.setStrokeColor(palette.top.withAlphaComponent(0.65).cgColor)
            context.setLineWidth(max(1.0, min(size.width, size.height) * 0.006))
            context.move(to: CGPoint(x: bounds.width * 0.12, y: splitY * 0.66))
            context.addLine(to: CGPoint(x: bounds.width * 0.58, y: splitY * 0.66))
            context.strokePath()

            drawSpineCrease(in: bounds, context: context, strength: 0.16)

        // MARK: 3. 亮色松紧绑带手账系列
        case .brightSky, .brightLemon, .brightCoral, .brightMint:
            let (base, band): (UIColor, UIColor) = switch style {
            case .brightSky:
                (UIColor(red: 0.21, green: 0.75, blue: 0.97, alpha: 1),
                 UIColor(red: 0.07, green: 0.47, blue: 0.72, alpha: 1))
            case .brightLemon:
                (UIColor(red: 0.98, green: 0.84, blue: 0.32, alpha: 1),
                 UIColor(red: 0.78, green: 0.58, blue: 0.10, alpha: 1))
            case .brightCoral:
                (UIColor(red: 0.96, green: 0.45, blue: 0.42, alpha: 1),
                 UIColor(red: 0.68, green: 0.21, blue: 0.22, alpha: 1))
            default:
                (UIColor(red: 0.34, green: 0.83, blue: 0.68, alpha: 1),
                 UIColor(red: 0.13, green: 0.54, blue: 0.43, alpha: 1))
            }
            context.setFillColor(base.cgColor)
            context.fill(bounds)

            // 右侧立体松紧绑带
            let bandX = bounds.width * 0.80
            let bandW = max(5, bounds.width * 0.068)
            context.setFillColor(UIColor.black.withAlphaComponent(0.12).cgColor)
            context.fill(CGRect(x: bandX + bandW, y: 0, width: max(1.5, bandW * 0.22), height: bounds.height))
            context.setFillColor(band.cgColor)
            context.fill(CGRect(x: bandX, y: 0, width: bandW, height: bounds.height))

            // 白色内嵌圆角标题贴纸签
            let labelRect = CGRect(
                x: bounds.width * 0.16,
                y: bounds.height * 0.22,
                width: bounds.width * 0.54,
                height: bounds.height * 0.17
            )
            let labelPath = CGPath(
                roundedRect: labelRect,
                cornerWidth: max(3, labelRect.height * 0.22),
                cornerHeight: max(3, labelRect.height * 0.22),
                transform: nil
            )
            context.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
            context.addPath(labelPath)
            context.fillPath()

            drawSpineCrease(in: bounds, context: context, strength: 0.18)

        // MARK: 4. 水彩艺术与数理几何系列
        case .watercolorBrush:
            context.setFillColor(UIColor(red: 0.99, green: 0.98, blue: 0.95, alpha: 1).cgColor)
            context.fill(bounds)

            let blobs: [(CGFloat, CGFloat, CGFloat, CGFloat, UIColor)] = [
                (-0.08, 0.06, 0.72, 0.44, UIColor(red: 0.98, green: 0.78, blue: 0.83, alpha: 0.72)),
                (0.38, 0.20, 0.74, 0.46, UIColor(red: 0.74, green: 0.88, blue: 0.99, alpha: 0.70)),
                (0.06, 0.50, 0.68, 0.45, UIColor(red: 0.80, green: 0.92, blue: 0.78, alpha: 0.72)),
                (0.42, 0.64, 0.66, 0.38, UIColor(red: 0.98, green: 0.87, blue: 0.68, alpha: 0.65))
            ]
            for (rx, ry, rw, rh, color) in blobs {
                context.saveGState()
                let cx = bounds.width * (rx + rw * 0.5)
                let cy = bounds.height * (ry + rh * 0.5)
                context.translateBy(x: cx, y: cy)
                context.rotate(by: -0.28)
                let rect = CGRect(
                    x: -bounds.width * rw * 0.5,
                    y: -bounds.height * rh * 0.5,
                    width: bounds.width * rw,
                    height: bounds.height * rh
                )
                let pill = CGPath(roundedRect: rect, cornerWidth: rect.height * 0.48, cornerHeight: rect.height * 0.48, transform: nil)
                context.setFillColor(color.cgColor)
                context.addPath(pill)
                context.fillPath()
                context.restoreGState()
            }
            drawSpineCrease(in: bounds, context: context, strength: 0.14)

        case .goldSand:
            drawLinearGradient(
                in: bounds,
                colors: [
                    UIColor(red: 0.97, green: 0.94, blue: 0.86, alpha: 1),
                    UIColor(red: 0.93, green: 0.83, blue: 0.74, alpha: 1)
                ],
                start: .zero,
                end: CGPoint(x: bounds.width, y: bounds.height),
                context: context
            )
            let waveColors = [
                UIColor(red: 0.85, green: 0.68, blue: 0.48, alpha: 0.35),
                UIColor(red: 0.78, green: 0.48, blue: 0.45, alpha: 0.28),
                UIColor(red: 0.42, green: 0.56, blue: 0.58, alpha: 0.26)
            ]
            for (idx, wColor) in waveColors.enumerated() {
                let yBase = bounds.height * (0.44 + CGFloat(idx) * 0.17)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: yBase))
                path.addCurve(
                    to: CGPoint(x: bounds.width, y: yBase - bounds.height * 0.08),
                    control1: CGPoint(x: bounds.width * 0.35, y: yBase + bounds.height * 0.12),
                    control2: CGPoint(x: bounds.width * 0.68, y: yBase - bounds.height * 0.16)
                )
                path.addLine(to: CGPoint(x: bounds.width, y: bounds.height))
                path.addLine(to: CGPoint(x: 0, y: bounds.height))
                path.closeSubpath()
                context.setFillColor(wColor.cgColor)
                context.addPath(path)
                context.fillPath()
            }
            drawSpineCrease(in: bounds, context: context, strength: 0.15)

        case .mathBlueprint:
            drawLinearGradient(
                in: bounds,
                colors: [
                    UIColor(red: 0.10, green: 0.16, blue: 0.29, alpha: 1),
                    UIColor(red: 0.06, green: 0.10, blue: 0.20, alpha: 1)
                ],
                start: .zero,
                end: CGPoint(x: bounds.width, y: bounds.height),
                context: context
            )
            let gridStep = max(8, min(bounds.width, bounds.height) * 0.09)
            context.setStrokeColor(UIColor(red: 0.42, green: 0.72, blue: 0.98, alpha: 0.14).cgColor)
            context.setLineWidth(max(0.5, bounds.width * 0.0025))
            var gx = gridStep
            while gx < bounds.width {
                context.move(to: CGPoint(x: gx, y: 0))
                context.addLine(to: CGPoint(x: gx, y: bounds.height))
                gx += gridStep
            }
            var gy = gridStep
            while gy < bounds.height {
                context.move(to: CGPoint(x: 0, y: gy))
                context.addLine(to: CGPoint(x: bounds.width, y: gy))
                gy += gridStep
            }
            context.strokePath()

            // 几何圆规轨迹与切线
            context.setStrokeColor(UIColor(red: 0.56, green: 0.82, blue: 1.0, alpha: 0.34).cgColor)
            context.setLineWidth(max(0.9, min(bounds.width, bounds.height) * 0.005))
            let radius = min(bounds.width, bounds.height) * 0.30
            let center = CGPoint(x: bounds.width * 0.62, y: bounds.height * 0.62)
            context.strokeEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            context.strokeEllipse(in: CGRect(x: center.x - radius * 0.55, y: center.y - radius * 0.55, width: radius * 1.1, height: radius * 1.1))
            context.move(to: CGPoint(x: bounds.width * 0.14, y: bounds.height * 0.82))
            context.addLine(to: CGPoint(x: bounds.width * 0.88, y: bounds.height * 0.38))
            context.strokePath()

            // 顶部蓝图标题横线框
            context.setStrokeColor(UIColor.white.withAlphaComponent(0.42).cgColor)
            context.move(to: CGPoint(x: bounds.width * 0.14, y: bounds.height * 0.24))
            context.addLine(to: CGPoint(x: bounds.width * 0.68, y: bounds.height * 0.24))
            context.strokePath()

            drawSpineCrease(in: bounds, context: context, strength: 0.22)

        case .geometricWave:
            context.setFillColor(UIColor(red: 0.94, green: 0.96, blue: 0.98, alpha: 1).cgColor)
            context.fill(bounds)
            context.setStrokeColor(UIColor(red: 0.32, green: 0.48, blue: 0.72, alpha: 0.28).cgColor)
            context.setLineWidth(max(1.2, min(bounds.width, bounds.height) * 0.012))
            let rows = 8
            for r in 0..<rows {
                let y = bounds.height * (0.12 + CGFloat(r) * 0.11)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: -10, y: y))
                let segs = 4
                let segW = (bounds.width + 20) / CGFloat(segs)
                for s in 0..<segs {
                    let x0 = -10 + CGFloat(s) * segW
                    let amp = bounds.height * 0.032
                    path.addCurve(
                        to: CGPoint(x: x0 + segW, y: y),
                        control1: CGPoint(x: x0 + segW * 0.35, y: y - amp),
                        control2: CGPoint(x: x0 + segW * 0.65, y: y + amp)
                    )
                }
                context.addPath(path)
                context.strokePath()
            }
            drawSpineCrease(in: bounds, context: context, strength: 0.15)
        }
    }

    static func renderImage(
        style: CoverStyle,
        size: CGSize,
        scale: CGFloat = 2,
        customImage: UIImage? = nil
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, scale)
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            draw(style: style, in: ctx.cgContext, size: size, customImage: customImage)
        }
    }

    private static func drawLinearGradient(
        in rect: CGRect,
        colors: [UIColor],
        start: CGPoint,
        end: CGPoint,
        context: CGContext
    ) {
        let cgColors = colors.map(\.cgColor) as CFArray
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let gradient = CGGradient(colorsSpace: space, colors: cgColors, locations: nil) else { return }
        context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    private static func drawSpineCrease(in bounds: CGRect, context: CGContext, strength: CGFloat) {
        let creaseW = max(6, bounds.width * 0.065)
        drawLinearGradient(
            in: CGRect(x: 0, y: 0, width: creaseW, height: bounds.height),
            colors: [
                UIColor.black.withAlphaComponent(strength),
                UIColor.black.withAlphaComponent(strength * 0.2),
                UIColor.clear
            ],
            start: .zero,
            end: CGPoint(x: creaseW, y: 0),
            context: context
        )
        context.setFillColor(UIColor.white.withAlphaComponent(0.32).cgColor)
        context.fill(CGRect(x: max(4, creaseW * 0.68), y: 0, width: 0.8, height: bounds.height))
    }

    private static func drawAspectFill(_ image: UIImage, in bounds: CGRect, context: CGContext) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        context.saveGState()
        context.clip(to: bounds)
        let factor = max(bounds.width / image.size.width, bounds.height / image.size.height)
        let drawSize = CGSize(width: image.size.width * factor, height: image.size.height * factor)
        let drawRect = CGRect(
            x: bounds.midX - drawSize.width * 0.5,
            y: bounds.midY - drawSize.height * 0.5,
            width: drawSize.width,
            height: drawSize.height
        )
        image.draw(in: drawRect)
        context.restoreGState()
    }
}

/// 渲染在画布、书架或新建面板上的笔记本封面视图（带右侧微露书页厚度边与装订质感）。
struct CoverView: View {
    let cover: CoverStyle
    var customImage: UIImage? = nil
    var showsBookPagesEdge: Bool = true

    var body: some View {
        ZStack(alignment: .trailing) {
            if showsBookPagesEdge {
                // 右侧微露白纸书口叠层，赋予 GoodNotes 实体笔记本厚度感
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color(white: 0.96))
                    .padding(.vertical, 2.5)
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.6)
                            .padding(.vertical, 2.5)
                    }
            }

            GeometryReader { proxy in
                Canvas { canvasContext, size in
                    canvasContext.withCGContext { cg in
                        CoverArtworkRenderer.draw(
                            style: cover,
                            in: cg,
                            size: size,
                            customImage: customImage
                        )
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
            .padding(.trailing, showsBookPagesEdge ? 3.5 : 0)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 4,
                    bottomLeadingRadius: 4,
                    bottomTrailingRadius: 10,
                    topTrailingRadius: 10,
                    style: .continuous
                )
            )
            .overlay {
                UnevenRoundedRectangle(
                    topLeadingRadius: 4,
                    bottomLeadingRadius: 4,
                    bottomTrailingRadius: 10,
                    topTrailingRadius: 10,
                    style: .continuous
                )
                .strokeBorder(Color.black.opacity(0.10), lineWidth: 0.7)
                .padding(.trailing, showsBookPagesEdge ? 3.5 : 0)
            }
        }
    }
}
