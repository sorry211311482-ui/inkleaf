import CoreGraphics
import Foundation
import UIKit

/// 笔记本内的轻量阅读位置：稳定页面 ID + 缩放倍率 + 页内归一化可视锚点。
///
/// 不持有任何视图或画布对象，可在 `OpenNotebookTabs` 中安全跨标签保存，
/// 并在横竖翻页、侧栏收起或屏幕旋转后映射回有效页内范围。
struct NotebookReadingPosition: Equatable, Hashable {
    static let minimumZoom: CGFloat = 1.0
    static let absoluteMinimumZoom: CGFloat = 0.25
    static let maximumZoom: CGFloat = 4.0
    static let defaultCenter = CGPoint(x: 0.5, y: 0.5)

    /// 稳定页面 ID；插页或重排其他页后仍指向同一页。
    let pageID: UUID
    /// 缩放倍率，默认范围为 `1.0...4.0`，视口可传入自由缩放下限。
    let zoomScale: CGFloat
    /// 视口中心落在纸面坐标系中的归一化坐标 `(0...1, 0...1)`。
    let normalizedCenter: CGPoint

    init(
        pageID: UUID,
        zoomScale: CGFloat = 1.0,
        normalizedCenter: CGPoint = defaultCenter,
        minimum: CGFloat = minimumZoom
    ) {
        self.pageID = pageID
        self.zoomScale = Self.clampedZoom(zoomScale, minimum: minimum)
        self.normalizedCenter = Self.clampedNormalizedPoint(normalizedCenter)
    }

    static func clampedZoom(_ zoom: CGFloat, minimum: CGFloat = minimumZoom) -> CGFloat {
        let lowerBound = minimum.isFinite ? min(max(minimum, absoluteMinimumZoom), maximumZoom) : minimumZoom
        guard zoom.isFinite else { return lowerBound }
        return min(max(zoom, lowerBound), maximumZoom)
    }

    /// Fit is a starting scale, not a lower limit. Tall pages can still shrink
    /// enough to fit on screen, down to the common absolute safety bound.
    static func freeZoomMinimum(fitPageScale: CGFloat, preferredMinimum: CGFloat = 0.5) -> CGFloat {
        max(absoluteMinimumZoom, min(preferredMinimum, fitPageScale))
    }

    static func clampedNormalizedPoint(_ point: CGPoint) -> CGPoint {
        let x = point.x.isFinite ? min(max(point.x, 0), 1) : defaultCenter.x
        let y = point.y.isFinite ? min(max(point.y, 0), 1) : defaultCenter.y
        return CGPoint(x: x, y: y)
    }
}

/// 视口位置恢复请求；带唯一 `id`，确保即便目标与当前在同一页也能准确应用。
struct ViewportRestoreRequest: Equatable {
    let id: UUID
    let position: NotebookReadingPosition
    /// 对齐目标页的阅读起点，不改变请求中的倍率（PDF 链接、目录和显式适配）。
    let alignToPageStart: Bool

    init(
        id: UUID = UUID(),
        position: NotebookReadingPosition,
        alignToPageStart: Bool = false
    ) {
        self.id = id
        self.position = position
        self.alignToPageStart = alignToPageStart
    }
}

/// 单本笔记本的 PDF 跳转返回历史栈。
///
/// 仅记录真正的 PDF 页内链接与 PDF 原生目录跳转前的位置；普通翻页、
/// 用户自定义大纲标题及外部链接不进入此历史。
struct PDFJumpHistory: Equatable {
    static let maxEntries = 64

    private(set) var entries: [NotebookReadingPosition] = []

    var isEmpty: Bool { entries.isEmpty }
    var count: Int { entries.count }

    /// 判定本次 PDF 内链/原生目录跳转是否应写入返回历史。
    ///
    /// 跨页跳转或同页回到阅读起点确实产生可视位移时记录原位，
    /// 避免重复点击同一页页顶制造无意义空记录。
    static func shouldRecordOrigin(
        _ origin: NotebookReadingPosition,
        targetPageID: UUID,
        samePageWillScroll: Bool
    ) -> Bool {
        origin.pageID != targetPageID || samePageWillScroll
    }

    /// 记录一次跳转前的位置。
    mutating func push(_ position: NotebookReadingPosition) {
        entries.append(position)
        if entries.count > Self.maxEntries {
            entries.removeFirst(entries.count - Self.maxEntries)
        }
    }

    /// 跳过已删除页面后，是否仍存在可返回的历史条目。
    func canGoBack(validPageIDs: Set<UUID>) -> Bool {
        entries.contains { validPageIDs.contains($0.pageID) }
    }

    /// 当前仍有效的返回级数。
    func validCount(validPageIDs: Set<UUID>) -> Int {
        entries.reduce(0) { $0 + (validPageIDs.contains($1.pageID) ? 1 : 0) }
    }

    /// 弹出最近一条仍存在于笔记本中的历史位置，自动跳过已删除页面。
    mutating func popValid(validPageIDs: Set<UUID>) -> NotebookReadingPosition? {
        while let candidate = entries.popLast() {
            if validPageIDs.contains(candidate.pageID) {
                return candidate
            }
        }
        return nil
    }

    /// 移除已删除页面的历史记录。
    mutating func prune(validPageIDs: Set<UUID>) {
        entries.removeAll { !validPageIDs.contains($0.pageID) }
    }
}

/// 横向单页缩放与纵向文档缩放共用的归一化坐标换算与边界裁剪算法。
/// 对齐 GoodNotes 的超窄画布留白常量，作为编辑器排版、位置锚点与单测的唯一真相源。
enum EditorCanvasMetrics {
    /// 纵向滚动单侧边距（左右共 12pt，使文献与笔记铺满 ~99% 屏幕宽度）。
    static let verticalHorizontalMargin: CGFloat = 6
    /// 纵向滚动相邻页间距。
    static let verticalPageSpacing: CGFloat = 10
    /// 纵向滚动顶部（专注/阅读态）与底部外边距。
    static let verticalOuterPadding: CGFloat = 6
    /// 横向翻页「适应宽度」模式单侧边距（左右共 12pt）。
    static let horizontalFitWidthMargin: CGFloat = 6
    /// 横向翻页「适应整页」模式单侧边距（四边各 4pt）。
    static let horizontalFitPageMargin: CGFloat = 4
    /// 编辑态悬浮 Row 3 胶囊栏的初始顶部避让高度；滚动时纸张可顺滑滑入胶囊下方直抵 Row 2。
    static let floatingToolbarInset: CGFloat = 46
}

enum ViewportPositionMath {
    /// Continuous on both sides of the fit boundary, including the floating toolbar exclusion.
    static func centeringInsets(bounds: CGSize, content: CGSize, topPadding: CGFloat = 0,
                                bottomPadding: CGFloat = 0) -> UIEdgeInsets {
        let horizontal = max(0, (bounds.width - content.width) / 2)
        let freeHeight = bounds.height - content.height
        let top = max(topPadding, freeHeight / 2)
        let bottom = max(0, freeHeight - top) + min(bottomPadding, max(0, topPadding - freeHeight))
        return UIEdgeInsets(top: top, left: horizontal, bottom: bottom, right: horizontal)
    }

    /// Let the inner view use sideways drags while there is paper left in that direction.
    static func canPageHorizontally(motion: CGPoint, offset: CGFloat, boundsWidth: CGFloat,
                                    contentWidth: CGFloat, inset: UIEdgeInsets) -> Bool {
        guard abs(motion.x) >= abs(motion.y) else { return false }
        let minX = -inset.left
        let maxX = contentWidth + inset.right - boundsWidth
        let edgeTolerance: CGFloat = 2
        if maxX - minX <= edgeTolerance { return true }
        if motion.x > 0 { return offset <= minX + edgeTolerance }
        if motion.x < 0 { return offset >= maxX - edgeTolerance }
        return false
    }

    /// 纵向 `LazyVStack` 中页面容器左右各留窄边距，这里提取真实纸面矩形。
    static func verticalPaperRect(
        for pageFrame: CGRect,
        horizontalMargin: CGFloat = EditorCanvasMetrics.verticalHorizontalMargin
    ) -> CGRect {
        guard pageFrame.width > horizontalMargin * 2 + 2 else { return pageFrame }
        return CGRect(
            x: pageFrame.minX + horizontalMargin,
            y: pageFrame.minY,
            width: pageFrame.width - horizontalMargin * 2,
            height: pageFrame.height
        )
    }

    /// 将纸面坐标系中的视口中心转换为 `[0, 1] x [0, 1]` 归一化锚点。
    static func normalizedCenter(centerInPaper: CGPoint, paperRect: CGRect) -> CGPoint {
        guard paperRect.width > 0.5, paperRect.height > 0.5 else {
            return NotebookReadingPosition.defaultCenter
        }
        let nx = (centerInPaper.x - paperRect.minX) / paperRect.width
        let ny = (centerInPaper.y - paperRect.minY) / paperRect.height
        return NotebookReadingPosition.clampedNormalizedPoint(CGPoint(x: nx, y: ny))
    }

    /// 计算将指定页内归一化锚点置于视口中心所需的 `contentOffset`，并裁剪到有效可滚范围。
    static func clampedContentOffset(
        for normalizedCenter: CGPoint,
        paperRect: CGRect,
        zoomScale: CGFloat,
        boundsSize: CGSize,
        contentSize: CGSize,
        contentInset: UIEdgeInsets
    ) -> CGPoint {
        let clampedPoint = NotebookReadingPosition.clampedNormalizedPoint(normalizedCenter)
        let scale = NotebookReadingPosition.clampedZoom(zoomScale, minimum: NotebookReadingPosition.absoluteMinimumZoom)
        let targetInUnzoomed = CGPoint(
            x: paperRect.minX + clampedPoint.x * paperRect.width,
            y: paperRect.minY + clampedPoint.y * paperRect.height
        )
        let rawOffset = CGPoint(
            x: targetInUnzoomed.x * scale - boundsSize.width / 2,
            y: targetInUnzoomed.y * scale - boundsSize.height / 2
        )
        return clampOffset(
            rawOffset,
            boundsSize: boundsSize,
            contentSize: contentSize,
            contentInset: contentInset
        )
    }

    /// 横向单页容器：纸面原点固定为 `.zero`，直接按 `paperSize` 与 `zoomScale` 计算。
    static func horizontalContentOffset(
        for normalizedCenter: CGPoint,
        paperSize: CGSize,
        zoomScale: CGFloat,
        boundsSize: CGSize,
        contentSize: CGSize,
        contentInset: UIEdgeInsets
    ) -> CGPoint {
        clampedContentOffset(
            for: normalizedCenter,
            paperRect: CGRect(origin: .zero, size: paperSize),
            zoomScale: zoomScale,
            boundsSize: boundsSize,
            contentSize: contentSize,
            contentInset: contentInset
        )
    }

    /// 将任意偏移裁剪到 `UIScrollView` 允许的 `[minOffset, maxOffset]` 区间。
    static func clampOffset(
        _ offset: CGPoint,
        boundsSize: CGSize,
        contentSize: CGSize,
        contentInset: UIEdgeInsets
    ) -> CGPoint {
        let minX = -contentInset.left
        let maxX = max(minX, contentSize.width + contentInset.right - boundsSize.width)
        let minY = -contentInset.top
        let maxY = max(minY, contentSize.height + contentInset.bottom - boundsSize.height)
        let x = offset.x.isFinite ? min(max(offset.x, minX), maxX) : minX
        let y = offset.y.isFinite ? min(max(offset.y, minY), maxY) : minY
        return CGPoint(x: x, y: y)
    }

    /// 纵向模式按当前倍率对齐目标页顶部时的合法 `contentOffset.y`。
    static func verticalTopOffsetY(
        for pageFrame: CGRect,
        boundsHeight: CGFloat,
        contentHeight: CGFloat,
        contentInset: UIEdgeInsets,
        zoom: CGFloat = 1
    ) -> CGFloat {
        let minY = -contentInset.top
        let maxY = max(minY, contentHeight + contentInset.bottom - boundsHeight)
        return min(max(pageFrame.minY * zoom, minY), maxY)
    }

    /// 纵向模式下从当前偏移跳到目标页页顶是否会产生明显滚动位移。
    static func verticalTopJumpMovesViewport(
        currentOffsetY: CGFloat,
        pageFrame: CGRect,
        boundsHeight: CGFloat,
        contentHeight: CGFloat,
        contentInset: UIEdgeInsets,
        zoom: CGFloat = 1,
        threshold: CGFloat = 8
    ) -> Bool {
        let targetY = verticalTopOffsetY(
            for: pageFrame,
            boundsHeight: boundsHeight,
            contentHeight: contentHeight,
            contentInset: contentInset,
            zoom: zoom
        )
        return abs(currentOffsetY - targetY) > threshold
    }

    /// 优先选择包含视口中心轴向坐标的页面；若视口中心落在页间间隙或首尾外侧，
    /// 再按到页面边界的距离选最近页，避免长短页混排时把仍在长页内的视口误判为相邻短页。
    static func visiblePageID(
        for readingPoint: CGPoint,
        in pageFrames: [UUID: CGRect],
        scrollDirection: ScrollDirection,
        preferredPageID: UUID? = nil
    ) -> UUID? {
        let pointCoord = scrollDirection == .vertical ? readingPoint.y : readingPoint.x

        func span(_ rect: CGRect) -> (min: CGFloat, max: CGFloat, mid: CGFloat) {
            switch scrollDirection {
            case .vertical:
                return (rect.minY, rect.maxY, rect.midY)
            case .horizontal:
                return (rect.minX, rect.maxX, rect.midX)
            }
        }

        // Typical scroll updates stay within the same page.
        if let preferredPageID, let frame = pageFrames[preferredPageID] {
            let preferred = span(frame)
            if pointCoord >= preferred.min && pointCoord <= preferred.max { return preferredPageID }
        }

        var closest: (id: UUID, edgeDistance: CGFloat, midpointDistance: CGFloat)?
        for (id, frame) in pageFrames {
            let interval = span(frame)
            let edgeDistance = max(0, interval.min - pointCoord, pointCoord - interval.max)
            let midpointDistance = abs(interval.mid - pointCoord)
            if let current = closest,
               edgeDistance > current.edgeDistance ||
               (edgeDistance == current.edgeDistance && midpointDistance >= current.midpointDistance) {
                continue
            }
            closest = (id, edgeDistance, midpointDistance)
        }
        return closest?.id
    }
}

/// 由 `EditorViewport` 与 `HorizontalPageZoomContainer` 弱引用实现的实时位置读取接口。
protocol ReadingPositionReadable: AnyObject {
    func currentReadingPosition() -> NotebookReadingPosition?
    func pageStartJumpWillMove(to pageID: UUID) -> Bool
}

extension ReadingPositionReadable {
    func pageStartJumpWillMove(to pageID: UUID) -> Bool { false }
}

/// 连接 SwiftUI `EditorView` 与底层 `UIScrollView` 控制器的轻量弱引用桥接器。
///
/// 所有视图控制器均为弱引用，不延长任何画布或 `UIScrollView` 的生命周期。
final class EditorViewportPositionBridge {
    private weak var verticalReader: ReadingPositionReadable?
    private weak var currentHorizontalReader: ReadingPositionReadable?
    private var currentHorizontalPageID: UUID?
    /// Written synchronously by the active UIKit page, even before SwiftUI gets its settled display value.
    private(set) var horizontalPagingZoom: CGFloat = 1

    /// 最近一次在视图有效布局下采集到的稳定阅读位置，防止 `onDisappear` 拆解视图时覆盖为默认 100%。
    private(set) var lastCapturedPosition: NotebookReadingPosition?

    func registerVertical(_ reader: ReadingPositionReadable?) {
        verticalReader = reader
    }

    func registerHorizontal(_ reader: ReadingPositionReadable?, for pageID: UUID) {
        if let reader {
            currentHorizontalReader = reader
            currentHorizontalPageID = pageID
        } else if currentHorizontalPageID == pageID {
            currentHorizontalReader = nil
            currentHorizontalPageID = nil
        }
    }

    func recordLivePosition(_ position: NotebookReadingPosition) {
        lastCapturedPosition = position
    }

    func recordHorizontalZoom(_ zoom: CGFloat, for pageID: UUID) {
        guard currentHorizontalPageID == pageID else { return }
        horizontalPagingZoom = zoom
    }

    func pageStartJumpWillMove(scrollDirection: ScrollDirection, to pageID: UUID) -> Bool {
        let reader = scrollDirection == .vertical ? verticalReader : currentHorizontalReader
        return reader?.pageStartJumpWillMove(to: pageID) ?? false
    }

    /// 优先同步读取当前活跃 `UIScrollView` 的真实缩放与页内位置；视图尚未就绪或已拆解时退回最近稳定快照。
    func captureReadingPosition(
        scrollDirection: ScrollDirection,
        currentPageID: UUID?,
        pendingRestore: ViewportRestoreRequest?
    ) -> NotebookReadingPosition? {
        if let pendingRestore {
            return pendingRestore.position
        }
        let live: NotebookReadingPosition?
        switch scrollDirection {
        case .horizontal:
            if let currentHorizontalReader,
               currentPageID == nil || currentHorizontalPageID == currentPageID {
                live = currentHorizontalReader.currentReadingPosition()
            } else {
                live = nil
            }
        case .vertical:
            live = verticalReader?.currentReadingPosition()
        }
        if let live {
            lastCapturedPosition = live
            return live
        }
        if let lastCapturedPosition,
           currentPageID == nil || lastCapturedPosition.pageID == currentPageID {
            return lastCapturedPosition
        }
        return currentPageID.map { NotebookReadingPosition(pageID: $0) }
    }
}
