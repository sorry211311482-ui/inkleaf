import Foundation
import PDFKit
import UIKit

/// PDF 文档与页面缩略图的轻量 LRU 缓存。
///
/// - 文档最多保留 4 本：浏览 200 页 PDF 时始终复用同一个 `PDFDocument`，
///   离开笔记本后也不会留下大量解析结果。
/// - 缩略图最多保留 16 张：非活跃页只绘制一张小尺寸离屏位图，避免同时挂载
///   200 个 `PDFPageView`。
final class PDFDocumentCache {
    static let shared = PDFDocumentCache()

    private struct ThumbnailKey: Hashable {
        var url: URL
        var pageIndex: Int
        var width: Int
        var height: Int
        var scale: Int
        var rotation: Int
    }

    static let defaultDocumentLimit = 4
    static let defaultThumbnailLimit = 16

    private let lock = NSLock()
    private let documentLimit: Int
    private let thumbnailLimit: Int

    private var documents: [URL: PDFDocument] = [:]
    private var documentLRU: [URL] = []
    private var thumbnails: [ThumbnailKey: UIImage] = [:]
    private var thumbnailLRU: [ThumbnailKey] = []

    init(
        documentLimit: Int = PDFDocumentCache.defaultDocumentLimit,
        thumbnailLimit: Int = PDFDocumentCache.defaultThumbnailLimit
    ) {
        self.documentLimit = max(1, documentLimit)
        self.thumbnailLimit = max(1, thumbnailLimit)
    }

    /// 当前缓存的文档数量（测试与性能探针使用）。
    var cachedDocumentCount: Int {
        lock.withLock { documents.count }
    }

    /// 当前缓存的缩略图数量（测试与性能探针使用）。
    var cachedThumbnailCount: Int {
        lock.withLock { thumbnails.count }
    }

    /// 打开（或复用）指定 URL 的 PDF。文件不存在或无法解析时返回 nil。
    func document(at url: URL) -> PDFDocument? {
        lock.lock()
        if let document = documents[url] {
            touchDocument(url, in: &documentLRU)
            lock.unlock()
            return document
        }
        lock.unlock()

        guard FileManager.default.fileExists(atPath: url.path),
              let parsed = PDFDocument(url: url)
        else { return nil }

        lock.lock()
        // 另一个线程可能已经完成解析，优先复用已有实例。
        if let document = documents[url] {
            touchDocument(url, in: &documentLRU)
            lock.unlock()
            return document
        }
        documents[url] = parsed
        touchDocument(url, in: &documentLRU)
        evictDocuments()
        lock.unlock()
        return parsed
    }

    /// 按页码读取页面；页码越界时返回 nil，不会触发 PDFKit 异常。
    func page(at url: URL, index: Int) -> PDFPage? {
        guard index >= 0, let document = document(at: url), index < document.pageCount else {
            return nil
        }
        return document.page(at: index)
    }

    /// 仅读取已缓存的缩略图，不阻塞主线程离屏渲染。
    func cachedThumbnail(for url: URL, pageIndex: Int, size: CGSize, scale: CGFloat = 1,
                         extraRotation: Int = 0) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0, pageIndex >= 0 else { return nil }
        let key = ThumbnailKey(
            url: url,
            pageIndex: pageIndex,
            width: Int(size.width.rounded()),
            height: Int(size.height.rounded()),
            scale: Int((scale * 100).rounded()),
            rotation: Page.normalizedRotation(extraRotation)
        )
        lock.lock()
        defer { lock.unlock() }
        if let image = thumbnails[key] {
            touchThumbnail(key)
            return image
        }
        return nil
    }

    /// 离屏渲染并缓存一页缩略图。`size` 为显示点尺寸，`scale` 为像素倍率。
    func thumbnail(for url: URL, pageIndex: Int, size: CGSize, scale: CGFloat = 1,
                   extraRotation: Int = 0) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0, pageIndex >= 0 else { return nil }
        let rotation = Page.normalizedRotation(extraRotation)
        let key = ThumbnailKey(
            url: url,
            pageIndex: pageIndex,
            width: Int(size.width.rounded()),
            height: Int(size.height.rounded()),
            scale: Int((scale * 100).rounded()),
            rotation: rotation
        )

        lock.lock()
        if let image = thumbnails[key] {
            touchThumbnail(key)
            lock.unlock()
            return image
        }
        lock.unlock()

        guard let page = page(at: url, index: pageIndex),
              let image = PDFPageRenderer.render(page: page, size: size, scale: scale,
                                                 extraRotation: rotation)
        else { return nil }

        lock.lock()
        thumbnails[key] = image
        touchThumbnail(key)
        evictThumbnails()
        lock.unlock()
        return image
    }

    /// 清空全部缓存（内存警告或切换资料库时使用）。
    func clear() {
        lock.lock()
        documents.removeAll()
        documentLRU.removeAll()
        thumbnails.removeAll()
        thumbnailLRU.removeAll()
        lock.unlock()
    }

    // MARK: - LRU（调用方需持有 lock）

    private func touchDocument(_ url: URL, in lru: inout [URL]) {
        lru.removeAll { $0 == url }
        lru.append(url)
    }

    private func evictDocuments() {
        while documents.count > documentLimit, let victim = documentLRU.first {
            documentLRU.removeFirst()
            documents[victim] = nil
        }
    }

    private func touchThumbnail(_ key: ThumbnailKey) {
        thumbnailLRU.removeAll { $0 == key }
        thumbnailLRU.append(key)
    }

    private func evictThumbnails() {
        while thumbnails.count > thumbnailLimit, let victim = thumbnailLRU.first {
            thumbnailLRU.removeFirst()
            thumbnails[victim] = nil
        }
    }
}
