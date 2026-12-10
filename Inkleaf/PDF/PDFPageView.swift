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
        format.preferredRange = .standard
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

    /// 计算将 PDF 页（考虑 `.cropBox`、原生 `/Rotate` 与 `extraRotation`）等比铺满
    /// `rect` 的完整仿射变换。
    ///
    /// 与 `CGPDFPage.getDrawingTransform` 不同，这里**允许按比例放大超过 1:1**：
    /// 在 iPad 宽屏、纵屏或导出高分辨率图像时，A4 / Letter / B5 PDF 会矢量无损地
    /// 铺满整张白纸，不再被死锁在 1:1 而在纸张内部留出巨大假白边。
    static func drawingTransform(
        for page: PDFPage,
        in rect: CGRect,
        extraRotation: Int = 0
    ) -> CGAffineTransform? {
        guard rect.width > 0, rect.height > 0, let cgPage = page.pageRef else { return nil }
        return drawingTransform(for: cgPage, in: rect, extraRotation: extraRotation)
    }

    static func drawingTransform(
        for cgPage: CGPDFPage,
        in rect: CGRect,
        extraRotation: Int = 0
    ) -> CGAffineTransform? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        let cropBox = effectiveCropBox(of: cgPage)
        guard !cropBox.isEmpty else { return nil }

        let totalRotation = (((Int(cgPage.rotationAngle) + Page.normalizedRotation(extraRotation)) % 360) + 360) % 360
        let rotationTransform: CGAffineTransform
        let rotatedSize: CGSize
        switch totalRotation {
        case 90:
            rotationTransform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)
            rotatedSize = CGSize(width: cropBox.height, height: cropBox.width)
        case 180:
            rotationTransform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)
            rotatedSize = cropBox.size
        case 270:
            rotationTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)
            rotatedSize = CGSize(width: cropBox.height, height: cropBox.width)
        default:
            rotationTransform = .identity
            rotatedSize = cropBox.size
        }
        guard rotatedSize.width > 0, rotatedSize.height > 0 else { return nil }

        let scale = min(rect.width / rotatedSize.width, rect.height / rotatedSize.height)
        return CGAffineTransform(translationX: -cropBox.midX, y: -cropBox.midY)
            .concatenating(rotationTransform)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
    }

    private static func effectiveCropBox(of cgPage: CGPDFPage) -> CGRect {
        let crop = cgPage.getBoxRect(.cropBox)
        if !crop.isEmpty { return crop }
        return cgPage.getBoxRect(.mediaBox)
    }

    /// 把 PDF 页绘制到指定上下文的 `bounds` 中，等比铺满居中并保留矢量信息。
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
        if let transform = drawingTransform(for: cgPage, in: pageRect, extraRotation: extraRotation) {
            context.concatenate(transform)
            let cropBox = effectiveCropBox(of: cgPage)
            if !cropBox.isEmpty {
                context.clip(to: cropBox)
            }
        }
        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        context.drawPDFPage(cgPage)
        context.restoreGState()
    }
}

// MARK: - 活跃页的矢量背景

/// SwiftUI 中的 PDF 页面背景。
///
/// 采用「高清位图底图 + 高缩放矢量瓦片叠加」双层架构：
/// - 100% 浏览与滑动翻页时直接命中 `PDFDocumentCache` 的屏幕适配高清位图，
///   彻底避免每翻一页触发 `CATiledLayer` 十余次 512×512 瓦片重绘造成的掉帧与闪白；
/// - 放大超过 `1.05x` 时叠加 `CATiledLayer` 矢量瓦片，保证 400% 下文字与公式依旧矢量锐利，
///   同时底图在下方托底，缩放切换全程零白屏。
struct PDFPageView: UIViewRepresentable {
    let url: URL
    let pageIndex: Int
    /// 当前编辑器缩放倍率（1...4）。超过 1.05 时启用矢量瓦片叠加层。
    var zoom: CGFloat = 1
    /// 首页配置完成时记录 `-perfProbe` 打开耗时，写入 accessibilityValue。
    var reportOpenTiming: Bool = false
    /// 页面旋转角度（0/90/180/270），与 PDF 内容一起旋转。
    var extraRotation: Int = 0
    /// 期望显示点尺寸；传入后首帧即可在 layoutSubviews 前命中预渲染缓存。
    var pageSize: CGSize? = nil

    func makeUIView(context: Context) -> TiledPDFView {
        TiledPDFView()
    }

    func updateUIView(_ view: TiledPDFView, context: Context) {
        view.configure(
            url: url,
            pageIndex: pageIndex,
            zoom: zoom,
            reportOpenTiming: reportOpenTiming,
            extraRotation: extraRotation,
            expectedSize: pageSize
        )
    }

    final class TiledPDFView: UIView {
        static let tiledZoomThreshold: CGFloat = 1.05

        private let baseImageView = UIImageView()
        private let tiledOverlayView = TiledOverlayView()

        /// 供测试核对的高缩放矢量瓦片图层。
        var vectorTiledLayer: PDFTiledLayer { tiledOverlayView.tiledLayer }
        /// 供测试核对 100% 浏览时瓦片层是否隐藏（仅放大 >1.05x 时激活）。
        var isTiledOverlayHidden: Bool { tiledOverlayView.isHidden }

        private var configuredURL: URL?
        private var configuredPageIndex = -1
        private var configuredZoom: CGFloat = 0
        private var configuredExtraRotation = 0
        private var expectedSize: CGSize?
        private var renderedTargetSize: CGSize = .zero
        private var renderedDisplayScale: CGFloat = 0
        private var pendingLoadToken: UUID?
        private var document: PDFDocument?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isOpaque = true
            backgroundColor = .white

            baseImageView.frame = bounds
            baseImageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            baseImageView.contentMode = .scaleAspectFit
            baseImageView.isOpaque = true
            baseImageView.backgroundColor = .white
            baseImageView.isUserInteractionEnabled = false
            addSubview(baseImageView)

            tiledOverlayView.frame = bounds
            tiledOverlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            tiledOverlayView.isHidden = true
            addSubview(tiledOverlayView)
        }

        deinit {
            PDFDocumentCache.shared.cancelPageImageLoad(pendingLoadToken)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            refreshBaseImageIfNeeded(force: false)
        }

        func configure(
            url: URL,
            pageIndex: Int,
            zoom: CGFloat,
            reportOpenTiming: Bool,
            extraRotation: Int,
            expectedSize: CGSize? = nil
        ) {
            let pageChanged = configuredURL != url || configuredPageIndex != pageIndex
            let normalizedRotation = Page.normalizedRotation(extraRotation)
            let rotationChanged = normalizedRotation != configuredExtraRotation
            self.expectedSize = expectedSize

            if pageChanged {
                PDFDocumentCache.shared.cancelPageImageLoad(pendingLoadToken)
                pendingLoadToken = nil
                configuredURL = url
                configuredPageIndex = pageIndex
                renderedTargetSize = .zero
                document = PDFDocumentCache.shared.document(at: url)
                accessibilityIdentifier = "editor.pdf.page.\(pageIndex + 1)"
                accessibilityLabel = "PDF 第 \(pageIndex + 1) 页"
                isAccessibilityElement = true
                if reportOpenTiming, let millis = PerformanceProbe.finishNotebookOpen() {
                    accessibilityValue = String(format: "openMillis=%.0f", millis)
                }
            }

            if rotationChanged {
                PDFDocumentCache.shared.cancelPageImageLoad(pendingLoadToken)
                pendingLoadToken = nil
                configuredExtraRotation = normalizedRotation
                renderedTargetSize = .zero
            }

            refreshBaseImageIfNeeded(force: pageChanged || rotationChanged)

            let scale = resolvedDisplayScale
            let needsTiledOverlay = zoom > Self.tiledZoomThreshold
            let tiled = tiledOverlayView.tiledLayer

            if needsTiledOverlay {
                let wasHidden = tiledOverlayView.isHidden
                tiledOverlayView.isHidden = false
                if pageChanged || wasHidden || tiled.page == nil {
                    tiled.page = document?.page(at: pageIndex)
                }
                if rotationChanged || tiled.extraRotation != normalizedRotation {
                    tiled.extraRotation = normalizedRotation
                }
                if tiled.contentsScale != scale {
                    tiled.contentsScale = scale
                    tiled.setNeedsDisplay()
                }
                if abs(zoom - configuredZoom) > 0.01 || wasHidden {
                    configuredZoom = zoom
                    // 缩放结束后强制重新栅格化，保证 400% 下按新倍率取用矢量瓦片。
                    tiled.setNeedsDisplay()
                }
            } else {
                configuredZoom = zoom
                if !tiledOverlayView.isHidden {
                    tiledOverlayView.isHidden = true
                }
                if tiled.page != nil {
                    tiled.page = nil
                    tiled.contents = nil
                }
            }
        }

        private var resolvedDisplayScale: CGFloat {
            traitCollection.displayScale > 0 ? traitCollection.displayScale : UIScreen.main.scale
        }

        private var resolvedTargetSize: CGSize {
            if bounds.width > 1, bounds.height > 1 {
                return bounds.size
            }
            if let expectedSize, expectedSize.width > 1, expectedSize.height > 1 {
                return expectedSize
            }
            return .zero
        }

        private func refreshBaseImageIfNeeded(force: Bool) {
            guard let url = configuredURL, configuredPageIndex >= 0 else { return }
            let targetSize = resolvedTargetSize
            guard targetSize.width > 1, targetSize.height > 1 else { return }
            let scale = resolvedDisplayScale
            let sizeChanged = abs(targetSize.width - renderedTargetSize.width) > 1
                || abs(targetSize.height - renderedTargetSize.height) > 1
                || abs(scale - renderedDisplayScale) > 0.01
            // Repeated layout (including native pinch frames) must not cancel and reschedule
            // an identical in-flight bitmap. Keep the current bitmap beneath any tile redraw.
            guard force || sizeChanged || (baseImageView.image == nil && pendingLoadToken == nil) else { return }

            let rotation = configuredExtraRotation
            if let exact = PDFDocumentCache.shared.cachedPageImage(
                for: url,
                pageIndex: configuredPageIndex,
                size: targetSize,
                scale: scale,
                extraRotation: rotation
            ) {
                PDFDocumentCache.shared.cancelPageImageLoad(pendingLoadToken)
                pendingLoadToken = nil
                baseImageView.image = exact
                renderedTargetSize = targetSize
                renderedDisplayScale = scale
                return
            }

            // 未精确命中时先用同页任意已缓存位图或缩略图兜底，避免尺寸微调或翻页时闪白。
            let thumbSize = PDFThumbnailView.thumbnailSize(for: targetSize)
            if let fallback = PDFDocumentCache.shared.cachedAnyPageImage(
                for: url,
                pageIndex: configuredPageIndex,
                extraRotation: rotation
            ) ?? PDFDocumentCache.shared.cachedThumbnail(
                for: url,
                pageIndex: configuredPageIndex,
                size: thumbSize,
                extraRotation: rotation
            ) {
                baseImageView.image = fallback
            } else if force {
                baseImageView.image = nil
            }

            PDFDocumentCache.shared.cancelPageImageLoad(pendingLoadToken)
            let expectedURL = url
            let expectedPageIndex = configuredPageIndex
            let expectedRotation = rotation
            renderedTargetSize = targetSize
            renderedDisplayScale = scale

            pendingLoadToken = PDFDocumentCache.shared.loadPageImage(
                for: expectedURL,
                pageIndex: expectedPageIndex,
                size: targetSize,
                scale: scale,
                extraRotation: expectedRotation
            ) { [weak self] image in
                guard let self,
                      self.configuredURL == expectedURL,
                      self.configuredPageIndex == expectedPageIndex,
                      self.configuredExtraRotation == expectedRotation
                else { return }
                self.pendingLoadToken = nil
                if let image {
                    self.baseImageView.image = image
                }
            }
        }
    }

    /// 仅在高缩放时显示的透明瓦片覆盖视图，底层直接承接 `PDFTiledLayer`。
    private final class TiledOverlayView: UIView {
        override class var layerClass: AnyClass { PDFTiledLayer.self }

        var tiledLayer: PDFTiledLayer {
            layer as! PDFTiledLayer
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            isOpaque = false
            backgroundColor = .clear
            let tiled = tiledLayer
            tiled.tileSize = CGSize(width: 512, height: 512)
            tiled.levelsOfDetail = 4
            tiled.levelsOfDetailBias = 3
            tiled.contentsScale = UIScreen.main.scale
            tiled.isOpaque = false
            tiled.backgroundColor = UIColor.clear.cgColor
        }

        required init?(coder: NSCoder) { nil }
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
        let image = rendered
            ?? PDFDocumentCache.shared.cachedAnyPageImage(
                for: url,
                pageIndex: pageIndex,
                extraRotation: normalizedRotation
            )
            ?? PDFDocumentCache.shared.cachedThumbnail(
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
            if let cachedPage = PDFDocumentCache.shared.cachedAnyPageImage(
                for: url,
                pageIndex: pageIndex,
                extraRotation: normalizedRotation
            ) {
                rendered = cachedPage
                return
            }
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
