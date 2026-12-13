import Foundation
import PDFKit
import UIKit

/// 单个 PDF 页面的屏幕适配位图预渲染请求。
struct PDFPageRenderRequest: Hashable {
    let url: URL
    let pageIndex: Int
    let size: CGSize
    let scale: CGFloat
    let extraRotation: Int
}

/// PDF 文档、页面缩略图与屏幕适配高清位图的轻量 LRU 缓存。
///
/// - 文档最多保留 4 本：浏览 200 页 PDF 时始终复用同一个 `PDFDocument`，
///   离开笔记本后也不会留下大量解析结果。
/// - 缩略图最多保留 16 张：非活跃远页只绘制一张小尺寸离屏位图，避免同时挂载
///   200 个 `PDFPageView`。
/// - 高清页位图最多保留 7 张且总像素内存不超过 72 MB（单边像素封顶 2048 px），
///   并通过优先级串行后台队列预渲染当前页 ±2 邻页，实现 100% 浏览时 0ms 命中、
///   零闪白、零 `CATiledLayer` 瓦片风暴的 120Hz 顺滑翻页。
final class PDFDocumentCache {
    static let shared = PDFDocumentCache()

    private struct ThumbnailKey: Hashable {
        var fingerprint: PDFSourceFingerprint
        var pageIndex: Int
        var width: Int
        var height: Int
        var scale: Int
        var rotation: Int
    }

    private struct PageImageKey: Hashable {
        var fingerprint: PDFSourceFingerprint
        var pageIndex: Int
        var pixelWidth: Int
        var pixelHeight: Int
        var rotation: Int
    }

    private struct PendingVisibleRequest {
        let token: UUID
        let key: PageImageKey
        let request: PDFPageRenderRequest
        let renderScale: CGFloat
        let completion: (UIImage?) -> Void
    }

    private struct PendingPrefetchRequest {
        let generation: Int
        let key: PageImageKey
        let request: PDFPageRenderRequest
        let renderScale: CGFloat
    }

    static let defaultDocumentLimit = 4
    static let defaultThumbnailLimit = 16
    static let defaultPageImageLimit = 7
    static let defaultPageImageByteLimit = 72 * 1024 * 1024
    static let maxPageImagePixelDimension: CGFloat = 2048

    private let lock = NSLock()
    private let documentLimit: Int
    private let thumbnailLimit: Int
    private let pageImageLimit: Int
    private let pageImageByteLimit: Int

    private var documents: [PDFSourceFingerprint: PDFDocument] = [:]
    private var documentLRU: [PDFSourceFingerprint] = []
    private var thumbnails: [ThumbnailKey: UIImage] = [:]
    private var thumbnailLRU: [ThumbnailKey] = []

    private var pageImages: [PageImageKey: UIImage] = [:]
    private var pageImageBytes: [PageImageKey: Int] = [:]
    private var pageImageTotalBytes = 0
    private var pageImageLRU: [PageImageKey] = []

    /// 单一串行后台渲染队列：避免同一 `CGPDFDocument` 跨线程并发绘制风险，
    /// 并确保可见页请求始终插队在邻页预渲染之前执行。
    private let renderQueue = DispatchQueue(
        label: "com.inkleaf.pdf.pageRender",
        qos: .userInitiated
    )
    private var isDrainingRenderQueue = false
    private var visibleQueue: [PendingVisibleRequest] = []
    private var prefetchQueue: [PendingPrefetchRequest] = []
    private var inFlightCallbacks: [PageImageKey: [(token: UUID, completion: (UIImage?) -> Void)]] = [:]
    private var prefetchGeneration = 0
    private var memoryWarningObserver: NSObjectProtocol?

    init(
        documentLimit: Int = PDFDocumentCache.defaultDocumentLimit,
        thumbnailLimit: Int = PDFDocumentCache.defaultThumbnailLimit,
        pageImageLimit: Int = PDFDocumentCache.defaultPageImageLimit,
        pageImageByteLimit: Int = PDFDocumentCache.defaultPageImageByteLimit
    ) {
        self.documentLimit = max(1, documentLimit)
        self.thumbnailLimit = max(1, thumbnailLimit)
        self.pageImageLimit = max(1, pageImageLimit)
        self.pageImageByteLimit = max(1 * 1024 * 1024, pageImageByteLimit)
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.clearRenderedBitmaps()
        }
    }

    deinit {
        if let memoryWarningObserver {
            NotificationCenter.default.removeObserver(memoryWarningObserver)
        }
    }

    /// 当前缓存的文档数量（测试与性能探针使用）。
    var cachedDocumentCount: Int {
        lock.withLock { documents.count }
    }

    /// 当前缓存的缩略图数量（测试与性能探针使用）。
    var cachedThumbnailCount: Int {
        lock.withLock { thumbnails.count }
    }

    /// 当前缓存的屏幕适配高清页位图数量（测试与性能探针使用）。
    var cachedPageImageCount: Int {
        lock.withLock { pageImages.count }
    }

    /// 当前缓存的屏幕适配高清页位图估算字节数。
    var cachedPageImageBytes: Int {
        lock.withLock { pageImageTotalBytes }
    }

    /// 计算屏幕适配页位图的有效渲染倍率：在保证 Retina 清晰度的同时将最长边封顶在 2048px，
    /// 避免 200 页快速滚动时单页位图过大撑爆内存。
    static func effectivePageRenderScale(for size: CGSize, displayScale: CGFloat) -> CGFloat {
        guard size.width > 0, size.height > 0, displayScale > 0 else { return 1 }
        let longestEdge = max(size.width, size.height)
        let desiredPixels = longestEdge * displayScale
        if desiredPixels <= maxPageImagePixelDimension {
            return displayScale
        }
        return max(1.0, maxPageImagePixelDimension / longestEdge)
    }

    /// 直接读取当前文件属性，避免同名替换继续使用旧文档或旧识别结果。
    static func sourceFingerprint(for url: URL) -> PDFSourceFingerprint? {
        let standardizedURL = url.standardizedFileURL
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: standardizedURL.path),
              let size = attributes[.size] as? NSNumber,
              let modificationDate = attributes[.modificationDate] as? Date
        else { return nil }
        return PDFSourceFingerprint(
            url: standardizedURL,
            fileSize: size.int64Value,
            modificationTimeInterval: modificationDate.timeIntervalSince1970
        )
    }

    /// 打开（或复用）指定 URL 的 PDF。文件不存在或无法解析时返回 nil。
    func document(at url: URL) -> PDFDocument? {
        guard let fingerprint = Self.sourceFingerprint(for: url) else { return nil }
        if let existing = lock.withLock({ () -> PDFDocument? in
            guard let document = documents[fingerprint] else { return nil }
            touchDocument(fingerprint)
            return document
        }) {
            return existing
        }

        guard let parsed = PDFDocument(url: fingerprint.url) else { return nil }
        return lock.withLock {
            guard Self.sourceFingerprint(for: url) == fingerprint else { return nil }
            if let document = documents[fingerprint] {
                touchDocument(fingerprint)
                return document
            }
            for old in documentLRU where old.url == fingerprint.url && old != fingerprint {
                documents[old] = nil
            }
            documentLRU.removeAll { $0.url == fingerprint.url && $0 != fingerprint }
            documents[fingerprint] = parsed
            touchDocument(fingerprint)
            evictDocuments()
            return parsed
        }
    }

    /// 按页码读取页面；页码越界时返回 nil，不会触发 PDFKit 异常。
    func page(at url: URL, index: Int) -> PDFPage? {
        guard index >= 0, let document = document(at: url), index < document.pageCount else {
            return nil
        }
        return document.page(at: index)
    }

    // MARK: - 屏幕适配高清页位图缓存与后台预渲染

    /// 仅读取已精确命中的屏幕适配高清页位图，绝不阻塞主线程。
    func cachedPageImage(
        for url: URL,
        pageIndex: Int,
        size: CGSize,
        scale: CGFloat = UIScreen.main.scale,
        extraRotation: Int = 0
    ) -> UIImage? {
        guard let (key, _) = makePageImageKey(
            url: url,
            pageIndex: pageIndex,
            size: size,
            scale: scale,
            extraRotation: extraRotation
        ) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if let image = pageImages[key] {
            touchPageImage(key)
            return image
        }
        return nil
    }

    /// 读取同一 PDF 页在相同旋转角度下的任意已缓存高清位图（用于侧栏开合/退回缩略图时的零闪白过渡）。
    func cachedAnyPageImage(
        for url: URL,
        pageIndex: Int,
        extraRotation: Int = 0
    ) -> UIImage? {
        guard pageIndex >= 0, let fingerprint = Self.sourceFingerprint(for: url) else { return nil }
        let rotation = Page.normalizedRotation(extraRotation)
        lock.lock()
        defer { lock.unlock() }
        for key in pageImageLRU.reversed() where
            key.fingerprint == fingerprint && key.pageIndex == pageIndex && key.rotation == rotation {
            if let image = pageImages[key] {
                return image
            }
        }
        return nil
    }

    /// 同步离屏渲染并缓存一页屏幕适配高清位图（测试或同步调用使用）。
    @discardableResult
    func pageImage(
        for url: URL,
        pageIndex: Int,
        size: CGSize,
        scale: CGFloat = UIScreen.main.scale,
        extraRotation: Int = 0
    ) -> UIImage? {
        guard let (key, renderScale) = makePageImageKey(
            url: url,
            pageIndex: pageIndex,
            size: size,
            scale: scale,
            extraRotation: extraRotation
        ) else { return nil }

        lock.lock()
        if let existing = pageImages[key] {
            touchPageImage(key)
            lock.unlock()
            return existing
        }
        lock.unlock()

        let rendered: UIImage? = autoreleasepool {
            guard let page = page(at: url, index: pageIndex) else { return nil }
            return PDFPageRenderer.render(
                page: page,
                size: size,
                scale: renderScale,
                extraRotation: key.rotation
            )
        }
        guard let rendered, Self.sourceFingerprint(for: url) == key.fingerprint else { return nil }
        storePageImage(rendered, for: key)
        return rendered
    }

    /// 异步加载当前可见页的高清位图；若已命中缓存立即同步在主线程回调并返回 nil，
    /// 否则排队至高优先级可见通道并返回可用于取消的令牌。
    @discardableResult
    func loadPageImage(
        for url: URL,
        pageIndex: Int,
        size: CGSize,
        scale: CGFloat = UIScreen.main.scale,
        extraRotation: Int = 0,
        completion: @escaping (UIImage?) -> Void
    ) -> UUID? {
        guard let (key, renderScale) = makePageImageKey(
            url: url,
            pageIndex: pageIndex,
            size: size,
            scale: scale,
            extraRotation: extraRotation
        ) else {
            DispatchQueue.main.async { completion(nil) }
            return nil
        }

        let token = UUID()
        lock.lock()
        if let cached = pageImages[key] {
            touchPageImage(key)
            lock.unlock()
            if Thread.isMainThread {
                completion(cached)
            } else {
                DispatchQueue.main.async {
                    completion(Self.sourceFingerprint(for: url) == key.fingerprint ? cached : nil)
                }
            }
            return nil
        }

        if inFlightCallbacks[key] != nil {
            // 同一页已在渲染（例如邻页预渲染刚命中），直接挂接回调避免重复绘制。
            inFlightCallbacks[key]?.append((token, completion))
            lock.unlock()
            return token
        }

        let request = PDFPageRenderRequest(
            url: url,
            pageIndex: pageIndex,
            size: size,
            scale: scale,
            extraRotation: key.rotation
        )
        visibleQueue.append(PendingVisibleRequest(
            token: token,
            key: key,
            request: request,
            renderScale: renderScale,
            completion: completion
        ))
        let shouldStart = !isDrainingRenderQueue
        if shouldStart {
            isDrainingRenderQueue = true
        }
        lock.unlock()

        if shouldStart {
            renderQueue.async { [weak self] in
                self?.drainRenderQueue()
            }
        }
        return token
    }

    /// 取消尚未交付的可见页异步渲染回调。
    func cancelPageImageLoad(_ token: UUID?) {
        guard let token else { return }
        lock.lock()
        visibleQueue.removeAll { $0.token == token }
        for (key, callbacks) in inFlightCallbacks {
            let remaining = callbacks.filter { $0.token != token }
            if remaining.count != callbacks.count {
                inFlightCallbacks[key] = remaining
            }
        }
        lock.unlock()
    }

    /// 后台按顺序预渲染当前页及其 ±2 邻页；每次调用会递增代次，自动丢弃过时的旧预渲染队列。
    func prefetchPages(_ requests: [PDFPageRenderRequest]) {
        lock.lock()
        prefetchGeneration &+= 1
        let generation = prefetchGeneration
        prefetchQueue.removeAll(keepingCapacity: true)

        var seenKeys = Set<PageImageKey>()
        for req in requests {
            guard let (key, renderScale) = makePageImageKey(
                url: req.url,
                pageIndex: req.pageIndex,
                size: req.size,
                scale: req.scale,
                extraRotation: req.extraRotation
            ) else { continue }
            guard seenKeys.insert(key).inserted else { continue }
            if pageImages[key] != nil {
                touchPageImage(key)
                continue
            }
            prefetchQueue.append(PendingPrefetchRequest(
                generation: generation,
                key: key,
                request: req,
                renderScale: renderScale
            ))
        }

        let shouldStart = !prefetchQueue.isEmpty && !isDrainingRenderQueue
        if shouldStart {
            isDrainingRenderQueue = true
        }
        lock.unlock()

        if shouldStart {
            renderQueue.async { [weak self] in
                self?.drainRenderQueue()
            }
        }
    }

    private func drainRenderQueue() {
        while true {
            var nextKey: PageImageKey?
            var nextRequest: PDFPageRenderRequest?
            var nextScale: CGFloat = 1
            var isPrefetch = false

            lock.lock()
            // 1. 优先消费最新可见页请求（LIFO，快速连续翻页时优先画目标页）。
            while let visible = visibleQueue.popLast() {
                if let cached = pageImages[visible.key] {
                    touchPageImage(visible.key)
                    lock.unlock()
                    DispatchQueue.main.async {
                        let current = Self.sourceFingerprint(for: visible.request.url) == visible.key.fingerprint
                        visible.completion(current ? cached : nil)
                    }
                    lock.lock()
                    continue
                }
                if inFlightCallbacks[visible.key] != nil {
                    inFlightCallbacks[visible.key]?.append((visible.token, visible.completion))
                    continue
                }
                // 合并队列中相同 key 的其他可见请求。
                var callbacks: [(token: UUID, completion: (UIImage?) -> Void)] = [
                    (visible.token, visible.completion)
                ]
                var remainingVisible: [PendingVisibleRequest] = []
                for item in visibleQueue {
                    if item.key == visible.key {
                        callbacks.append((item.token, item.completion))
                    } else {
                        remainingVisible.append(item)
                    }
                }
                visibleQueue = remainingVisible
                inFlightCallbacks[visible.key] = callbacks
                nextKey = visible.key
                nextRequest = visible.request
                nextScale = visible.renderScale
                break
            }

            // 2. 没有可见页等待时，再按顺序消费最新代次的邻页预渲染请求（FIFO）。
            if nextKey == nil {
                while !prefetchQueue.isEmpty {
                    let prefetch = prefetchQueue.removeFirst()
                    guard prefetch.generation == prefetchGeneration else { continue }
                    if pageImages[prefetch.key] != nil {
                        touchPageImage(prefetch.key)
                        continue
                    }
                    inFlightCallbacks[prefetch.key] = []
                    nextKey = prefetch.key
                    nextRequest = prefetch.request
                    nextScale = prefetch.renderScale
                    isPrefetch = true
                    break
                }
            }

            guard let key = nextKey, let request = nextRequest else {
                isDrainingRenderQueue = false
                lock.unlock()
                return
            }
            lock.unlock()

            let rendered: UIImage? = autoreleasepool {
                guard Self.sourceFingerprint(for: request.url) == key.fingerprint,
                      let page = page(at: request.url, index: request.pageIndex) else { return nil }
                return PDFPageRenderer.render(
                    page: page,
                    size: request.size,
                    scale: nextScale,
                    extraRotation: key.rotation
                )
            }

            let currentImage = Self.sourceFingerprint(for: request.url) == key.fingerprint ? rendered : nil
            if let currentImage {
                storePageImage(currentImage, for: key)
            }

            lock.lock()
            let callbacks = inFlightCallbacks.removeValue(forKey: key) ?? []
            lock.unlock()

            if !callbacks.isEmpty {
                DispatchQueue.main.async {
                    let image = Self.sourceFingerprint(for: request.url) == key.fingerprint ? currentImage : nil
                    for entry in callbacks {
                        entry.completion(image)
                    }
                }
            } else if isPrefetch {
                // 预渲染静默落入 LRU 缓存即可。
            }
        }
    }

    private func makePageImageKey(
        url: URL,
        pageIndex: Int,
        size: CGSize,
        scale: CGFloat,
        extraRotation: Int
    ) -> (PageImageKey, CGFloat)? {
        guard size.width > 1, size.height > 1, scale > 0, pageIndex >= 0,
              let fingerprint = Self.sourceFingerprint(for: url) else { return nil }
        let renderScale = Self.effectivePageRenderScale(for: size, displayScale: scale)
        let pixelWidth = max(1, Int((size.width * renderScale).rounded()))
        let pixelHeight = max(1, Int((size.height * renderScale).rounded()))
        let key = PageImageKey(
            fingerprint: fingerprint,
            pageIndex: pageIndex,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            rotation: Page.normalizedRotation(extraRotation)
        )
        return (key, renderScale)
    }

    private func storePageImage(_ image: UIImage, for key: PageImageKey) {
        let bytes = Self.estimatedBytes(of: image)
        lock.lock()
        if let oldBytes = pageImageBytes[key] {
            pageImageTotalBytes = max(0, pageImageTotalBytes - oldBytes)
        }
        pageImages[key] = image
        pageImageBytes[key] = bytes
        pageImageTotalBytes += bytes
        touchPageImage(key)
        evictPageImages()
        lock.unlock()
    }

    private static func estimatedBytes(of image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return max(1, cgImage.bytesPerRow * cgImage.height)
        }
        let w = max(1, Int((image.size.width * image.scale).rounded()))
        let h = max(1, Int((image.size.height * image.scale).rounded()))
        return w * h * 4
    }

    // MARK: - 缩略图缓存

    /// 仅读取已缓存的缩略图，不阻塞主线程离屏渲染。
    func cachedThumbnail(for url: URL, pageIndex: Int, size: CGSize, scale: CGFloat = 1,
                         extraRotation: Int = 0) -> UIImage? {
        guard size.width > 0, size.height > 0, scale > 0, pageIndex >= 0,
              let fingerprint = Self.sourceFingerprint(for: url) else { return nil }
        let key = ThumbnailKey(
            fingerprint: fingerprint,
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
        guard size.width > 0, size.height > 0, scale > 0, pageIndex >= 0,
              let fingerprint = Self.sourceFingerprint(for: url) else { return nil }
        let rotation = Page.normalizedRotation(extraRotation)
        let key = ThumbnailKey(
            fingerprint: fingerprint,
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

        let image: UIImage? = autoreleasepool {
            guard let page = page(at: url, index: pageIndex) else { return nil }
            return PDFPageRenderer.render(page: page, size: size, scale: scale,
                                          extraRotation: rotation)
        }
        guard let image, Self.sourceFingerprint(for: url) == key.fingerprint else { return nil }

        lock.lock()
        thumbnails[key] = image
        touchThumbnail(key)
        evictThumbnails()
        lock.unlock()
        return image
    }

    /// 仅清空已渲染位图缓存（收到系统内存警告时调用，保留已打开文档避免重新解析）。
    func clearRenderedBitmaps() {
        lock.lock()
        prefetchGeneration &+= 1
        prefetchQueue.removeAll()
        thumbnails.removeAll()
        thumbnailLRU.removeAll()
        pageImages.removeAll()
        pageImageBytes.removeAll()
        pageImageTotalBytes = 0
        pageImageLRU.removeAll()
        lock.unlock()
    }

    /// 清空全部缓存（内存警告或切换资料库时使用）。
    func clear() {
        lock.lock()
        prefetchGeneration &+= 1
        visibleQueue.removeAll()
        prefetchQueue.removeAll()
        documents.removeAll()
        documentLRU.removeAll()
        thumbnails.removeAll()
        thumbnailLRU.removeAll()
        pageImages.removeAll()
        pageImageBytes.removeAll()
        pageImageTotalBytes = 0
        pageImageLRU.removeAll()
        lock.unlock()
        PDFLinkExtractor.clearCache()
    }

    // MARK: - LRU（调用方需持有 lock）

    private func touchDocument(_ fingerprint: PDFSourceFingerprint) {
        documentLRU.removeAll { $0 == fingerprint }
        documentLRU.append(fingerprint)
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

    private func touchPageImage(_ key: PageImageKey) {
        pageImageLRU.removeAll { $0 == key }
        pageImageLRU.append(key)
    }

    private func evictPageImages() {
        while (pageImages.count > pageImageLimit || pageImageTotalBytes > pageImageByteLimit),
              pageImages.count > 1,
              let victim = pageImageLRU.first {
            pageImageLRU.removeFirst()
            pageImages[victim] = nil
            if let removedBytes = pageImageBytes.removeValue(forKey: victim) {
                pageImageTotalBytes = max(0, pageImageTotalBytes - removedBytes)
            }
        }
    }
}
