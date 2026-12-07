import PencilKit
import SwiftUI
import UIKit

/// 书架封面用的笔记本首页快照：第一页元数据与已保存的笔迹。
struct LibraryCoverSnapshot {
    let page: Page
    let drawing: PKDrawing?
}

/// 首页快照的内存缓存。
///
/// 书架同时显示网格、列表与收藏区时，同一本笔记本只读取一次
/// `notebook.json` 和 `pages/<id>.drawing`；文件修改时间变化后自动失效。
final class LibraryCoverSnapshotCache {
    static let shared = LibraryCoverSnapshotCache()

    private final class Entry {
        let documentStamp: Date?
        let drawingStamp: Date?
        let snapshot: LibraryCoverSnapshot

        init(documentStamp: Date?, drawingStamp: Date?, snapshot: LibraryCoverSnapshot) {
            self.documentStamp = documentStamp
            self.drawingStamp = drawingStamp
            self.snapshot = snapshot
        }
    }

    private let lock = NSLock()
    private let entries = NSCache<NSUUID, Entry>()

    private init() {
        entries.countLimit = 32
    }

    func snapshot(for notebookID: UUID) -> LibraryCoverSnapshot? {
        let store = NotebookStore(notebookID: notebookID)
        let documentURL = store.directory.appendingPathComponent("notebook.json")
        let key = notebookID as NSUUID
        return lock.withLock {
            let documentStamp = Self.modifiedAt(documentURL)
            if let entry = entries.object(forKey: key), entry.documentStamp == documentStamp,
               Self.modifiedAt(store.drawingURL(pageID: entry.snapshot.page.id)) == entry.drawingStamp {
                return entry.snapshot
            }
            guard let data = try? Data(contentsOf: documentURL),
                  let document = try? JSONDecoder.library.decode(NotebookDocument.self, from: data),
                  let page = document.pages.first else { return nil }
            let drawingStamp = Self.modifiedAt(store.drawingURL(pageID: page.id))
            let drawing = store.loadDrawing(pageID: page.id)
            let snapshot = LibraryCoverSnapshot(page: page, drawing: drawing.strokes.isEmpty ? nil : drawing)
            entries.setObject(
                Entry(documentStamp: documentStamp, drawingStamp: drawingStamp, snapshot: snapshot),
                forKey: key
            )
            return snapshot
        }
    }

    func invalidate(notebookID: UUID) {
        lock.withLock { entries.removeObject(forKey: notebookID as NSUUID) }
    }

    private static func modifiedAt(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }
}

/// 把首页快照离屏渲染成封面图：PDF 第 1 页 + 笔迹、真封面页 + 封面题字笔迹、或无封面手写首页预览。
enum LibraryCoverRenderer {
    static func render(
        snapshot: LibraryCoverSnapshot,
        notebookID: UUID,
        size: CGSize,
        scale: CGFloat
    ) -> UIImage? {
        var placeholder = Notebook(name: "Cover", cover: snapshot.page.coverStyle ?? .slate, paper: snapshot.page.template, paperFormat: snapshot.page.paperFormat)
        placeholder.id = notebookID
        placeholder.hasCoverPage = snapshot.page.isCoverPage
        placeholder.customCoverAssetID = snapshot.page.customCoverAssetID
        return render(snapshot: snapshot, notebook: placeholder, size: size, scale: scale)
    }

    static func render(
        snapshot: LibraryCoverSnapshot,
        notebook: Notebook,
        size: CGSize,
        scale: CGFloat
    ) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let notebookID = notebook.id
        let page = snapshot.page
        let store = NotebookStore(notebookID: notebookID)

        var pdfImage: UIImage?
        if let source = page.pdfSource {
            guard let base = PDFDocumentCache.shared.thumbnail(
                for: store.pdfURL(assetID: source.assetID),
                pageIndex: source.pageIndex,
                size: size,
                scale: scale,
                extraRotation: page.rotationDegrees
            ) else { return nil }
            pdfImage = base
        }

        let isTrueCoverPage = page.isCoverPage
        let customCoverImage: UIImage? = {
            let assetID = page.customCoverAssetID ?? notebook.customCoverAssetID
            guard let assetID else { return nil }
            return UIImage(contentsOfFile: store.imageURL(assetID: assetID).path)
        }()

        // 普通无笔迹且非真封面页、非 PDF、非速记/白板/闪卡时，交由矢量 CoverView 实时渲染。
        if pdfImage == nil, !isTrueCoverPage, snapshot.drawing == nil,
           customCoverImage == nil, notebook.kind == .notebook {
            return nil
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let bounds = CGRect(origin: .zero, size: size)
        let aspectRatio = max(0.2, page.effectiveAspectRatio)
        let sourceWidth = page.rotationDegrees % 180 == 0
            ? page.pdfSource?.pageWidth : page.pdfSource?.pageHeight
        let drawingMaxX = snapshot.drawing?.bounds.maxX ?? 0
        let drawingMaxY = snapshot.drawing?.bounds.maxY ?? 0
        let pageWidth = max(sourceWidth ?? 760, drawingMaxX, drawingMaxY * aspectRatio)
        let pageSize = CGSize(width: pageWidth, height: page.height(forWidth: pageWidth))
        let fitted = aspectFit(size: pageSize, in: bounds)

        return UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            let cg = rendererContext.cgContext
            if let pdfImage {
                pdfImage.draw(in: bounds)
            } else if isTrueCoverPage || customCoverImage != nil {
                CoverArtworkRenderer.draw(
                    style: page.coverStyle ?? notebook.cover,
                    in: cg,
                    size: size,
                    customImage: customCoverImage
                )
            } else {
                cg.setFillColor(page.paperFormat.color.uiColor.cgColor)
                cg.fill(bounds)
                PaperPatternRenderer.draw(
                    in: cg,
                    template: page.template,
                    color: page.paperFormat.color,
                    paperSize: page.paperFormat.size,
                    pageSize: size,
                    isThumbnail: true
                )
            }

            if let drawing = snapshot.drawing, !drawing.strokes.isEmpty {
                drawing.literalImage(
                    from: CGRect(origin: .zero, size: pageSize),
                    scale: max(0.1, fitted.width / pageWidth * scale)
                ).draw(in: fitted)
            }
        }
    }

    private static func aspectFit(size: CGSize, in bounds: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return bounds }
        let factor = min(bounds.width / size.width, bounds.height / size.height)
        let fitted = CGSize(width: size.width * factor, height: size.height * factor)
        return CGRect(
            x: bounds.midX - fitted.width / 2,
            y: bounds.midY - fitted.height / 2,
            width: fitted.width,
            height: fitted.height
        )
    }
}

/// 书架笔记本封面：支持 PDF 第 1 页、真封面页（含封面手写题字）、自选照片封面与各品类纸张预览。
struct PDFCoverThumbnailView: View {
    let notebook: Notebook

    @State private var rendered: RenderedCover?

    private struct RenderedCover {
        let image: UIImage
        let isPDF: Bool
    }

    private var renderSize: CGSize {
        notebook.paperFormat.size.isLandscape
            ? CGSize(width: 320, height: 232)
            : CGSize(width: 240, height: 320)
    }

    var body: some View {
        Group {
            if let rendered {
                bookCover(rendered.image)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(notebook.name) 首页封面")
                    .accessibilityIdentifier(rendered.isPDF ? "library.pdfCover.\(notebook.name)" : "")
            } else {
                CoverView(cover: notebook.cover)
            }
        }
        .task(id: taskKey) {
            await loadCover()
        }
    }

    private var taskKey: String {
        "\(notebook.id.uuidString)#\(notebook.cover.rawValue)#\(notebook.customCoverAssetID?.uuidString ?? "")#\(notebook.pageCount)#\(notebook.modifiedAt.timeIntervalSince1970)"
    }

    private func loadCover() async {
        let targetNotebook = notebook
        let size = renderSize
        let cover = await Task.detached(priority: .utility) { () -> RenderedCover? in
            if let snapshot = LibraryCoverSnapshotCache.shared.snapshot(for: targetNotebook.id),
               let image = LibraryCoverRenderer.render(
                   snapshot: snapshot, notebook: targetNotebook, size: size, scale: 2
               ) {
                return RenderedCover(image: image, isPDF: snapshot.page.pdfSource != nil)
            }
            if let customID = targetNotebook.customCoverAssetID {
                let store = NotebookStore(notebookID: targetNotebook.id)
                if let customImg = UIImage(contentsOfFile: store.imageURL(assetID: customID).path) {
                    let img = CoverArtworkRenderer.renderImage(
                        style: targetNotebook.cover, size: size, scale: 2, customImage: customImg
                    )
                    return RenderedCover(image: img, isPDF: false)
                }
            }
            return nil
        }.value
        guard !Task.isCancelled else { return }
        rendered = cover
    }

    private func bookCover(_ image: UIImage) -> some View {
        ZStack(alignment: .leading) {
            Color.white
            Image(uiImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()

            // 左侧书脊细压痕阴影。
            LinearGradient(
                colors: [Color.black.opacity(0.20), Color.black.opacity(0.05), Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 14)
            .allowsHitTesting(false)

            Rectangle()
                .fill(Color.white.opacity(0.48))
                .frame(width: 0.8)
                .offset(x: 11)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            // 白纸边。
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.black.opacity(0.12), lineWidth: 0.6)
        }
        .shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 3)
    }
}
