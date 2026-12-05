import PDFKit
import SwiftUI
import UIKit

// MARK: - 矢量渲染

/// 用 Core Graphics 直接绘制 `PDFPage`，任何倍率下都保持矢量清晰。
enum PDFPageRenderer {
    /// 把 PDF 页离屏渲染成位图；`scale` 为像素倍率。
    static func render(
        page: PDFPage,
        size: CGSize,
        scale: CGFloat = 1,
        backgroundColor: UIColor = .white,
        extraRotation: Int = 0
    ) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            draw(
                page: page,
                in: rendererContext.cgContext,
                bounds: CGRect(origin: .zero, size: size),
                backgroundColor: backgroundColor,
                extraRotation: extraRotation
            )
        }
    }

    /// 把 PDF 页绘制到指定上下文的 `bounds` 中，等比居中并保留矢量信息。
    ///
    /// `CGPDFPage.getDrawingTransform` 会处理 `.cropBox` 与页面旋转，避免手动翻转
    /// PDF 坐标系时出现上下颠倒或旋转页面被裁切的问题。
    static func draw(
        page: PDFPage,
        in context: CGContext,
        bounds: CGRect,
        backgroundColor: UIColor? = .white,
        extraRotation: Int = 0
    ) {
        guard bounds.width > 0, bounds.height > 0, let cgPage = page.pageRef else { return }

        context.saveGState()
        context.clip(to: bounds)
        if let backgroundColor {
            context.setFillColor(backgroundColor.cgColor)
            context.fill(bounds)
        }

        // UIKit / UIGraphicsPDFRenderer 的上下文是 y 向下；翻转成 PDF 的 y 向上。
        context.translateBy(x: bounds.minX, y: bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        let pageRect = CGRect(origin: .zero, size: bounds.size)
        context.concatenate(
            cgPage.getDrawingTransform(.cropBox, rect: pageRect, rotate: Int32(extraRotation),
                                       preserveAspectRatio: true)
        )
        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        context.drawPDFPage(cgPage)
        context.restoreGState()
    }
}

// MARK: - 活跃页的矢量背景

/// SwiftUI 中的 PDF 矢量背景。
///
/// 底层使用 `CATiledLayer` 分块绘制：`EditorViewport` 把整本笔记放大到 400% 时，
/// 图层会按当前缩放倍率重新栅格化矢量文字与图形，而不是把 100% 位图放大。
struct PDFPageView: UIViewRepresentable {
    let url: URL
    let pageIndex: Int
    /// 当前编辑器缩放倍率（1...4）。变化时主动让瓦片重绘。
    var zoom: CGFloat = 1
    /// 首页配置完成时记录 `-perfProbe` 打开耗时，写入 accessibilityValue。
    var reportOpenTiming: Bool = false
    /// 页面旋转角度（0/90/180/270），与 PDF 内容一起旋转。
    var extraRotation: Int = 0

    func makeUIView(context: Context) -> TiledPDFView {
        TiledPDFView()
    }

    func updateUIView(_ view: TiledPDFView, context: Context) {
        view.configure(url: url, pageIndex: pageIndex, zoom: zoom,
                       reportOpenTiming: reportOpenTiming, extraRotation: extraRotation)
    }

    final class TiledPDFView: UIView {
        private var configuredURL: URL?
        private var configuredPageIndex = -1
        private var configuredZoom: CGFloat = 0
        private var configuredExtraRotation = 0
        private var document: PDFDocument?

        override class var layerClass: AnyClass { PDFTiledLayer.self }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isOpaque = true
            backgroundColor = .white
            if let tiled = layer as? PDFTiledLayer {
                tiled.tileSize = CGSize(width: 512, height: 512)
                tiled.levelsOfDetail = 4
                tiled.levelsOfDetailBias = 3
                tiled.contentsScale = UIScreen.main.scale
                tiled.isOpaque = true
                tiled.backgroundColor = UIColor.white.cgColor
            }
        }

        required init?(coder: NSCoder) { nil }

        func configure(url: URL, pageIndex: Int, zoom: CGFloat, reportOpenTiming: Bool,
                       extraRotation: Int) {
            guard let tiled = layer as? PDFTiledLayer else { return }

            if configuredURL != url || configuredPageIndex != pageIndex {
                configuredURL = url
                configuredPageIndex = pageIndex
                document = PDFDocumentCache.shared.document(at: url)
                tiled.page = document?.page(at: pageIndex)
                accessibilityIdentifier = "editor.pdf.page.\(pageIndex + 1)"
                accessibilityLabel = "PDF 第 \(pageIndex + 1) 页"
                isAccessibilityElement = true
                if reportOpenTiming, let millis = PerformanceProbe.finishNotebookOpen() {
                    accessibilityValue = String(format: "openMillis=%.0f", millis)
                }
            }

            let normalizedRotation = Page.normalizedRotation(extraRotation)
            if normalizedRotation != configuredExtraRotation {
                configuredExtraRotation = normalizedRotation
                tiled.extraRotation = normalizedRotation
            }

            if abs(zoom - configuredZoom) > 0.01 {
                configuredZoom = zoom
                // 缩放结束后强制重新栅格化，保证 400% 下按新倍率取用矢量瓦片。
                tiled.setNeedsDisplay()
            }

            let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
            if tiled.contentsScale != scale {
                tiled.contentsScale = scale
                tiled.setNeedsDisplay()
            }
        }
    }

    /// 以 PDF 坐标系绘制某个瓦片；颜色与页面读写在锁内取快照，避免后台绘制线程竞争。
    final class PDFTiledLayer: CATiledLayer {
        private let stateLock = NSLock()
        private var renderPage: PDFPage?
        private var renderExtraRotation = 0

        override class func fadeDuration() -> CFTimeInterval { 0 }

        var page: PDFPage? {
            get { stateLock.withLock { renderPage } }
            set {
                stateLock.withLock { renderPage = newValue }
                setNeedsDisplay()
            }
        }

        var extraRotation: Int {
            get { stateLock.withLock { renderExtraRotation } }
            set {
                stateLock.withLock { renderExtraRotation = Page.normalizedRotation(newValue) }
                setNeedsDisplay()
            }
        }

        override func draw(in context: CGContext) {
            let snapshot = stateLock.withLock { (renderPage, renderExtraRotation) }
            guard let page = snapshot.0 else {
                context.setFillColor(UIColor.white.cgColor)
                context.fill(bounds)
                return
            }
            PDFPageRenderer.draw(page: page, in: context, bounds: bounds,
                                 backgroundColor: .white, extraRotation: snapshot.1)
        }
    }
}

// MARK: - 非活跃页的轻量缩略图

/// 非活跃 PDF 页：优先命中缓存缩略图，未命中时异步离屏渲染，避免阻塞首屏打开与滚动。
struct PDFThumbnailView: View {
    let url: URL
    let pageIndex: Int
    let size: CGSize
    var extraRotation: Int = 0
    @State private var rendered: UIImage?

    private var normalizedRotation: Int {
        Page.normalizedRotation(extraRotation)
    }

    private var targetSize: CGSize {
        Self.thumbnailSize(for: size)
    }

    private var taskKey: String {
        "\(url.path)#\(pageIndex)#\(normalizedRotation)#"
            + "\(Int(targetSize.width.rounded()))x\(Int(targetSize.height.rounded()))"
    }

    var body: some View {
        let image = rendered ?? PDFDocumentCache.shared.cachedThumbnail(
            for: url,
            pageIndex: pageIndex,
            size: targetSize,
            extraRotation: normalizedRotation
        )
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: size.width, height: size.height)
                    .clipped()
            } else {
                Color.white
            }
        }
        .task(id: taskKey) {
            if let cached = PDFDocumentCache.shared.cachedThumbnail(
                for: url,
                pageIndex: pageIndex,
                size: targetSize,
                extraRotation: normalizedRotation
            ) {
                rendered = cached
                return
            }
            let target = targetSize
            let url = url
            let pageIndex = pageIndex
            let rotation = normalizedRotation
            let generated = await Task.detached(priority: .utility) {
                PDFDocumentCache.shared.thumbnail(for: url, pageIndex: pageIndex,
                                                  size: target, extraRotation: rotation)
            }.value
            guard !Task.isCancelled else { return }
            rendered = generated
        }
    }

    /// 缩略图最大宽度，限制 200 页 PDF 的离屏位图总量。
    static func thumbnailSize(for pageSize: CGSize) -> CGSize {
        let maximumWidth: CGFloat = 320
        guard pageSize.width > maximumWidth, pageSize.width > 0 else { return pageSize }
        let factor = maximumWidth / pageSize.width
        return CGSize(width: maximumWidth, height: pageSize.height * factor)
    }
}
