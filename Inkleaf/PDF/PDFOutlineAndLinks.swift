import Foundation
import PDFKit
import SwiftUI

// MARK: - 目录

/// 从 PDF 自带目录映射到当前笔记本页面。
struct PDFOutlineEntry: Identifiable, Hashable {
    /// 同一份 PDF 内按层级路径生成的稳定标识。
    let id: String
    let title: String
    /// 目录层级，从 0 开始。
    let depth: Int
    /// 当前笔记本中对应页面的 ID。
    let pageID: UUID
    /// 当前笔记本中的页码，从 1 开始。
    let pageNumber: Int
}

/// 读取笔记本内所有 PDF 的目录，并按 `(assetID, pageIndex)` 映射到笔记本页面。
///
/// 映射不使用“当前第几页”的快照，因此插入、删除或重排页面后，目录仍会跳到
/// 引用同一原 PDF 页的笔记页。
enum PDFOutlineExtractor {
    private struct SourceKey: Hashable {
        let assetID: UUID
        let pageIndex: Int
    }

    static func entries(
        for notebook: NotebookDocument,
        pdfURL: (UUID) -> URL
    ) -> [PDFOutlineEntry] {
        // 按首次出现顺序处理不同 PDF，避免同一份目录重复展开。
        var seenAssets = Set<UUID>()
        let assetIDs = notebook.pages.compactMap { page -> UUID? in
            guard let assetID = page.pdfSource?.assetID,
                  seenAssets.insert(assetID).inserted
            else { return nil }
            return assetID
        }

        // 同一 (assetID, pageIndex) 可能因复制页面出现多次，优先使用第一页。
        var notebookIndexBySource: [SourceKey: Int] = [:]
        for (index, page) in notebook.pages.enumerated() {
            guard let source = page.pdfSource else { continue }
            let key = SourceKey(assetID: source.assetID, pageIndex: source.pageIndex)
            if notebookIndexBySource[key] == nil {
                notebookIndexBySource[key] = index
            }
        }

        var entries: [PDFOutlineEntry] = []
        for assetID in assetIDs {
            guard let pdfDocument = PDFDocumentCache.shared.document(at: pdfURL(assetID)),
                  let root = pdfDocument.outlineRoot,
                  root.numberOfChildren > 0
            else { continue }

            func walk(_ node: PDFOutline, depth: Int, path: String) {
                for childIndex in 0..<node.numberOfChildren {
                    guard let child = node.child(at: childIndex) else { continue }
                    let childPath = path.isEmpty ? "\(childIndex)" : "\(path).\(childIndex)"

                    let title = (child.label ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !title.isEmpty,
                       let pdfPage = destinationPage(of: child) {
                        let sourceIndex = pdfDocument.index(for: pdfPage)
                        if sourceIndex >= 0,
                           sourceIndex < pdfDocument.pageCount,
                           let notebookIndex = notebookIndexBySource[
                               SourceKey(assetID: assetID, pageIndex: sourceIndex)
                           ] {
                            entries.append(PDFOutlineEntry(
                                id: "\(assetID.uuidString)-\(childPath)",
                                title: title,
                                depth: depth,
                                pageID: notebook.pages[notebookIndex].id,
                                pageNumber: notebookIndex + 1
                            ))
                        }
                    }

                    // 没有标题的容器也继续向下展开，找到真正可跳转的条目。
                    walk(child, depth: depth + 1, path: childPath)
                }
            }

            walk(root, depth: 0, path: "")
        }
        return entries
    }

    private static func destinationPage(of outline: PDFOutline) -> PDFPage? {
        if let page = outline.destination?.page { return page }
        if let action = outline.action as? PDFActionGoTo { return action.destination.page }
        return nil
    }
}

// MARK: - 页面内链接

/// PDF 页面上可点击的链接区域。
struct PDFLinkTarget: Identifiable, Hashable {
    enum Destination: Hashable {
        case page(UUID)
        case externalURL(URL)
    }

    let id: String
    /// SwiftUI 页面坐标系（原点左上、y 向下）中的点击区域。
    let rect: CGRect
    let destination: Destination
}

/// 读取 PDF 页面中的 Link 注释，把 PDF 坐标转换成与 `PDFPageRenderer.draw`
/// 完全一致的 SwiftUI 页面坐标。
///
/// 内置受控 LRU 缓存并用 O(N) 哈希映射替代 `O(注释×页数)` 线性查找，
/// 避免 SwiftUI `body` 重算时在主线程反复解析 PDF 注释。
enum PDFLinkExtractor {
    private struct Candidate {
        let rect: CGRect
        let destination: PDFLinkTarget.Destination
    }

    private enum MappingVersion: Hashable {
        case revision(UUID, Int)
        case computed(Int)
    }

    private struct CacheKey: Hashable {
        let pageID: UUID
        let url: URL
        let sourcePageIndex: Int
        let widthTenths: Int
        let heightTenths: Int
        let rotation: Int
        let mappingVersion: MappingVersion
    }

    private static let cacheLimit = 64
    private static let cacheLock = NSLock()
    private static var cache: [CacheKey: [PDFLinkTarget]] = [:]
    private static var cacheLRU: [CacheKey] = []

    static var cachedEntryCount: Int {
        cacheLock.withLock { cache.count }
    }

    static func clearCache() {
        cacheLock.withLock {
            cache.removeAll()
            cacheLRU.removeAll()
        }
    }

    /// - Parameters:
    ///   - page: 当前笔记页；必须有 `pdfSource`。
    ///   - pages: 笔记本全部页面，用于把原 PDF 页映射到笔记页。
    ///   - pageSize: 当前 SwiftUI 中页面的显示尺寸；默认使用 PDF 原始尺寸。
    ///   - extraRotation: 额外旋转角度（0/90/180/270）。
    ///   - mappingRevision: 可选的笔记本结构版本号；传入后命中缓存无需遍历 `pages` 计算指纹。
    ///   - pdfURL: 根据 PDF 资源 ID 返回 `assets/<assetID>.pdf` 的路径。
    static func links(
        for page: Page,
        in pages: [Page],
        pageSize: CGSize? = nil,
        extraRotation: Int = 0,
        mappingRevision: (notebookID: UUID, revision: Int)? = nil,
        pdfURL: (UUID) -> URL
    ) -> [PDFLinkTarget] {
        guard let source = page.pdfSource else { return [] }
        let size = pageSize ?? CGSize(width: source.pageWidth, height: source.pageHeight)
        guard size.width > 0, size.height > 0 else { return [] }

        let url = pdfURL(source.assetID)
        let normalizedRotation = Page.normalizedRotation(extraRotation)
        let version: MappingVersion
        if let mappingRevision {
            version = .revision(mappingRevision.notebookID, mappingRevision.revision)
        } else {
            version = .computed(mappingFingerprint(for: pages, assetID: source.assetID))
        }
        let cacheKey = CacheKey(
            pageID: page.id,
            url: url,
            sourcePageIndex: source.pageIndex,
            widthTenths: Int((size.width * 10).rounded()),
            heightTenths: Int((size.height * 10).rounded()),
            rotation: normalizedRotation,
            mappingVersion: version
        )

        if let cached = cachedLinks(for: cacheKey) {
            return cached
        }

        guard let pdfDocument = PDFDocumentCache.shared.document(at: url),
              let pdfPage = pdfDocument.page(at: source.pageIndex)
        else { return [] }

        var notebookPageBySourceIndex: [Int: UUID]?
        var candidates: [Candidate] = []
        for annotation in pdfPage.annotations {
            // PDFKit 在读取真实文件时返回 "Link"，`PDFAnnotationSubtype.link.rawValue`
            // 则是 "/Link"；两者都视为链接注释。
            let annotationType = annotation.type
            guard annotationType == "Link"
                    || annotationType == PDFAnnotationSubtype.link.rawValue
            else { continue }

            var destination: PDFLinkTarget.Destination?
            if let targetPage = destinationPage(of: annotation) {
                let sourceIndex = pdfDocument.index(for: targetPage)
                if sourceIndex >= 0, sourceIndex < pdfDocument.pageCount {
                    if notebookPageBySourceIndex == nil {
                        var map: [Int: UUID] = [:]
                        map.reserveCapacity(pages.count)
                        for item in pages {
                            guard let itemSource = item.pdfSource,
                                  itemSource.assetID == source.assetID,
                                  map[itemSource.pageIndex] == nil
                            else { continue }
                            map[itemSource.pageIndex] = item.id
                        }
                        notebookPageBySourceIndex = map
                    }
                    if let targetNotebookPageID = notebookPageBySourceIndex?[sourceIndex] {
                        destination = .page(targetNotebookPageID)
                    }
                }
            }
            if destination == nil, let url = externalURL(of: annotation) {
                destination = .externalURL(url)
            }

            guard let destination,
                  let rect = annotationRect(annotation.bounds, on: pdfPage, pageSize: size,
                                            extraRotation: normalizedRotation)
            else { continue }
            candidates.append(Candidate(rect: rect, destination: destination))
        }

        // 从上到下、从左到右编号，保证 UI 中 `editor.pdf.link.N` 顺序稳定。
        candidates.sort {
            if abs($0.rect.minY - $1.rect.minY) > 0.5 {
                return $0.rect.minY < $1.rect.minY
            }
            return $0.rect.minX < $1.rect.minX
        }
        let resolved = candidates.enumerated().map { index, candidate in
            PDFLinkTarget(
                id: "\(page.id.uuidString)-\(index)",
                rect: candidate.rect,
                destination: candidate.destination
            )
        }
        storeCachedLinks(resolved, for: cacheKey)
        return resolved
    }

    private static func mappingFingerprint(for pages: [Page], assetID: UUID) -> Int {
        var hasher = Hasher()
        hasher.combine(pages.count)
        for page in pages {
            guard let source = page.pdfSource, source.assetID == assetID else { continue }
            hasher.combine(page.id)
            hasher.combine(source.pageIndex)
        }
        return hasher.finalize()
    }

    private static func cachedLinks(for key: CacheKey) -> [PDFLinkTarget]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let hit = cache[key] else { return nil }
        cacheLRU.removeAll { $0 == key }
        cacheLRU.append(key)
        return hit
    }

    private static func storeCachedLinks(_ links: [PDFLinkTarget], for key: CacheKey) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        cache[key] = links
        cacheLRU.removeAll { $0 == key }
        cacheLRU.append(key)
        while cache.count > cacheLimit, let victim = cacheLRU.first {
            cacheLRU.removeFirst()
            cache[victim] = nil
        }
    }

    /// 把 PDF 注释坐标转换到 SwiftUI 页面坐标。
    ///
    /// 与 `PDFPageRenderer.draw` 共用同一个满幅等比变换 `PDFPageRenderer.drawingTransform`，
    /// 保证无论页面缩小还是放大铺满纸张，链接热区都与画面像素精确重合。
    static func annotationRect(_ bounds: CGRect, on page: PDFPage, pageSize: CGSize,
                               extraRotation: Int = 0) -> CGRect? {
        guard pageSize.width > 0, pageSize.height > 0,
              let transform = PDFPageRenderer.drawingTransform(
                for: page,
                in: CGRect(origin: .zero, size: pageSize),
                extraRotation: extraRotation
              )
        else { return nil }
        var rect = bounds.applying(transform).standardized
        rect.origin.y = pageSize.height - rect.maxY
        guard rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }

    private static func destinationPage(of annotation: PDFAnnotation) -> PDFPage? {
        if let page = annotation.destination?.page { return page }
        if let action = annotation.action as? PDFActionGoTo { return action.destination.page }
        return nil
    }

    private static func externalURL(of annotation: PDFAnnotation) -> URL? {
        if let url = annotation.url { return url }
        if let action = annotation.action as? PDFActionURL { return action.url }
        return nil
    }
}

// MARK: - 点击覆盖层

/// 只覆盖链接矩形的透明交互层。
///
/// 空白区域没有可命中视图，触摸会继续传给下方的画布与滚动视图；在套索、形状、
/// 文本或图片等编辑模式下可用 `isEnabled = false` 整体禁用。
struct PDFLinkOverlayView: View {
    let links: [PDFLinkTarget]
    let pageSize: CGSize
    var isEnabled = true
    let onJumpToPage: (UUID) -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(links.enumerated()), id: \.element.id) { index, link in
                Button {
                    switch link.destination {
                    case .page(let pageID):
                        onJumpToPage(pageID)
                    case .externalURL(let url):
                        openURL(url)
                    }
                } label: {
                    Color.clear
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: max(1, link.rect.width), height: max(1, link.rect.height))
                .position(x: link.rect.midX, y: link.rect.midY)
                .accessibilityIdentifier("editor.pdf.link.\(index + 1)")
                .accessibilityLabel(accessibilityLabel(for: link))
                .accessibilityHint("轻点跳转")
            }
        }
        .frame(width: max(1, pageSize.width), height: max(1, pageSize.height), alignment: .topLeading)
        .allowsHitTesting(isEnabled)
    }

    private func accessibilityLabel(for link: PDFLinkTarget) -> String {
        switch link.destination {
        case .page:
            return "PDF 内部链接"
        case .externalURL(let url):
            let host = url.host ?? url.absoluteString
            return "外部链接，\(host)"
        }
    }
}
