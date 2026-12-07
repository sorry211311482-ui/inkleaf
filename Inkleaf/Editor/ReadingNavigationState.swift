import CoreGraphics
import Foundation
import UIKit

/// 笔记本内的轻量阅读位置：稳定页面 ID + 缩放倍率 + 页内归一化可视锚点。
///
/// 不持有任何视图或画布对象，可在 `OpenNotebookTabs` 中安全跨标签保存，
/// 并在横竖翻页、侧栏收起或屏幕旋转后映射回有效页内范围。
struct NotebookReadingPosition: Equatable, Hashable {
    static let minimumZoom: CGFloat = 1.0
    static let maximumZoom: CGFloat = 4.0
    static let defaultCenter = CGPoint(x: 0.5, y: 0.5)

    /// 稳定页面 ID；插页或重排其他页后仍指向同一页。
    let pageID: UUID
    /// 缩放倍率，范围锁定在 `1.0...4.0`。
    let zoomScale: CGFloat
    /// 视口中心落在纸面坐标系中的归一化坐标 `(0...1, 0...1)`。
    let normalizedCenter: CGPoint

    init(
        pageID: UUID,
        zoomScale: CGFloat = 1.0,
        normalizedCenter: CGPoint = defaultCenter
    ) {
        self.pageID = pageID
        self.zoomScale = Self.clampedZoom(zoomScale)
        self.normalizedCenter = Self.clampedNormalizedPoint(normalizedCenter)
    }

    static func clampedZoom(_ zoom: CGFloat) -> CGFloat {
        guard zoom.isFinite else { return minimumZoom }
        return min(max(zoom, minimumZoom), maximumZoom)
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
    /// 为真时在纵向模式下以 100% 回到目标页顶部（用于 PDF 内链/目录跳入目标页）。
    let alignTopInVertical: Bool

    init(
        id: UUID = UUID(),
        position: NotebookReadingPosition,
        alignTopInVertical: Bool = false
    ) {
        self.id = id
        self.position = position
        self.alignTopInVertical = alignTopInVertical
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
enum ViewportPositionMath {
    /// 纵向 `LazyVStack` 中页面容器左右各留 20 pt 边距，这里提取真实纸面矩形。
    static func verticalPaperRect(for pageFrame: CGRect, horizontalMargin: CGFloat = 20) -> CGRect {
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
        let scale = NotebookReadingPosition.clampedZoom(zoomScale)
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
}

/// 由 `EditorViewport` 与 `HorizontalPageZoomContainer` 弱引用实现的实时位置读取接口。
protocol ReadingPositionReadable: AnyObject {
    func currentReadingPosition() -> NotebookReadingPosition?
}

/// 连接 SwiftUI `EditorView` 与底层 `UIScrollView` 控制器的轻量弱引用桥接器。
///
/// 所有视图控制器均为弱引用，不延长任何画布或 `UIScrollView` 的生命周期。
final class EditorViewportPositionBridge {
    private weak var verticalReader: ReadingPositionReadable?
    private weak var currentHorizontalReader: ReadingPositionReadable?
    private var currentHorizontalPageID: UUID?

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
