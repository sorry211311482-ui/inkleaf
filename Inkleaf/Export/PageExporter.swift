import SwiftUI
import UIKit
import PencilKit
import PDFKit

/// 把页面渲染为图片或 PDF（纸张、元素、笔迹）。
enum PageExporter {
    /// 单页图片。
    static func image(
        page: Page,
        drawing: PKDrawing,
        elements: [PageElement],
        imageURL: (UUID) -> URL?,
        width: CGFloat,
        scale: CGFloat = 2,
        pdfURL: ((UUID) -> URL?)? = nil
    ) -> UIImage {
        let size = CGSize(width: width, height: page.height(forWidth: width))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            draw(page: page, drawing: drawing, elements: elements, imageURL: imageURL,
                 pdfURL: pdfURL, size: size, in: context.cgContext, scale: scale)
        }
    }

    /// 单页 PNG 数据。
    static func pngData(
        page: Page,
        drawing: PKDrawing,
        elements: [PageElement],
        imageURL: (UUID) -> URL?,
        width: CGFloat,
        pdfURL: ((UUID) -> URL?)? = nil
    ) -> Data? {
        image(page: page, drawing: drawing, elements: elements, imageURL: imageURL,
              width: width, pdfURL: pdfURL).pngData()
    }

    /// 多页 PDF；每页尺寸按各自纸张 / PDF 比例计算。
    static func pdfData(
        pages: [(page: Page, drawing: PKDrawing, elements: [PageElement])],
        imageURL: (UUID) -> URL?,
        width: CGFloat,
        pdfURL: ((UUID) -> URL?)? = nil
    ) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: CGSize(width: width, height: width)))
        return renderer.pdfData { context in
            for item in pages {
                let size = CGSize(width: width, height: item.page.height(forWidth: width))
                context.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
                draw(
                    page: item.page,
                    drawing: item.drawing,
                    elements: item.elements,
                    imageURL: imageURL,
                    pdfURL: pdfURL,
                    size: size,
                    in: context.cgContext,
                    scale: 2
                )
            }
        }
    }

    // MARK: - 绘制

    private static func draw(
        page: Page,
        drawing: PKDrawing,
        elements: [PageElement],
        imageURL: (UUID) -> URL?,
        pdfURL: ((UUID) -> URL?)?,
        size: CGSize,
        in context: CGContext,
        scale: CGFloat
    ) {
        context.saveGState()

        if let source = page.pdfSource,
           drawPDFPage(source, pdfURL: pdfURL, size: size,
                       extraRotation: page.rotationDegrees, in: context) {
            // PDF 原页已作为矢量背景绘制；不再叠加纸张纹理。
        } else {
            // 纸张底色
            let surface = UIColor(page.paperFormat.color.surface)
            context.setFillColor(surface.cgColor)
            context.fill(CGRect(origin: .zero, size: size))
            drawPaper(context, template: page.template, color: page.paperFormat.color, size: size)
        }

        // 元素层（图片 → 形状 → 文本），位于笔迹下方
        for element in elements {
            switch element {
            case .image(let image):
                drawImage(image, in: context, imageURL: imageURL)
            case .shape(let shape):
                drawShape(shape, in: context)
            case .text(let text):
                drawText(text, in: context)
            case .tape:
                break // Tape covers both the base elements and the ink below it.
            }
        }

        // 笔迹
        let ink = drawing.image(from: CGRect(origin: .zero, size: size), scale: scale)
        ink.draw(in: CGRect(origin: .zero, size: size))
        for case .tape(let tape) in elements {
            context.saveGState()
            context.translateBy(x: tape.center.x, y: tape.center.y)
            context.rotate(by: tape.angle.radians)
            let rect = CGRect(x: -(tape.length + tape.thickness) / 2, y: -tape.thickness / 2,
                              width: tape.length + tape.thickness, height: tape.thickness)
            let path = CGPath(roundedRect: rect, cornerWidth: tape.thickness / 2,
                              cornerHeight: tape.thickness / 2, transform: nil)
            let color = UIColor(tape.color.color)
            context.addPath(path)
            context.setFillColor(color.withAlphaComponent(tape.isRevealed ? 0.18 : 0.96).cgColor)
            context.fillPath()
            if tape.isRevealed {
                context.addPath(path)
                context.setStrokeColor(color.withAlphaComponent(0.80).cgColor)
                context.setLineWidth(1)
                context.setLineDash(phase: 0, lengths: [4, 3])
                context.strokePath()
            }
            context.restoreGState()
        }
        context.restoreGState()
    }

    /// 把 PDF 原页矢量绘制到导出上下文；失败时返回 false 回退到纸张背景。
    private static func drawPDFPage(
        _ source: PDFPageSource,
        pdfURL: ((UUID) -> URL?)?,
        size: CGSize,
        extraRotation: Int,
        in context: CGContext
    ) -> Bool {
        guard let pdfURL,
              let url = pdfURL(source.assetID),
              let document = PDFDocumentCache.shared.document(at: url),
              let page = document.page(at: source.pageIndex)
        else { return false }
        PDFPageRenderer.draw(
            page: page,
            in: context,
            bounds: CGRect(origin: .zero, size: size),
            backgroundColor: .white,
            extraRotation: extraRotation
        )
        return true
    }

    private static func drawPaper(_ context: CGContext, template: PaperTemplate, color: PaperColor, size: CGSize) {
        guard template != .blank else { return }
        let position: CGFloat = 28
        let ink = CGColor(gray: color == .dark ? 1 : 0, alpha: 0.16)
        let rows = stride(from: position, to: size.height, by: position)
        let columns = stride(from: position, to: size.width, by: position)

        if template == .dotted {
            context.setFillColor(CGColor(gray: color == .dark ? 1 : 0, alpha: 0.28))
            for y in rows {
                for x in columns {
                    context.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                }
            }
            return
        }

        context.setStrokeColor(ink)
        context.setLineWidth(0.8)
        for y in rows {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: size.width, y: y))
        }
        if template == .grid {
            for x in columns {
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: x, y: size.height))
            }
        }
        context.strokePath()

        if template == .cornell {
            let summaryTop = size.height * 0.78
            context.setStrokeColor(CGColor(gray: color == .dark ? 1 : 0, alpha: 0.35))
            context.setLineWidth(1.4)
            context.move(to: CGPoint(x: 96, y: 0))
            context.addLine(to: CGPoint(x: 96, y: summaryTop))
            context.move(to: CGPoint(x: 0, y: summaryTop))
            context.addLine(to: CGPoint(x: size.width, y: summaryTop))
            context.strokePath()
        }
    }

    private static func drawShape(_ shape: ShapeElement, in context: CGContext) {
        let path = CGMutablePath()
        let start = shape.start
        let end = shape.end
        switch shape.kind {
        case .line:
            path.move(to: start); path.addLine(to: end)
        case .arrow:
            path.move(to: start); path.addLine(to: end)
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length = min(24, hypot(end.x - start.x, end.y - start.y) * 0.35)
            for offset in [-CGFloat.pi / 6, CGFloat.pi / 6] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - length * cos(angle + offset), y: end.y - length * sin(angle + offset)))
            }
        case .rectangle:
            path.addRect(CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized)
        case .ellipse:
            path.addEllipse(in: CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized)
        case .triangle:
            let rect = CGRect(x: start.x, y: start.y, width: end.x - start.x, height: end.y - start.y).standardized
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
        if let fill = shape.fill {
            context.setFillColor(UIColor(fill.color).cgColor)
            context.addPath(path)
            context.fillPath()
        }
        context.setStrokeColor(UIColor(shape.stroke.color).cgColor)
        context.setLineWidth(shape.lineWidth)
        context.addPath(path)
        context.strokePath()
    }

    private static func drawText(_ text: TextElement, in context: CGContext) {
        guard !text.text.isEmpty else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: TextElement.fontSize),
            .foregroundColor: UIColor(text.color.color),
            .paragraphStyle: paragraph
        ]
        let rect = CGRect(x: text.origin.x, y: text.origin.y, width: text.width, height: CGFloat.greatestFiniteMagnitude)
        let height = (text.text as NSString).boundingRect(
            with: CGSize(width: text.width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            attributes: attributes,
            context: nil
        ).height
        (text.text as NSString).draw(
            with: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: height),
            options: [.usesLineFragmentOrigin],
            attributes: attributes,
            context: nil
        )
    }

    private static func drawImage(_ element: ImageElement, in context: CGContext, imageURL: (UUID) -> URL?) {
        guard let url = imageURL(element.assetID), let image = UIImage(contentsOfFile: url.path) else { return }
        let frame = element.frame
        context.saveGState()
        context.translateBy(x: frame.midX, y: frame.midY)
        context.rotate(by: element.angle)
        context.translateBy(x: -frame.midX, y: -frame.midY)
        context.clip(to: frame)
        image.draw(in: frame)
        context.restoreGState()
    }
}
