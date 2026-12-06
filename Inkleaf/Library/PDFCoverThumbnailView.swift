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

/// 把首页快照离屏渲染成封面图：PDF 第 1 页 + 预览笔迹，或手写首页预览。
enum LibraryCoverRenderer {
    static func render(snapshot: LibraryCoverSnapshot, notebookID: UUID,
                       size: CGSize, scale: CGFloat) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0 else { return nil }
        let page = snapshot.page
        var pdfImage: UIImage?
        if let source = page.pdfSource {
            let store = NotebookStore(notebookID: notebookID)
            guard let base = PDFDocumentCache.shared.thumbnail(
                for: store.pdfURL(assetID: source.assetID),
                pageIndex: source.pageIndex,
                size: size,
                scale: scale,
                extraRotation: page.rotationDegrees
            ) else { return nil }
            pdfImage = base
        }
        guard let drawing = snapshot.drawing else { return pdfImage }

        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let bounds = CGRect(origin: .zero, size: size)
        let aspectRatio = page.effectiveAspectRatio
        let sourceWidth = page.rotationDegrees % 180 == 0
            ? page.pdfSource?.pageWidth : page.pdfSource?.pageHeight
        // 存量笔迹只有绝对坐标；按纸张比例估算足以容纳笔迹的画布尺寸。
        let pageWidth = max(sourceWidth ?? 1000, drawing.bounds.maxX, drawing.bounds.maxY * aspectRatio)
        let pageSize = CGSize(width: pageWidth, height: page.height(forWidth: pageWidth))
        let fitted = aspectFit(size: pageSize, in: bounds)

        return UIGraphicsImageRenderer(size: size, format: format).image { rendererContext in
            if let pdfImage {
                pdfImage.draw(in: bounds)
            } else {
                rendererContext.cgContext.setFillColor(paperColor(for: page.paperFormat.color).cgColor)
                rendererContext.cgContext.fill(bounds)
            }

            drawing.image(
                from: CGRect(origin: .zero, size: pageSize),
                scale: fitted.width / pageWidth * scale
            ).draw(in: fitted)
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

    private static func paperColor(for color: PaperColor) -> UIColor {
        switch color {
        case .white: return .white
        case .cream: return UIColor(red: 0.98, green: 0.94, blue: 0.85, alpha: 1)
        case .dark: return UIColor(red: 0.12, green: 0.13, blue: 0.16, alpha: 1)
        }
    }
}

/// 书架笔记本封面：优先显示 PDF 第 1 页真实缩略图，并包进带书脊压痕的立体书卡。
///
/// 首页没有 PDF、也没有保存笔迹时回退到 `CoverView` 的渐变封皮，保持原有观感。
struct PDFCoverThumbnailView: View {
    let notebook: Notebook

    @State private var rendered: RenderedCover?

    private struct RenderedCover {
        let image: UIImage
        let isPDF: Bool
    }

    private static let renderSize = CGSize(width: 240, height: 320)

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
        "\(notebook.id.uuidString)#\(notebook.pageCount)#\(notebook.modifiedAt.timeIntervalSince1970)"
    }

    private func loadCover() async {
        let notebookID = notebook.id
        let size = Self.renderSize
        let cover = await Task.detached(priority: .utility) { () -> RenderedCover? in
            guard let snapshot = LibraryCoverSnapshotCache.shared.snapshot(for: notebookID),
                  let image = LibraryCoverRenderer.render(
                      snapshot: snapshot, notebookID: notebookID, size: size, scale: 2
                  ) else { return nil }
            return RenderedCover(image: image, isPDF: snapshot.page.pdfSource != nil)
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
