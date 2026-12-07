import SwiftUI
import UIKit

extension PaperColor {
    var surface: Color {
        switch self {
        case .white: return .white
        case .cream: return Color(red: 0.973, green: 0.961, blue: 0.902)
        case .sage: return Color(red: 0.910, green: 0.949, blue: 0.914)
        case .softGray: return Color(red: 0.945, green: 0.949, blue: 0.957)
        case .dark: return Color(red: 0.12, green: 0.13, blue: 0.16)
        }
    }

    var uiColor: UIColor {
        switch self {
        case .white: return .white
        case .cream: return UIColor(red: 0.973, green: 0.961, blue: 0.902, alpha: 1)
        case .sage: return UIColor(red: 0.910, green: 0.949, blue: 0.914, alpha: 1)
        case .softGray: return UIColor(red: 0.945, green: 0.949, blue: 0.957, alpha: 1)
        case .dark: return UIColor(red: 0.12, green: 0.13, blue: 0.16, alpha: 1)
        }
    }
}

/// 统一纸张底纹矢量渲染引擎（对齐 GoodNotes 真实 A4 / B5 物理毫米比例：标准横线约 6.9mm / ~38 行，方格点阵约 5.8mm / ~36 列）。
enum PaperPatternRenderer {
    static func unitScale(for pageSize: CGSize, paperSize: PaperSize? = nil) -> CGFloat {
        let canonicalWidth: CGFloat
        if let paperSize {
            canonicalWidth = paperSize.canonicalWidthPoints
        } else if pageSize.width > 1500 {
            canonicalWidth = PaperSize.whiteboard.canonicalWidthPoints
        } else if pageSize.width > pageSize.height * 1.05 {
            canonicalWidth = PaperSize.landscapeA4.canonicalWidthPoints
        } else {
            canonicalWidth = PaperSize.a4.canonicalWidthPoints
        }
        return max(0.08, pageSize.width / canonicalWidth)
    }

    static func draw(
        in context: CGContext,
        template: PaperTemplate,
        color: PaperColor,
        paperSize: PaperSize? = nil,
        pageSize: CGSize,
        clipRect: CGRect? = nil,
        isThumbnail: Bool = false
    ) {
        guard template != .blank, pageSize.width > 2, pageSize.height > 2 else { return }
        let page = CGRect(origin: .zero, size: pageSize)
        let rect = (clipRect ?? page).insetBy(dx: -4, dy: -4).intersection(page)
        guard !rect.isEmpty else { return }

        let u = unitScale(for: pageSize, paperSize: paperSize)
        let thumbBoost: CGFloat = isThumbnail ? 1.55 : 1.0
        let isDark = color == .dark

        func ink(_ lightAlpha: CGFloat, _ darkAlpha: CGFloat? = nil) -> CGColor {
            let alpha = isDark ? (darkAlpha ?? lightAlpha * 1.15) : lightAlpha
            return CGColor(gray: isDark ? 1.0 : 0.12, alpha: min(1, alpha * (isThumbnail ? 1.25 : 1.0)))
        }

        let accentCoral = isDark
            ? UIColor(red: 0.92, green: 0.48, blue: 0.48, alpha: 0.52).cgColor
            : UIColor(red: 0.84, green: 0.36, blue: 0.36, alpha: 0.42).cgColor
        let accentBlue = isDark
            ? UIColor(red: 0.48, green: 0.68, blue: 0.96, alpha: 0.45).cgColor
            : UIColor(red: 0.24, green: 0.47, blue: 0.82, alpha: 0.36).cgColor

        let baseLineWidth = max(isThumbnail ? 0.55 : 0.65, 0.72 * u * thumbBoost)

        switch template {
        case .blank:
            return

        case .dotted:
            let step = max(isThumbnail ? 6.5 : 8.0, 16.5 * u * thumbBoost)
            let radius = max(isThumbnail ? 0.68 : 0.85, 1.0 * u * thumbBoost)
            context.setFillColor(ink(0.30, 0.34))
            for y in marks(rect.minY, min(rect.maxY, pageSize.height - step * 0.4), step: step, origin: step) {
                for x in marks(rect.minX, min(rect.maxX, pageSize.width - step * 0.4), step: step, origin: step) {
                    context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                }
            }

        case .grid:
            let step = max(isThumbnail ? 6.5 : 8.0, 16.5 * u * thumbBoost)
            context.setStrokeColor(ink(0.16, 0.20))
            context.setLineWidth(baseLineWidth)
            for y in marks(rect.minY, pageSize.height, step: step, origin: step) {
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            for x in marks(rect.minX, pageSize.width, step: step, origin: step) {
                context.move(to: CGPoint(x: x, y: rect.minY))
                context.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            context.strokePath()

        case .engineeringGrid:
            let step = max(isThumbnail ? 5.5 : 7.0, 14.2 * u * thumbBoost)
            context.setStrokeColor(ink(0.11, 0.14))
            context.setLineWidth(baseLineWidth * 0.85)
            var idxY = Int(max(1, ceil(rect.minY / step)))
            while CGFloat(idxY) * step < rect.maxY {
                if idxY % 5 != 0 {
                    let y = CGFloat(idxY) * step
                    context.move(to: CGPoint(x: rect.minX, y: y))
                    context.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                idxY += 1
            }
            var idxX = Int(max(1, ceil(rect.minX / step)))
            while CGFloat(idxX) * step < rect.maxX {
                if idxX % 5 != 0 {
                    let x = CGFloat(idxX) * step
                    context.move(to: CGPoint(x: x, y: rect.minY))
                    context.addLine(to: CGPoint(x: x, y: rect.maxY))
                }
                idxX += 1
            }
            context.strokePath()

            let majorStep = step * 5
            context.setStrokeColor(accentBlue)
            context.setLineWidth(baseLineWidth * 1.35)
            for y in marks(rect.minY, pageSize.height, step: majorStep, origin: majorStep) {
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            for x in marks(rect.minX, pageSize.width, step: majorStep, origin: majorStep) {
                context.move(to: CGPoint(x: x, y: rect.minY))
                context.addLine(to: CGPoint(x: x, y: rect.maxY))
            }
            context.strokePath()

        case .lined, .ruledWide:
            let rawStep: CGFloat = template == .lined ? 19.6 : 25.5
            let step = max(isThumbnail ? (template == .lined ? 6.8 : 9.0) : 9.0, rawStep * u * thumbBoost)
            let topMargin = isThumbnail ? step * 1.6 : max(24, 46.0 * u)
            let bottomLimit = pageSize.height - (isThumbnail ? step * 0.7 : max(14, 24.0 * u))
            let sideInset = isThumbnail ? 0 : max(0, 22.0 * u)

            // 顶部标题分隔横线（与 GoodNotes 横线纸一致留出页眉标题区）
            if rect.minY <= topMargin + 2 {
                context.setStrokeColor(ink(0.24, 0.28))
                context.setLineWidth(baseLineWidth * 1.3)
                context.move(to: CGPoint(x: max(sideInset, rect.minX), y: topMargin))
                context.addLine(to: CGPoint(x: min(pageSize.width - sideInset, rect.maxX), y: topMargin))
                context.strokePath()
            }

            context.setStrokeColor(ink(0.16, 0.20))
            context.setLineWidth(baseLineWidth)
            for y in marks(max(rect.minY, topMargin + step), min(rect.maxY, bottomLimit), step: step, origin: topMargin + step) {
                context.move(to: CGPoint(x: max(sideInset, rect.minX), y: y))
                context.addLine(to: CGPoint(x: min(pageSize.width - sideInset, rect.maxX), y: y))
            }
            context.strokePath()

        case .cornell:
            let step = max(isThumbnail ? 6.8 : 9.0, 19.6 * u * thumbBoost)
            let headerY = isThumbnail ? pageSize.height * 0.13 : max(28, 52.0 * u)
            let summaryTop = pageSize.height * 0.79
            let cueX = pageSize.width * 0.28

            context.setStrokeColor(ink(0.15, 0.19))
            context.setLineWidth(baseLineWidth)
            for y in marks(max(rect.minY, headerY + step), min(rect.maxY, summaryTop - 2), step: step, origin: headerY + step) {
                context.move(to: CGPoint(x: max(cueX, rect.minX), y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            context.strokePath()

            context.setStrokeColor(accentCoral)
            context.setLineWidth(baseLineWidth * 1.65)
            context.move(to: CGPoint(x: 0, y: headerY))
            context.addLine(to: CGPoint(x: pageSize.width, y: headerY))
            context.move(to: CGPoint(x: cueX, y: headerY))
            context.addLine(to: CGPoint(x: cueX, y: summaryTop))
            context.move(to: CGPoint(x: 0, y: summaryTop))
            context.addLine(to: CGPoint(x: pageSize.width, y: summaryTop))
            context.strokePath()

        case .twoColumn:
            let step = max(isThumbnail ? 6.8 : 9.0, 19.6 * u * thumbBoost)
            let headerY = isThumbnail ? pageSize.height * 0.12 : max(26, 48.0 * u)
            let bottomLimit = pageSize.height - (isThumbnail ? step * 0.7 : max(14, 24.0 * u))
            let midX = pageSize.width * 0.5
            let margin = isThumbnail ? pageSize.width * 0.05 : max(12, 22.0 * u)
            let colGap = isThumbnail ? pageSize.width * 0.04 : max(10, 16.0 * u)

            context.setStrokeColor(ink(0.16, 0.20))
            context.setLineWidth(baseLineWidth)
            for y in marks(max(rect.minY, headerY + step), min(rect.maxY, bottomLimit), step: step, origin: headerY + step) {
                context.move(to: CGPoint(x: margin, y: y))
                context.addLine(to: CGPoint(x: midX - colGap * 0.5, y: y))
                context.move(to: CGPoint(x: midX + colGap * 0.5, y: y))
                context.addLine(to: CGPoint(x: pageSize.width - margin, y: y))
            }
            context.strokePath()

            context.setStrokeColor(accentBlue)
            context.setLineWidth(baseLineWidth * 1.5)
            context.move(to: CGPoint(x: margin, y: headerY))
            context.addLine(to: CGPoint(x: pageSize.width - margin, y: headerY))
            context.move(to: CGPoint(x: midX, y: headerY + step * 0.4))
            context.addLine(to: CGPoint(x: midX, y: bottomLimit))
            context.strokePath()

        case .legal:
            let step = max(isThumbnail ? 7.0 : 9.2, 20.2 * u * thumbBoost)
            let headerY = isThumbnail ? pageSize.height * 0.13 : max(28, 50.0 * u)
            let bottomLimit = pageSize.height - (isThumbnail ? step * 0.6 : max(14, 22.0 * u))
            let marginX = pageSize.width * 0.13

            context.setStrokeColor(accentBlue)
            context.setLineWidth(baseLineWidth)
            for y in marks(max(rect.minY, headerY + step), min(rect.maxY, bottomLimit), step: step, origin: headerY + step) {
                context.move(to: CGPoint(x: 0, y: y))
                context.addLine(to: CGPoint(x: pageSize.width, y: y))
            }
            context.strokePath()

            // 拍纸簿标志性顶栏双线与左侧双红竖线
            let gap = max(1.8, 3.0 * u * thumbBoost)
            context.setStrokeColor(accentCoral)
            context.setLineWidth(baseLineWidth * 1.35)
            context.move(to: CGPoint(x: 0, y: headerY))
            context.addLine(to: CGPoint(x: pageSize.width, y: headerY))
            context.move(to: CGPoint(x: 0, y: headerY + gap))
            context.addLine(to: CGPoint(x: pageSize.width, y: headerY + gap))
            context.move(to: CGPoint(x: marginX, y: 0))
            context.addLine(to: CGPoint(x: marginX, y: pageSize.height))
            context.move(to: CGPoint(x: marginX + gap, y: 0))
            context.addLine(to: CGPoint(x: marginX + gap, y: pageSize.height))
            context.strokePath()

        case .todo:
            let step = max(isThumbnail ? 8.2 : 11.0, 23.5 * u * thumbBoost)
            let headerY = isThumbnail ? pageSize.height * 0.13 : max(28, 52.0 * u)
            let bottomLimit = pageSize.height - (isThumbnail ? step * 0.6 : max(16, 26.0 * u))
            let margin = isThumbnail ? pageSize.width * 0.08 : max(16, 34.0 * u)
            let boxSize = min(step * 0.52, isThumbnail ? 4.8 : max(7, 11.5 * u))

            context.setStrokeColor(ink(0.24, 0.28))
            context.setLineWidth(baseLineWidth * 1.4)
            context.move(to: CGPoint(x: margin, y: headerY))
            context.addLine(to: CGPoint(x: pageSize.width - margin, y: headerY))
            context.strokePath()

            context.setStrokeColor(ink(0.16, 0.20))
            context.setLineWidth(baseLineWidth)
            for y in marks(max(rect.minY, headerY + step), min(rect.maxY, bottomLimit), step: step, origin: headerY + step) {
                let boxRect = CGRect(x: margin, y: y - boxSize - baseLineWidth, width: boxSize, height: boxSize)
                let boxPath = CGPath(roundedRect: boxRect, cornerWidth: boxSize * 0.22, cornerHeight: boxSize * 0.22, transform: nil)
                context.addPath(boxPath)
                context.move(to: CGPoint(x: margin + boxSize + boxSize * 0.65, y: y))
                context.addLine(to: CGPoint(x: pageSize.width - margin, y: y))
            }
            context.strokePath()

        case .weeklyPlanner:
            let padX = pageSize.width * 0.055
            let topY = pageSize.height * 0.10
            let bottomY = pageSize.height * 0.95
            let gap = pageSize.width * 0.03
            let colW = (pageSize.width - padX * 2 - gap) / 2
            let rowsCount = 4
            let rowH = (bottomY - topY - gap * CGFloat(rowsCount - 1)) / CGFloat(rowsCount)

            context.setStrokeColor(ink(0.22, 0.26))
            context.setLineWidth(baseLineWidth * 1.25)
            context.move(to: CGPoint(x: padX, y: topY * 0.68))
            context.addLine(to: CGPoint(x: pageSize.width - padX, y: topY * 0.68))
            for r in 0..<rowsCount {
                for c in 0..<2 {
                    let bx = padX + CGFloat(c) * (colW + gap)
                    let by = topY + CGFloat(r) * (rowH + gap)
                    let cellRect = CGRect(x: bx, y: by, width: colW, height: rowH)
                    let rounded = CGPath(roundedRect: cellRect, cornerWidth: max(2, 6 * u), cornerHeight: max(2, 6 * u), transform: nil)
                    context.addPath(rounded)
                    let titleBarY = by + rowH * 0.22
                    context.move(to: CGPoint(x: bx, y: titleBarY))
                    context.addLine(to: CGPoint(x: bx + colW, y: titleBarY))
                }
            }
            context.strokePath()

        case .monthlyPlanner:
            let padX = pageSize.width * 0.05
            let topY = pageSize.height * 0.13
            let bottomY = pageSize.height * 0.94
            let gridW = pageSize.width - padX * 2
            let gridH = bottomY - topY
            let cols = 7
            let rows = 5

            context.setStrokeColor(ink(0.22, 0.26))
            context.setLineWidth(baseLineWidth * 1.15)
            context.stroke(CGRect(x: padX, y: topY, width: gridW, height: gridH))
            for c in 1..<cols {
                let x = padX + gridW * CGFloat(c) / CGFloat(cols)
                context.move(to: CGPoint(x: x, y: topY))
                context.addLine(to: CGPoint(x: x, y: bottomY))
            }
            for r in 1..<rows {
                let y = topY + gridH * CGFloat(r) / CGFloat(rows)
                context.move(to: CGPoint(x: padX, y: y))
                context.addLine(to: CGPoint(x: padX + gridW, y: y))
            }
            context.move(to: CGPoint(x: padX, y: topY * 0.62))
            context.addLine(to: CGPoint(x: padX + gridW, y: topY * 0.62))
            context.strokePath()

        case .flashcard:
            let splitY = pageSize.height * 0.45
            let pad = pageSize.width * 0.055
            let step = max(isThumbnail ? 7.0 : 9.0, 20.0 * u * thumbBoost)

            // 下半部分「答案区」辅助淡横线
            context.setStrokeColor(ink(0.12, 0.16))
            context.setLineWidth(baseLineWidth * 0.9)
            for y in marks(splitY + step * 1.3, pageSize.height - pad, step: step, origin: splitY + step * 1.3) {
                context.move(to: CGPoint(x: pad, y: y))
                context.addLine(to: CGPoint(x: pageSize.width - pad, y: y))
            }
            context.strokePath()

            // 问题 / 答案分界虚线
            context.saveGState()
            context.setStrokeColor(accentBlue)
            context.setLineWidth(baseLineWidth * 1.6)
            let dash = max(3, 6 * u * thumbBoost)
            context.setLineDash(phase: 0, lengths: [dash, dash * 0.75])
            context.move(to: CGPoint(x: pad * 0.6, y: splitY))
            context.addLine(to: CGPoint(x: pageSize.width - pad * 0.6, y: splitY))
            context.strokePath()
            context.restoreGState()

            if !isThumbnail {
                let badgeFont = UIFont.systemFont(ofSize: max(9, 11 * u), weight: .bold)
                let qAttr: [NSAttributedString.Key: Any] = [
                    .font: badgeFont,
                    .foregroundColor: UIColor(cgColor: accentBlue)
                ]
                ("QUESTION · 问题" as NSString).draw(at: CGPoint(x: pad, y: max(10, 16 * u)), withAttributes: qAttr)
                ("ANSWER · 答案" as NSString).draw(at: CGPoint(x: pad, y: splitY + max(8, 12 * u)), withAttributes: qAttr)
            }

        case .music:
            let staves = isThumbnail ? 5 : 10
            let marginX = pageSize.width * 0.07
            let topMargin = pageSize.height * 0.09
            let usableH = pageSize.height * 0.84
            let staffPitch = usableH / CGFloat(staves)
            let lineGap = min(staffPitch * 0.11, max(isThumbnail ? 1.5 : 2.2, 4.4 * u * thumbBoost))

            context.setStrokeColor(ink(0.22, 0.26))
            context.setLineWidth(baseLineWidth * 0.95)
            for s in 0..<staves {
                let base = topMargin + CGFloat(s) * staffPitch
                for l in 0..<5 {
                    let y = base + CGFloat(l) * lineGap
                    context.move(to: CGPoint(x: marginX, y: y))
                    context.addLine(to: CGPoint(x: pageSize.width - marginX, y: y))
                }
            }
            context.strokePath()
        }
    }

    private static func marks(_ minimum: CGFloat, _ maximum: CGFloat, step: CGFloat, origin: CGFloat) -> StrideTo<CGFloat> {
        guard step > 0.5, maximum > origin else { return stride(from: 1, to: 0, by: 1) }
        let k = max(0, ceil((minimum - origin) / step))
        let start = origin + k * step
        return stride(from: start, to: maximum, by: step)
    }
}

/// 逐块绘制纸张纹理，让长卷与大尺寸白板可以平滑缩放而无需为整页分配巨型位图。
struct PaperBackground: UIViewRepresentable {
    let template: PaperTemplate
    var color: PaperColor = .white
    var paperSize: PaperSize? = nil

    func makeUIView(context: Context) -> SurfaceView {
        let surface = SurfaceView()
        surface.isUserInteractionEnabled = false
        surface.isOpaque = false
        surface.backgroundColor = .clear
        return surface
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.template = template
        view.paperColor = color
        view.paperSize = paperSize
        view.updateTiles()
    }

    final class SurfaceView: UIView {
        override class var layerClass: AnyClass { PaperTiles.self }
        var template: PaperTemplate = .blank
        var paperColor: PaperColor = .white
        var paperSize: PaperSize? = nil

        override init(frame: CGRect) {
            super.init(frame: frame)
            if let tiles = layer as? PaperTiles {
                tiles.isOpaque = false
                tiles.tileSize = CGSize(width: 512, height: 512)
                tiles.levelsOfDetail = 1
                tiles.levelsOfDetailBias = 2
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateTiles()
        }

        func updateTiles() {
            guard let tiles = layer as? PaperTiles else { return }
            let scale = max(1, traitCollection.displayScale)
            if scale != tiles.contentsScale { tiles.contentsScale = scale }
            tiles.update(template: template, color: paperColor, paperSize: paperSize, size: bounds.size)
        }
    }

    private final class PaperTiles: CATiledLayer {
        private struct Style: Equatable {
            var template: PaperTemplate = .blank
            var color: PaperColor = .white
            var paperSize: PaperSize? = nil
            var size: CGSize = .zero
        }

        private let lock = NSLock()
        private var paperStyle = Style()

        override class func fadeDuration() -> CFTimeInterval { 0 }

        func update(template: PaperTemplate, color: PaperColor, paperSize: PaperSize?, size: CGSize) {
            let next = Style(template: template, color: color, paperSize: paperSize, size: size)
            let changed = lock.withLock {
                guard paperStyle != next else { return false }
                paperStyle = next
                return true
            }
            if changed { setNeedsDisplay() }
        }

        override func draw(in context: CGContext) {
            let style = lock.withLock { paperStyle }
            PaperPatternRenderer.draw(
                in: context,
                template: style.template,
                color: style.color,
                paperSize: style.paperSize,
                pageSize: style.size,
                clipRect: context.boundingBoxOfClipPath
            )
        }
    }
}

/// 用于弹窗与模板画廊的微缩纸张纹理预览。
struct PaperTemplateThumbnailView: View {
    let template: PaperTemplate
    var color: PaperColor = .white
    var paperSize: PaperSize = .a4

    var body: some View {
        GeometryReader { proxy in
            Canvas { canvasContext, size in
                canvasContext.withCGContext { cg in
                    cg.setFillColor(color.uiColor.cgColor)
                    cg.fill(CGRect(origin: .zero, size: size))
                    PaperPatternRenderer.draw(
                        in: cg,
                        template: template,
                        color: color,
                        paperSize: paperSize,
                        pageSize: size,
                        isThumbnail: true
                    )
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }
}

#Preview {
    HStack(spacing: 12) {
        PaperBackground(template: .lined, color: .cream).frame(width: 200, height: 280)
        PaperBackground(template: .twoColumn, color: .cream).frame(width: 200, height: 280)
        PaperBackground(template: .todo, color: .white).frame(width: 200, height: 280)
    }
}
