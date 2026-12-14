import PencilKit
import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

private let pageCoordinateSpace = "editorViewportContent"

private extension UIPanGestureRecognizer {
    func pagingMotion(in view: UIView) -> CGPoint {
        let speed = velocity(in: view)
        return abs(speed.x) > 1 || abs(speed.y) > 1 ? speed : translation(in: view)
    }
}

private class ViewportZoomScrollView: UIScrollView {
    var isPinchInProgress = false
    var lastPublishedZoom: CGFloat?

    override init(frame: CGRect) {
        super.init(frame: frame)
        // Pencil contacts belong to the canvas. Finger and indirect navigation stay on the viewport.
        let navigationTouches: [UITouch.TouchType] = [.direct, .indirect, .indirectPointer]
        let allowed = navigationTouches.map { NSNumber(value: $0.rawValue) }
        panGestureRecognizer.allowedTouchTypes = allowed
        pinchGestureRecognizer?.allowedTouchTypes = allowed
        delaysContentTouches = false
    }

    required init?(coder: NSCoder) { nil }

    var isHandlingPinch: Bool { isPinchInProgress || isZooming || isZoomBouncing }

    func publishZoom(_ callback: ((CGFloat) -> Void)?) {
        let scale = zoomScale
        guard !isHandlingPinch, let callback,
              lastPublishedZoom.map({ abs($0 - scale) > 0.0001 }) ?? true else { return }
        lastPublishedZoom = scale
        callback(scale)
    }

    func applyCenteringInsets(_ target: UIEdgeInsets, settling: Bool) {
        let anchor = contentOffset
        if contentInset != target { contentInset = target }
        let bounded = ViewportPositionMath.clampOffset(
            anchor, boundsSize: bounds.size, contentSize: contentSize, contentInset: target
        )
        // Preserve UIKit's pinch anchor on scrollable axes, including elastic overdrag.
        // A non-scrollable axis has exactly one legal offset, which follows the changing size.
        let lockX = contentSize.width + target.left + target.right <= bounds.width + 0.0001
        let lockY = contentSize.height + target.top + target.bottom <= bounds.height + 0.0001
        let offset = CGPoint(x: settling || lockX ? bounded.x : anchor.x,
                             y: settling || lockY ? bounded.y : anchor.y)
        if abs(offset.x - contentOffset.x) > 0.0001 || abs(offset.y - contentOffset.y) > 0.0001 {
            setContentOffset(offset, animated: false)
        }
    }
}

/// 滑过末页自动加页的阈值与时间参数（测试可直接核对）。
enum PullToAddPageMetrics {
    /// 超过该超滚距离才触发加页。
    static let threshold: CGFloat = 56
    /// 纵向长卷保留原有胶囊提示的触发距离。
    static let revealOverscroll: CGFloat = 12
    static let horizontalRevealOverscroll: CGFloat = 10
    /// 防止连续拖动重复加页的冷却时间。
    static let cooldown: TimeInterval = 0.6
}

private struct EditorPageFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension View {
    func reportEditorPageFrame(_ id: UUID) -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: EditorPageFrames.self,
                                       value: [id: geometry.frame(in: .named(pageCoordinateSpace))])
            }
        }
    }
}

/// 横向翻页模式下，每一页拥有独立的原生 UIScrollView 缩放容器（对齐 GoodNotes PagingView 架构）：
/// - 外层翻页器只负责整页翻页（永远 100%），绝不会把相邻多页同时缩进屏幕；
/// - 内层仅对当前单张白纸执行纯原生 120Hz UIKit 双指捏合（指尖对准哪里就丝滑放大哪里、支持双指同时边缩边移）；
/// - 整页适配不是缩放下限，超过自由缩放的上下限才有弹性回弹。
struct HorizontalPageZoomContainer<PageContent: View>: UIViewControllerRepresentable {
    let pageID: UUID
    let isCurrentPage: Bool
    let paperSize: CGSize
    var isWhiteboard: Bool = false
    var topFloatingInset: CGFloat = 0
    let requiresTwoFingerPan: Bool
    let fingerDrawingEnabled: Bool
    let canvasViewport: CanvasViewport
    var positionBridge: EditorViewportPositionBridge? = nil
    var restoreRequest: ViewportRestoreRequest? = nil
    var onRestoreCompleted: ((UUID) -> Void)? = nil
    var pagingZoom: CGFloat = 1
    let onZoomChanged: (CGFloat) -> Void
    @ViewBuilder let content: () -> PageContent

    func makeUIViewController(context: Context) -> Controller {
        Controller(pageID: pageID, content: content())
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.canvasViewport = canvasViewport
        controller.positionBridge = positionBridge
        controller.onZoomChanged = onZoomChanged
        controller.onRestoreCompleted = onRestoreCompleted
        controller.update(
            pageID: pageID,
            content: content(),
            isCurrentPage: isCurrentPage,
            paperSize: paperSize,
            isWhiteboard: isWhiteboard,
            topFloatingInset: topFloatingInset,
            requiresTwoFingerPan: requiresTwoFingerPan,
            fingerDrawingEnabled: fingerDrawingEnabled,
            restoreRequest: restoreRequest,
            pagingZoom: pagingZoom
        )
    }

    final class Controller: UIViewController, UIScrollViewDelegate, ReadingPositionReadable {
        var onZoomChanged: ((CGFloat) -> Void)?
        var onRestoreCompleted: ((UUID) -> Void)?
        weak var canvasViewport: CanvasViewport?
        weak var positionBridge: EditorViewportPositionBridge?

        private let pageScroll = PageZoomScrollView()
        private let zoomContainer = UIView()
        private let paperHost: UIHostingController<PageContent>
        private var pageID: UUID
        private var isCurrentPage = false
        private var isWhiteboard = false
        private var topFloatingInset: CGFloat = 0
        private var targetPaperSize: CGSize = .zero
        private var appliedPaperSize: CGSize = .zero
        private var appliedBoundsSize: CGSize = .zero
        private var anchorNormalizedCenter = NotebookReadingPosition.defaultCenter
        private var pendingRestoreRequest: ViewportRestoreRequest?
        private var appliedRestoreID: UUID?
        private var isApplyingProgrammaticPosition = false
        private var pagingZoom: CGFloat = 1
        private var needsPageStartAlignment = true

        init(pageID: UUID, content: PageContent) {
            self.pageID = pageID
            paperHost = UIHostingController(rootView: content)
            super.init(nibName: nil, bundle: nil)
        }

        deinit {
            positionBridge?.registerHorizontal(nil, for: pageID)
        }

        required init?(coder: NSCoder) { nil }

        override func loadView() {
            view = pageScroll
            pageScroll.delegate = self
            pageScroll.minimumZoomScale = 1.0
            pageScroll.maximumZoomScale = 4.0
            pageScroll.bouncesZoom = true
            pageScroll.decelerationRate = .normal
            pageScroll.showsHorizontalScrollIndicator = false
            pageScroll.showsVerticalScrollIndicator = false
            pageScroll.contentInsetAdjustmentBehavior = .never
            pageScroll.backgroundColor = .clear
            pageScroll.clipsToBounds = true

            zoomContainer.backgroundColor = .clear
            pageScroll.addSubview(zoomContainer)

            addChild(paperHost)
            paperHost.safeAreaRegions = []
            paperHost.view.backgroundColor = .clear
            paperHost.view.translatesAutoresizingMaskIntoConstraints = false
            zoomContainer.addSubview(paperHost.view)
            NSLayoutConstraint.activate([
                paperHost.view.leadingAnchor.constraint(equalTo: zoomContainer.leadingAnchor),
                paperHost.view.trailingAnchor.constraint(equalTo: zoomContainer.trailingAnchor),
                paperHost.view.topAnchor.constraint(equalTo: zoomContainer.topAnchor),
                paperHost.view.bottomAnchor.constraint(equalTo: zoomContainer.bottomAnchor)
            ])
            paperHost.didMove(toParent: self)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            applyPaperGeometryIfNeeded()
            updateCenteringInsets()
            applyPendingRestoreIfReady()
            applyPagingZoomIfNeeded()
            if isCurrentPage {
                canvasViewport?.updateDrawingRegions()
            }
        }

        func currentReadingPosition() -> NotebookReadingPosition? {
            guard isCurrentPage,
                  pageScroll.window != nil,
                  appliedPaperSize.width > 1, appliedPaperSize.height > 1,
                  pageScroll.bounds.width > 1, pageScroll.bounds.height > 1
            else { return nil }
            if let pendingRestoreRequest {
                return pendingRestoreRequest.position
            }
            let scale = pageScroll.zoomScale
            let boundsCenter = CGPoint(x: pageScroll.bounds.midX, y: pageScroll.bounds.midY)
            let centerInPaper = pageScroll.convert(boundsCenter, to: zoomContainer)
            let normalized = ViewportPositionMath.normalizedCenter(
                centerInPaper: centerInPaper,
                paperRect: CGRect(origin: .zero, size: appliedPaperSize)
            )
            return NotebookReadingPosition(
                pageID: pageID,
                zoomScale: scale,
                normalizedCenter: scale == 1.0 && paperFitsInViewport ? NotebookReadingPosition.defaultCenter : normalized,
                minimum: pageScroll.minimumZoomScale
            )
        }

        func update(pageID: UUID, content: PageContent, isCurrentPage: Bool, paperSize: CGSize,
                    isWhiteboard: Bool = false, topFloatingInset: CGFloat = 0,
                    requiresTwoFingerPan: Bool, fingerDrawingEnabled: Bool,
                    restoreRequest: ViewportRestoreRequest?, pagingZoom: CGFloat = 1) {
            loadViewIfNeeded()
            if self.pageID != pageID {
                positionBridge?.registerHorizontal(nil, for: self.pageID)
                self.pageID = pageID
            }
            let becameCurrent = isCurrentPage && !self.isCurrentPage
            let leftCurrent = !isCurrentPage && self.isCurrentPage
            self.isCurrentPage = isCurrentPage
            self.pagingZoom = pagingZoom
            if becameCurrent || leftCurrent { needsPageStartAlignment = true }
            if becameCurrent { pageScroll.lastPublishedZoom = nil }
            self.isWhiteboard = isWhiteboard
            self.topFloatingInset = max(0, topFloatingInset)
            self.targetPaperSize = paperSize
            pageScroll.requiresTwoFingerPan = requiresTwoFingerPan
            pageScroll.fingerDrawingEnabled = fingerDrawingEnabled
            paperHost.rootView = content

            if let restoreRequest, restoreRequest.position.pageID == pageID {
                if restoreRequest.id != appliedRestoreID {
                    pendingRestoreRequest = restoreRequest
                }
            } else {
                pendingRestoreRequest = nil
            }

            if leftCurrent {
                positionBridge?.registerHorizontal(nil, for: pageID)
                pendingRestoreRequest = nil
                anchorNormalizedCenter = NotebookReadingPosition.defaultCenter
            }
            applyPaperGeometryIfNeeded()
            updateCenteringInsets()

            if isCurrentPage {
                positionBridge?.registerHorizontal(self, for: pageID)
                if canvasViewport?.scrollView !== pageScroll {
                    canvasViewport?.scrollView = pageScroll
                    canvasViewport?.isPinching = pageScroll.isHandlingPinch
                }
                applyPendingRestoreIfReady()
            }
            applyPagingZoomIfNeeded()
            if isCurrentPage { canvasViewport?.updateDrawingRegions() }
        }

        private func applyPaperGeometryIfNeeded() {
            let boundsSize = pageScroll.bounds.size
            guard !pageScroll.isHandlingPinch, boundsSize.width > 1, boundsSize.height > 1,
                  targetPaperSize.width > 1, targetPaperSize.height > 1 else { return }
            let margins = EditorCanvasMetrics.horizontalFitPageMargin * 2
            let usableWidth = max(1, boundsSize.width - margins)
            let usableHeight = max(1, boundsSize.height - topFloatingInset - margins)
            let fitPageScale = min(usableWidth / targetPaperSize.width, usableHeight / targetPaperSize.height)
            let minScale = NotebookReadingPosition.freeZoomMinimum(
                fitPageScale: fitPageScale, preferredMinimum: isWhiteboard ? 0.45 : 0.5
            )
            let sizeChanged = abs(targetPaperSize.width - appliedPaperSize.width) > 0.5
                || abs(targetPaperSize.height - appliedPaperSize.height) > 0.5
                || abs(boundsSize.width - appliedBoundsSize.width) > 0.5
                || abs(boundsSize.height - appliedBoundsSize.height) > 0.5
            guard sizeChanged || abs(pageScroll.minimumZoomScale - minScale) > 0.0001 else { return }

            let hadPriorGeometry = appliedPaperSize.width > 1 && appliedPaperSize.height > 1
                && appliedBoundsSize.width > 1 && appliedBoundsSize.height > 1
            let previousZoom = pageScroll.zoomScale
            let preservesZoom = hadPriorGeometry && isCurrentPage && pendingRestoreRequest == nil
                && !needsPageStartAlignment
            let preservedZoom = min(max(minScale, previousZoom), pageScroll.maximumZoomScale)

            isApplyingProgrammaticPosition = true
            defer { isApplyingProgrammaticPosition = false }

            appliedPaperSize = targetPaperSize
            appliedBoundsSize = boundsSize
            pageScroll.minimumZoomScale = minScale
            let currentScale = pageScroll.zoomScale
            let scaledSize = CGSize(width: targetPaperSize.width * currentScale,
                                    height: targetPaperSize.height * currentScale)
            zoomContainer.bounds.size = targetPaperSize
            zoomContainer.center = CGPoint(x: scaledSize.width / 2, y: scaledSize.height / 2)
            pageScroll.contentSize = scaledSize

            if preservesZoom {
                if abs(pageScroll.zoomScale - preservedZoom) > 0.0001 {
                    pageScroll.setZoomScale(preservedZoom, animated: false)
                }
                updateCenteringInsets()
                let offset = ViewportPositionMath.horizontalContentOffset(
                    for: anchorNormalizedCenter,
                    paperSize: targetPaperSize,
                    zoomScale: pageScroll.zoomScale,
                    boundsSize: boundsSize,
                    contentSize: pageScroll.contentSize,
                    contentInset: pageScroll.contentInset
                )
                pageScroll.setContentOffset(offset, animated: false)
                if let position = currentReadingPosition() {
                    positionBridge?.recordLivePosition(position)
                }
                if abs(previousZoom - pageScroll.zoomScale) > 0.0001 {
                    positionBridge?.recordHorizontalZoom(pageScroll.zoomScale, for: pageID)
                    publishZoomAfterUpdate()
                }
            } else {
                updateCenteringInsets()
                if isWhiteboard {
                    let cx = max(-pageScroll.contentInset.left, (pageScroll.contentSize.width - boundsSize.width) * 0.5)
                    let cy = max(-pageScroll.contentInset.top, (pageScroll.contentSize.height - boundsSize.height) * 0.5)
                    pageScroll.contentOffset = CGPoint(x: cx, y: cy)
                } else {
                    pageScroll.contentOffset = CGPoint(x: -pageScroll.contentInset.left,
                                                       y: -pageScroll.contentInset.top)
                }
            }
        }

        private func applyPendingRestoreIfReady() {
            guard isCurrentPage, !pageScroll.isHandlingPinch,
                  let request = pendingRestoreRequest,
                  request.id != appliedRestoreID,
                  request.position.pageID == pageID,
                  appliedPaperSize.width > 1, appliedPaperSize.height > 1,
                  pageScroll.bounds.width > 1, pageScroll.bounds.height > 1
            else { return }

            let targetZoom = clampedZoom(request.position.zoomScale)
            let targetCenter = request.position.normalizedCenter

            isApplyingProgrammaticPosition = true
            if abs(pageScroll.zoomScale - targetZoom) > 0.0001 {
                pageScroll.setZoomScale(targetZoom, animated: false)
            }
            updateCenteringInsets()
            let offset: CGPoint
            let isDefaultCenter = abs(targetCenter.x - NotebookReadingPosition.defaultCenter.x) < 0.002
                && abs(targetCenter.y - NotebookReadingPosition.defaultCenter.y) < 0.002
            if request.alignToPageStart {
                offset = pageStartOffset
            } else if abs(targetZoom - 1.0) < 0.0001 && isDefaultCenter && paperFitsInViewport {
                offset = CGPoint(x: -pageScroll.contentInset.left, y: -pageScroll.contentInset.top)
            } else {
                offset = ViewportPositionMath.horizontalContentOffset(
                    for: targetCenter,
                    paperSize: appliedPaperSize,
                    zoomScale: pageScroll.zoomScale,
                    boundsSize: pageScroll.bounds.size,
                    contentSize: pageScroll.contentSize,
                    contentInset: pageScroll.contentInset
                )
            }
            pageScroll.setContentOffset(offset, animated: false)
            isApplyingProgrammaticPosition = false

            appliedRestoreID = request.id
            pendingRestoreRequest = nil
            needsPageStartAlignment = false

            canvasViewport?.scrollView = pageScroll
            canvasViewport?.isPinching = false
            canvasViewport?.updateDrawingRegions()
            recordUserPosition()
            publishZoomAfterUpdate()
            let completedID = request.id
            DispatchQueue.main.async { [weak self] in
                guard let self, self.appliedRestoreID == completedID else { return }
                self.onRestoreCompleted?(completedID)
            }
        }

        private func clampedZoom(_ zoom: CGFloat) -> CGFloat {
            min(max(zoom, pageScroll.minimumZoomScale), pageScroll.maximumZoomScale)
        }

        private var pageStartOffset: CGPoint {
            CGPoint(x: (pageScroll.contentSize.width - pageScroll.bounds.width) / 2,
                    y: -pageScroll.contentInset.top)
        }

        func pageStartJumpWillMove(to pageID: UUID) -> Bool {
            guard isCurrentPage, self.pageID == pageID else { return false }
            let offset = pageStartOffset
            return hypot(offset.x - pageScroll.contentOffset.x, offset.y - pageScroll.contentOffset.y) > 8
        }

        private func applyPagingZoomIfNeeded() {
            guard !isApplyingProgrammaticPosition, !pageScroll.isHandlingPinch, pendingRestoreRequest == nil,
                  appliedPaperSize.width > 1, appliedPaperSize.height > 1,
                  needsPageStartAlignment || !isCurrentPage else { return }
            let targetZoom = clampedZoom(positionBridge?.horizontalPagingZoom ?? pagingZoom)
            let zoomChanged = abs(targetZoom - pageScroll.zoomScale) > 0.0001
            guard zoomChanged || needsPageStartAlignment else { return }
            needsPageStartAlignment = false
            isApplyingProgrammaticPosition = true
            if zoomChanged { pageScroll.setZoomScale(targetZoom, animated: false) }
            updateCenteringInsets()
            if isWhiteboard && targetZoom == 1.0 {
                pageScroll.contentOffset = ViewportPositionMath.clampOffset(
                    CGPoint(x: pageStartOffset.x, y: (pageScroll.contentSize.height - pageScroll.bounds.height) / 2),
                    boundsSize: pageScroll.bounds.size, contentSize: pageScroll.contentSize, contentInset: pageScroll.contentInset
                )
            } else if pageScroll.contentOffset != pageStartOffset {
                pageScroll.contentOffset = pageStartOffset
            }
            isApplyingProgrammaticPosition = false
            if isCurrentPage {
                recordUserPosition()
                publishZoomAfterUpdate()
            }
        }

        private func publishZoomAfterUpdate() {
            let pageID = self.pageID
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCurrentPage, self.pageID == pageID,
                      self.pendingRestoreRequest == nil else { return }
                self.pageScroll.publishZoom(self.onZoomChanged)
            }
        }

        private func updateCenteringInsets(settling: Bool = false) {
            let boundsSize = pageScroll.bounds.size
            guard boundsSize.width > 0, boundsSize.height > 0, appliedPaperSize.width > 1 else { return }
            let contentSize = pageScroll.contentSize
            let baseTopInset = topFloatingInset > 0 ? topFloatingInset : EditorCanvasMetrics.horizontalFitPageMargin
            let target = ViewportPositionMath.centeringInsets(bounds: boundsSize, content: contentSize,
                                                               topPadding: baseTopInset,
                                                               bottomPadding: EditorCanvasMetrics.verticalOuterPadding)
            pageScroll.applyCenteringInsets(target, settling: settling)
            guard !pageScroll.isHandlingPinch else { return }
            let verticallyScrollable = contentSize.height + target.top + target.bottom > boundsSize.height + 2
            let zoomed = isWhiteboard || verticallyScrollable || pageScroll.zoomScale > 1.01
            pageScroll.bounces = zoomed
            pageScroll.alwaysBounceVertical = isWhiteboard
                ? contentSize.height > boundsSize.height
                : (verticallyScrollable || pageScroll.zoomScale > 1.01)
            pageScroll.alwaysBounceHorizontal = contentSize.width > boundsSize.width + 2
        }

        private var paperFitsInViewport: Bool {
            pageScroll.contentSize.width <= pageScroll.bounds.width + 0.5
                && pageScroll.contentSize.height + topFloatingInset <= pageScroll.bounds.height + 0.5
        }

        private func recordUserPosition() {
            guard isCurrentPage, !isApplyingProgrammaticPosition, pendingRestoreRequest == nil else { return }
            positionBridge?.recordHorizontalZoom(pageScroll.zoomScale, for: pageID)
            guard let pos = currentReadingPosition() else { return }
            anchorNormalizedCenter = pos.normalizedCenter
            positionBridge?.recordLivePosition(pos)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { zoomContainer }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            guard !isApplyingProgrammaticPosition else { return }
            pageScroll.isPinchInProgress = true
            pageScroll.bounces = true
            if isCurrentPage {
                canvasViewport?.scrollView = pageScroll
                canvasViewport?.isPinching = true
                canvasViewport?.updateDrawingRegions()
            }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            if !isApplyingProgrammaticPosition { updateCenteringInsets() }
            if isCurrentPage {
                canvasViewport?.updateDrawingRegions()
            }
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard !isApplyingProgrammaticPosition else { return }
            pageScroll.isPinchInProgress = false
            isApplyingProgrammaticPosition = true
            // UIKit owns the final scale. The delegate's measurement is not a second zoom command.
            updateCenteringInsets(settling: !pageScroll.isHandlingPinch)
            isApplyingProgrammaticPosition = false
            if isCurrentPage {
                canvasViewport?.isPinching = false
                canvasViewport?.updateDrawingRegions()
                recordUserPosition()
                publishZoomAfterUpdate()
            }
            pageScroll.setNeedsLayout()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if isCurrentPage {
                canvasViewport?.updateDrawingRegions()
                if !pageScroll.isHandlingPinch
                    && (pageScroll.isDragging || pageScroll.isDecelerating || pageScroll.isTracking) {
                    recordUserPosition()
                }
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                recordUserPosition()
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            recordUserPosition()
        }
    }

    private final class PageZoomScrollView: ViewportZoomScrollView {
        var requiresTwoFingerPan = false
        var fingerDrawingEnabled = false

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panGestureRecognizer {
                let exceedsWidth = contentSize.width > bounds.width + 2
                let exceedsHeight = contentSize.height + contentInset.top + contentInset.bottom > bounds.height + 2
                let exceedsBounds = exceedsWidth || exceedsHeight
                if !isHandlingPinch {
                    if !exceedsBounds { return false }
                    if panGestureRecognizer.numberOfTouches < 2,
                       ViewportPositionMath.canPageHorizontally(
                            motion: panGestureRecognizer.pagingMotion(in: self), offset: contentOffset.x,
                            boundsWidth: bounds.width, contentWidth: contentSize.width, inset: contentInset
                       ) { return false }
                }
                if requiresTwoFingerPan && panGestureRecognizer.numberOfTouches < 2 {
                    return false
                }
                if fingerDrawingEnabled && panGestureRecognizer.numberOfTouches == 1 {
                    var target = hitTest(gestureRecognizer.location(in: self), with: nil)
                    while let view = target, view !== self {
                        if view is PKCanvasView || (view as? DrawingCanvas.PageDrawingView)?.customEraserActive == true {
                            return false
                        }
                        target = view.superview
                    }
                }
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
    }
}

/// The scroll view zooms the whole document while keeping page coordinates unchanged.
struct EditorViewport<Content: View>: UIViewControllerRepresentable {
    @Binding var pageID: UUID?
    @Binding var zoom: CGFloat
    let canvasViewport: CanvasViewport
    let historyController: CanvasController?
    let scrollDirection: ScrollDirection
    let requiresTwoFingerPan: Bool
    let fingerDrawingEnabled: Bool
    /// 横向模式下末页白纸尺寸，用于等比例渲染拉动加页虚影卡片。
    var lastPagePaperSize: CGSize? = nil
    /// 页面总数与当前页码，用于滚动时浮现的页码胶囊。
    var pageCount: Int = 1
    var currentPageNumber: Int = 1
    /// 与 `EditorView` 共享的轻量位置桥接器（仅弱引用控制器）。
    var positionBridge: EditorViewportPositionBridge? = nil
    /// 按页面布局预计算的期望页框，避免 `LazyVStack`/`LazyHStack` 暂未实例化远页或重布局回收页时丢失目标页。
    var expectedPageFrames: [UUID: CGRect] = [:]
    /// 待在视图布局完成后应用的阅读位置或跳转目标。
    var restoreRequest: ViewportRestoreRequest? = nil
    /// 纵向模式下位置恢复完成回调（横向模式由单页容器回调）。
    var onRestoreCompleted: ((UUID) -> Void)? = nil
    var onPencilTap: ((UIPencilPreferredAction) -> Void)? = nil
    var onPencilSqueeze: ((CGPoint?) -> Void)? = nil
    var onThreeFingerSwipeDown: (() -> Void)?
    /// 在末页继续拖动超过阈值并松手时调用；nil 时保持原有行为。
    var onPullPastEndAddPage: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    func makeUIViewController(context: Context) -> Controller {
        Controller(content: content(), scrollDirection: scrollDirection)
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onPageChanged = { pageID = $0 }
        controller.onZoomChanged = { if zoom != $0 { zoom = $0 } }
        controller.onPullPastEndAddPage = onPullPastEndAddPage
        controller.onRestoreCompleted = onRestoreCompleted
        controller.onPencilTap = onPencilTap
        controller.onPencilSqueeze = onPencilSqueeze
        controller.canvasViewport = canvasViewport
        controller.historyController = historyController
        controller.positionBridge = positionBridge
        controller.update(content: content(), pageID: pageID, scrollDirection: scrollDirection,
                          requiresTwoFingerPan: requiresTwoFingerPan,
                          fingerDrawingEnabled: fingerDrawingEnabled,
                          lastPagePaperSize: lastPagePaperSize,
                          pageCount: pageCount, currentPageNumber: currentPageNumber,
                          expectedPageFrames: expectedPageFrames,
                          restoreRequest: restoreRequest,
                          pullToAddEnabled: EditorLayoutSettings.shared.pullToAddPageEnabled,
                          floatingPageNumberEnabled: EditorLayoutSettings.shared.showFloatingPageNumber,
                          onThreeFingerSwipeDown: onThreeFingerSwipeDown)
    }

    private struct DocumentContent: View {
        let content: Content
        let onPageFramesChanged: ([UUID: CGRect]) -> Void

        var body: some View {
            content
                .coordinateSpace(name: pageCoordinateSpace)
                .onPreferenceChange(EditorPageFrames.self, perform: onPageFramesChanged)
        }
    }

    final class Controller: UIViewController, UIScrollViewDelegate, ReadingPositionReadable, UIPencilInteractionDelegate {
        var onPageChanged: ((UUID) -> Void)?
        var onZoomChanged: ((CGFloat) -> Void)?
        var onRestoreCompleted: ((UUID) -> Void)?
        var onPencilTap: ((UIPencilPreferredAction) -> Void)?
        var onPencilSqueeze: ((CGPoint?) -> Void)?
        var onThreeFingerSwipeDown: (() -> Void)?
        var onPullPastEndAddPage: (() -> Void)?
        weak var historyController: CanvasController?
        weak var positionBridge: EditorViewportPositionBridge?
        weak var canvasViewport: CanvasViewport? {
            didSet {
                if scrollDirection == .vertical {
                    canvasViewport?.scrollView = scroll
                }
            }
        }

        private let scroll = InkScrollView()
        private let host: UIHostingController<DocumentContent>
        private let zoomContentView = UIView()
        private let pullIndicator = PullToAddIndicatorView()
        private let pageBadge = FloatingPageBadgeView()
        private let haptic = UIImpactFeedbackGenerator(style: .light)
        private var isArmedToAddPage = false
        private var hapticFiredThisDrag = false
        private var pullAddCooldownUntil: CFAbsoluteTime = 0
        private var animateNextRequestedPage = false
        private var isAnimatingToPage = false
        private var pageFrames: [UUID: CGRect] = [:]
        private var expectedPageFrames: [UUID: CGRect] = [:]
        private var lastPagePaperSize: CGSize?
        private var bindingPageID: UUID?
        private var visiblePageID: UUID?
        private var requestedPageID: UUID?
        private var scrollDirection: ScrollDirection
        private var hideBadgeWorkItem: DispatchWorkItem?
        private var pullToAddEnabled = true
        private var floatingPageNumberEnabled = true
        private var lastKnownPageCount = 1
        private var horizontalHostConstraints: [NSLayoutConstraint] = []
        private var needsVerticalMeasurement = true
        private var pendingRestoreRequest: ViewportRestoreRequest?
        private var appliedRestoreRequestID: UUID?
        private var isApplyingProgrammaticPosition = false
        private var anchorVerticalPosition: NotebookReadingPosition?
        private var pendingVerticalReanchor = false
        private var lastLayoutBoundsSize: CGSize = .zero
        private var representativePageHeight: CGFloat = 0

        init(content: Content, scrollDirection: ScrollDirection) {
            self.scrollDirection = scrollDirection
            host = UIHostingController(rootView: DocumentContent(
                content: content,
                onPageFramesChanged: { _ in }
            ))
            super.init(nibName: nil, bundle: nil)
        }

        deinit {
            positionBridge?.registerVertical(nil)
        }

        required init?(coder: NSCoder) { nil }

        override func loadView() {
            view = scroll
            scroll.accessibilityIdentifier = "editor.viewport"
            scroll.delegate = self
            scroll.scrollDirection = scrollDirection
            scroll.minimumZoomScale = 1.0
            scroll.maximumZoomScale = scrollDirection == .horizontal ? 1.0 : 4.0
            scroll.bouncesZoom = scrollDirection == .vertical
            scroll.pinchGestureRecognizer?.isEnabled = scrollDirection == .vertical
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.backgroundColor = .clear
            scroll.activePageScrollView = { [weak self] in self?.canvasViewport?.scrollView }
            scroll.onContentSizeChanged = { [weak self] _ in
                guard let self, self.scrollDirection == .horizontal,
                      !self.isApplyingProgrammaticPosition else { return }
                self.centerDocument()
                self.applyRequestedPage()
            }

            let undoTap = historyTap(touches: 2, action: #selector(undoWithTap(_:)))
            let redoTap = historyTap(touches: 3, action: #selector(redoWithTap(_:)))
            undoTap.require(toFail: redoTap)
            scroll.addGestureRecognizer(undoTap)
            scroll.addGestureRecognizer(redoTap)

            let focusSwipe = UISwipeGestureRecognizer(target: self, action: #selector(exitFocusWithSwipe(_:)))
            focusSwipe.numberOfTouchesRequired = 3
            focusSwipe.direction = .down
            focusSwipe.cancelsTouchesInView = false
            scroll.addGestureRecognizer(focusSwipe)

            // 相邻页也会同时挂载。笔身手势由唯一、常驻的外层视口接收，独立于页面命中测试。
            let pencil = UIPencilInteraction()
            pencil.delegate = self
            pencil.isEnabled = true
            scroll.addInteraction(pencil)

            addChild(host)
            host.safeAreaRegions = []
            host.view.backgroundColor = .clear
            attachDocumentHost()
            host.didMove(toParent: self)

            scroll.alwaysBounceHorizontal = scrollDirection == .horizontal
            scroll.alwaysBounceVertical = scrollDirection == .vertical
            scroll.isPagingEnabled = scrollDirection == .horizontal
            pullIndicator.isHidden = true
            pullIndicator.layer.zPosition = 2
            scroll.addSubview(pullIndicator)

            pageBadge.isHidden = true
            pageBadge.alpha = 0
            pageBadge.layer.zPosition = 1
            scroll.addSubview(pageBadge)
        }

        private func attachDocumentHost() {
            NSLayoutConstraint.deactivate(horizontalHostConstraints)
            horizontalHostConstraints = []
            host.view.removeFromSuperview()
            zoomContentView.removeFromSuperview()
            if scrollDirection == .vertical {
                host.sizingOptions = []
                host.view.translatesAutoresizingMaskIntoConstraints = true
                zoomContentView.bounds = .zero
                scroll.insertSubview(zoomContentView, at: 0)
                zoomContentView.addSubview(host.view)
                needsVerticalMeasurement = true
                return
            }
            host.sizingOptions = .intrinsicContentSize
            host.view.translatesAutoresizingMaskIntoConstraints = false
            scroll.insertSubview(host.view, at: 0)
            horizontalHostConstraints = [
                host.view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
                host.view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
            ]
            NSLayoutConstraint.activate(horizontalHostConstraints)
        }

        private func layoutVerticalDocumentIfNeeded() {
            let width = scroll.bounds.width
            guard scrollDirection == .vertical, !scroll.isHandlingPinch,
                  !isApplyingProgrammaticPosition, width > 1,
                  needsVerticalMeasurement || abs(zoomContentView.bounds.width - width) > 0.5
            else { return }
            if let expected = expectedPageFrames.values.first, abs(expected.width - width) > 2 { return }
            isApplyingProgrammaticPosition = true
            defer { isApplyingProgrammaticPosition = false }
            needsVerticalMeasurement = false
            let measured = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            guard measured.height.isFinite else { return }
            // LazyVStack can report the previous layout's height while its new width is resolving.
            // Known page geometry keeps a resize or a jump to a not-yet-realized page reachable.
            let lastPageBottom = expectedPageFrames.values.lazy.map(\.maxY).max() ?? 0
            let size = CGSize(width: width, height: max(1, measured.height, lastPageBottom))
            guard abs(size.width - zoomContentView.bounds.width) > 0.5
                || abs(size.height - zoomContentView.bounds.height) > 0.5 else { return }

            // Bounds are unscaled. Never write a frame on the view that UIKit has transformed.
            let offset = scroll.contentOffset
            let scale = scroll.zoomScale
            let scaledSize = CGSize(width: size.width * scale, height: size.height * scale)
            zoomContentView.bounds = CGRect(origin: .zero, size: size)
            zoomContentView.center = CGPoint(x: scaledSize.width / 2, y: scaledSize.height / 2)
            host.view.frame = zoomContentView.bounds
            scroll.contentSize = scaledSize
            centerDocument()
            let clampedOffset = ViewportPositionMath.clampOffset(
                offset, boundsSize: scroll.bounds.size,
                contentSize: scaledSize, contentInset: scroll.contentInset
            )
            if clampedOffset != scroll.contentOffset {
                scroll.setContentOffset(clampedOffset, animated: false)
            }
        }

        // iPadOS 17.0–17.4 使用旧入口。17.5 起 UIKit 仅调用 didReceiveTap。
        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            onPencilTap?(UIPencilInteraction.preferredTapAction)
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
            onPencilTap?(UIPencilInteraction.preferredTapAction)
        }

        @available(iOS 17.5, *)
        func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
            guard squeeze.phase == .ended else { return }
            let location = squeeze.hoverPose.map { scroll.convert($0.location, to: nil) }
            onPencilSqueeze?(location)
        }

        private func historyTap(touches: Int, action: Selector) -> UITapGestureRecognizer {
            let gesture = UITapGestureRecognizer(target: self, action: action)
            gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            gesture.numberOfTouchesRequired = touches
            return gesture
        }

        @objc private func undoWithTap(_ gesture: UITapGestureRecognizer) {
            guard selectCanvas(for: gesture) else { return }
            historyController?.undo()
        }

        @objc private func redoWithTap(_ gesture: UITapGestureRecognizer) {
            guard selectCanvas(for: gesture) else { return }
            historyController?.redo()
        }

        @objc private func exitFocusWithSwipe(_ gesture: UISwipeGestureRecognizer) {
            onThreeFingerSwipeDown?()
        }

        private func selectCanvas(for gesture: UITapGestureRecognizer) -> Bool {
            guard canvasViewport?.hasPendingInk != true else { return false }
            var target = scroll.hitTest(gesture.location(in: scroll), with: nil)
            while let view = target, view !== scroll {
                if let page = view as? DrawingCanvas.PageDrawingView {
                    guard page.appliedInitialDrawing, !page.hasPendingInk else { return false }
                    historyController?.canvas = page.canvas
                    return true
                }
                target = view.superview
            }
            return false
        }

        private func resolvedFrame(for id: UUID) -> CGRect? {
            if let expected = expectedPageFrames[id],
               scroll.bounds.width <= 1 || abs(expected.width - scroll.bounds.width) <= 2 {
                return expected
            }
            if let live = pageFrames[id],
               scroll.bounds.width <= 1 || abs(live.width - scroll.bounds.width) <= 2 {
                return live
            }
            return expectedPageFrames[id] ?? pageFrames[id]
        }

        func currentReadingPosition() -> NotebookReadingPosition? {
            guard scrollDirection == .vertical,
                  scroll.window != nil,
                  scroll.bounds.width > 1, scroll.bounds.height > 1
            else { return nil }
            if let pendingRestoreRequest {
                return pendingRestoreRequest.position
            }
            let pageID = visiblePageID ?? bindingPageID
            guard let pageID, let frame = resolvedFrame(for: pageID) else { return nil }
            let paperRect = ViewportPositionMath.verticalPaperRect(for: frame)
            let viewportCenter = CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
            let centerInHost = scroll.convert(viewportCenter, to: host.view)
            let normalized = ViewportPositionMath.normalizedCenter(
                centerInPaper: centerInHost,
                paperRect: paperRect
            )
            return NotebookReadingPosition(
                pageID: pageID,
                zoomScale: scroll.zoomScale,
                normalizedCenter: normalized,
                minimum: scroll.minimumZoomScale
            )
        }

        func pageStartJumpWillMove(to pageID: UUID) -> Bool {
            guard scrollDirection == .vertical,
                  scroll.window != nil,
                  scroll.bounds.height > 1,
                  let frame = resolvedFrame(for: pageID)
            else { return false }
            let centeredX = (scroll.contentSize.width - scroll.bounds.width) / 2
            return abs(centeredX - scroll.contentOffset.x) > 8 || ViewportPositionMath.verticalTopJumpMovesViewport(
                currentOffsetY: scroll.contentOffset.y,
                pageFrame: frame,
                boundsHeight: scroll.bounds.height,
                contentHeight: scroll.contentSize.height,
                contentInset: scroll.contentInset,
                zoom: scroll.zoomScale
            )
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let boundsChanged = lastLayoutBoundsSize.width > 1 && lastLayoutBoundsSize.height > 1
                && (abs(scroll.bounds.width - lastLayoutBoundsSize.width) > 0.5
                    || abs(scroll.bounds.height - lastLayoutBoundsSize.height) > 0.5)
            if boundsChanged, pendingRestoreRequest == nil, requestedPageID == nil {
                switch scrollDirection {
                case .horizontal:
                    if let visiblePageID {
                        requestedPageID = visiblePageID
                    }
                case .vertical:
                    if anchorVerticalPosition != nil {
                        pendingVerticalReanchor = true
                    } else if let visiblePageID {
                        requestedPageID = visiblePageID
                    }
                }
            }
            layoutVerticalDocumentIfNeeded()
            updateVerticalMinimumZoomScale()
            centerDocument()
            updatePagingEnabled()
            applyRequestedPage()
            if pendingVerticalReanchor, scrollDirection == .vertical,
               pendingRestoreRequest == nil, requestedPageID == nil {
                reanchorVerticalPositionIfPossible()
            }
            if scroll.bounds.width > 1 && scroll.bounds.height > 1 {
                lastLayoutBoundsSize = scroll.bounds.size
            }
            canvasViewport?.updateDrawingRegions()
            positionFloatingPageBadge()
        }

        func update(content: Content, pageID: UUID?, scrollDirection: ScrollDirection,
                    requiresTwoFingerPan: Bool, fingerDrawingEnabled: Bool,
                    lastPagePaperSize: CGSize?,
                    pageCount: Int, currentPageNumber: Int,
                    expectedPageFrames: [UUID: CGRect] = [:],
                    restoreRequest: ViewportRestoreRequest?,
                    pullToAddEnabled: Bool, floatingPageNumberEnabled: Bool,
                    onThreeFingerSwipeDown: (() -> Void)?) {
            self.onThreeFingerSwipeDown = onThreeFingerSwipeDown
            self.pullToAddEnabled = pullToAddEnabled
            self.floatingPageNumberEnabled = floatingPageNumberEnabled
            self.lastPagePaperSize = lastPagePaperSize
            self.lastKnownPageCount = max(1, pageCount)
            if !pullToAddEnabled {
                isArmedToAddPage = false
                hidePullIndicator()
            }
            if !floatingPageNumberEnabled { hideFloatingPageBadge() }
            let isMidHorizontalSwipe = scrollDirection == .horizontal
                && (scroll.isDragging || scroll.isDecelerating)
            if !isMidHorizontalSwipe {
                pageBadge.update(page: currentPageNumber, count: pageCount)
            }
            positionFloatingPageBadge()
            if scrollDirection != self.scrollDirection {
                loadViewIfNeeded()
                // Reset while the old vertical zoom view is still registered with UIKit.
                scroll.isPinchInProgress = false
                scroll.lastPublishedZoom = nil
                canvasViewport?.isPinching = false
                if scroll.zoomScale != 1.0 {
                    isApplyingProgrammaticPosition = true
                    scroll.setZoomScale(1.0, animated: false)
                    isApplyingProgrammaticPosition = false
                }
                self.scrollDirection = scrollDirection
                scroll.scrollDirection = scrollDirection
                if restoreRequest == nil && scrollDirection == .vertical {
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.scrollDirection == .vertical else { return }
                        self.scroll.publishZoom(self.onZoomChanged)
                    }
                }
                // 横向模式下外层只做纯分页器（缩放交给每页独立 HorizontalPageZoomContainer）；
                // 纵向长卷由外层缩放，下限随视口和单页高度而定。
                scroll.minimumZoomScale = 1.0
                scroll.maximumZoomScale = scrollDirection == .horizontal ? 1.0 : 4.0
                scroll.bouncesZoom = scrollDirection == .vertical
                scroll.pinchGestureRecognizer?.isEnabled = scrollDirection == .vertical
                if scrollDirection == .vertical {
                    canvasViewport?.scrollView = scroll
                }
                attachDocumentHost()
                updatePagingEnabled()
                pageFrames = [:]
                self.expectedPageFrames = [:]
                representativePageHeight = 0
                requestedPageID = pageID ?? visiblePageID
                anchorVerticalPosition = nil
                pendingVerticalReanchor = false
                lastLayoutBoundsSize = .zero
                isAnimatingToPage = false
                isArmedToAddPage = false
                hidePullIndicator()
                hideFloatingPageBadge()
            }
            positionBridge?.registerVertical(scrollDirection == .vertical ? self : nil)
            // 即使只有一页（contentSize == bounds），也要保留弹性超滚，GoodNotes 式
            // “滑过末页加页”依赖这段可拖出的距离。
            scroll.alwaysBounceHorizontal = scrollDirection == .horizontal
            scroll.alwaysBounceVertical = scrollDirection == .vertical
            scroll.showsHorizontalScrollIndicator = scrollDirection != .horizontal
            var clearedObsoleteRestore = false
            if let restoreRequest {
                if restoreRequest.id != appliedRestoreRequestID {
                    pendingRestoreRequest = restoreRequest
                    requestedPageID = restoreRequest.position.pageID
                    pendingVerticalReanchor = false
                }
            } else if let obsolete = pendingRestoreRequest {
                pendingRestoreRequest = nil
                if requestedPageID == obsolete.position.pageID {
                    requestedPageID = nil
                }
                clearedObsoleteRestore = true
            }
            if pageID != bindingPageID {
                bindingPageID = pageID
                if pendingRestoreRequest == nil, pageID != visiblePageID {
                    requestedPageID = pageID
                    pendingVerticalReanchor = false
                }
            } else if clearedObsoleteRestore,
                      pendingRestoreRequest == nil,
                      requestedPageID == nil,
                      let pageID,
                      pageID != visiblePageID {
                requestedPageID = pageID
            }
            let previousExpected = visiblePageID.flatMap { self.expectedPageFrames[$0] }
            self.expectedPageFrames = expectedPageFrames
            if scrollDirection == .vertical {
                updateRepresentativePageHeight(from: expectedPageFrames.isEmpty ? pageFrames : expectedPageFrames)
            }
            if pendingRestoreRequest == nil, requestedPageID == nil,
               let visiblePageID, let previousExpected,
               let updatedExpected = expectedPageFrames[visiblePageID] {
                let originShifted = abs(updatedExpected.minX - previousExpected.minX) > 1
                    || abs(updatedExpected.minY - previousExpected.minY) > 1
                let widthChanged = abs(updatedExpected.width - previousExpected.width) > 1
                if originShifted || widthChanged {
                    if scrollDirection == .vertical, anchorVerticalPosition?.pageID == visiblePageID {
                        pendingVerticalReanchor = true
                    } else {
                        requestedPageID = visiblePageID
                    }
                }
            }
            scroll.requiresTwoFingerPan = requiresTwoFingerPan
            scroll.fingerDrawingEnabled = fingerDrawingEnabled
            host.rootView = DocumentContent(content: content, onPageFramesChanged: { [weak self] frames in
                guard let self else { return }
                let previousFrame = visiblePageID.flatMap { self.pageFrames[$0] }
                let framesChanged = frames != pageFrames
                pageFrames = frames
                if self.scrollDirection == .vertical {
                    if framesChanged {
                        needsVerticalMeasurement = true
                        scroll.setNeedsLayout()
                    }
                    if self.expectedPageFrames.isEmpty {
                        updateRepresentativePageHeight(from: frames)
                    }
                }
                if self.expectedPageFrames.isEmpty,
                   pendingRestoreRequest == nil, requestedPageID == nil,
                   let visiblePageID, let previousFrame,
                   let frame = frames[visiblePageID] {
                    let originShifted = abs(frame.minX - previousFrame.minX) > 1
                        || abs(frame.minY - previousFrame.minY) > 1
                    let widthChanged = abs(frame.width - previousFrame.width) > 1
                    if originShifted || widthChanged {
                        if self.scrollDirection == .vertical, anchorVerticalPosition?.pageID == visiblePageID {
                            pendingVerticalReanchor = true
                        } else {
                            requestedPageID = visiblePageID
                        }
                    }
                }
                applyRequestedPage()
                if pendingVerticalReanchor, self.scrollDirection == .vertical,
                   pendingRestoreRequest == nil, requestedPageID == nil {
                    reanchorVerticalPositionIfPossible()
                }
                if let visiblePageID {
                    let pageStillExists = self.expectedPageFrames.isEmpty
                        ? (frames[visiblePageID] != nil)
                        : (self.expectedPageFrames[visiblePageID] != nil)
                    if !pageStillExists { reportVisiblePage() }
                }
            })
            if scrollDirection == .vertical {
                needsVerticalMeasurement = true
                layoutVerticalDocumentIfNeeded()
                scroll.setNeedsLayout()
            }
            applyRequestedPage()
            if pendingVerticalReanchor, scrollDirection == .vertical,
               pendingRestoreRequest == nil, requestedPageID == nil {
                reanchorVerticalPositionIfPossible()
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            scrollDirection == .vertical ? zoomContentView : nil
        }

        private func recordVerticalUserPosition() {
            guard scrollDirection == .vertical,
                  !isApplyingProgrammaticPosition,
                  !pendingVerticalReanchor,
                  pendingRestoreRequest == nil,
                  requestedPageID == nil,
                  let pos = currentReadingPosition()
            else { return }
            anchorVerticalPosition = pos
            positionBridge?.recordLivePosition(pos)
        }

        private func reanchorVerticalPositionIfPossible() {
            guard scrollDirection == .vertical,
                  !isApplyingProgrammaticPosition,
                  !scroll.isDragging, !scroll.isDecelerating, !scroll.isHandlingPinch,
                  let anchor = anchorVerticalPosition,
                  let frame = resolvedFrame(for: anchor.pageID),
                  scroll.bounds.width > 1, scroll.bounds.height > 1,
                  abs(frame.width - scroll.bounds.width) <= 2,
                  scroll.contentSize.width > 1, scroll.contentSize.height > 1
            else { return }
            let currentScale = max(0.01, scroll.zoomScale)
            guard abs(scroll.contentSize.width - scroll.bounds.width * currentScale) <= 2,
                  frame.maxY <= scroll.contentSize.height / currentScale + 1 else { return }
            isApplyingProgrammaticPosition = true
            defer { isApplyingProgrammaticPosition = false }
            centerDocument()
            let paperRect = ViewportPositionMath.verticalPaperRect(for: frame)
            let offset = ViewportPositionMath.clampedContentOffset(
                for: anchor.normalizedCenter,
                paperRect: paperRect,
                zoomScale: scroll.zoomScale,
                boundsSize: scroll.bounds.size,
                contentSize: scroll.contentSize,
                contentInset: scroll.contentInset
            )
            scroll.setContentOffset(offset, animated: false)
            pendingVerticalReanchor = false
            canvasViewport?.updateDrawingRegions()
        }

        private func finishVerticalUserInteraction() {
            guard scrollDirection == .vertical, !isApplyingProgrammaticPosition, !scroll.isHandlingPinch else { return }
            guard pendingVerticalReanchor else {
                reportVisiblePage()
                recordVerticalUserPosition()
                return
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scrollDirection == .vertical,
                      !self.scroll.isDragging, !self.scroll.isDecelerating, !self.scroll.isHandlingPinch
                else { return }
                if self.pendingVerticalReanchor {
                    self.reanchorVerticalPositionIfPossible()
                    // If the geometry is still unsettled, keep following the user's final scroll position.
                    self.pendingVerticalReanchor = false
                }
                self.reportVisiblePage()
                self.recordVerticalUserPosition()
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if scrollDirection == .vertical {
                canvasViewport?.updateDrawingRegions()
            }
            let isUserScrolling = scroll.isDragging || scroll.isDecelerating
                || scroll.isTracking
                || scroll.panGestureRecognizer.state == .began
                || scroll.panGestureRecognizer.state == .changed
            if !isApplyingProgrammaticPosition && isUserScrolling {
                switch scrollDirection {
                case .vertical:
                    if !scroll.isHandlingPinch {
                        reportVisiblePage()
                        recordVerticalUserPosition()
                    }
                case .horizontal:
                    handleHorizontalUserScroll()
                }
            }
            updatePullPastEndState()
            if scroll.isDragging || scroll.isDecelerating || isAnimatingToPage {
                showFloatingPageBadge()
            }
            positionFloatingPageBadge()
        }

        /// 横向分页滑动中避免在第 50% 位置打断 120Hz 减速动画：
        /// - 仅更新纯 UIKit 页码浮标；
        /// - 相邻 ±1 页已在活跃窗口中挂载，留到减速/松手结束后一次性提交 SwiftUI 状态；
        /// - 若连续快滑跨越 ≥2 页，立即提交以保证活跃页窗口跟得上。
        private func handleHorizontalUserScroll() {
            guard requestedPageID == nil, pendingRestoreRequest == nil,
                  !scroll.activePageIsPinching,
                  !isAnimatingToPage, !isApplyingProgrammaticPosition else { return }
            let frames = expectedPageFrames.isEmpty ? pageFrames : expectedPageFrames
            let center = CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
            let reading = scroll.convert(center, to: host.view)
            guard let candidateID = ViewportPositionMath.visiblePageID(
                for: reading,
                in: frames,
                scrollDirection: .horizontal,
                preferredPageID: visiblePageID
            ) else { return }

            let pageWidth = scroll.bounds.width
            if pageWidth > 1, let candidateFrame = frames[candidateID] {
                let pageNumber = Int((candidateFrame.minX / pageWidth).rounded()) + 1
                pageBadge.update(page: pageNumber, count: lastKnownPageCount)
                if let currentID = visiblePageID, let currentFrame = frames[currentID] {
                    if abs(candidateFrame.minX - currentFrame.minX) > pageWidth * 1.5 {
                        reportVisiblePage()
                    }
                    return
                }
            }
            if visiblePageID == nil {
                reportVisiblePage()
            }
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isAnimatingToPage = false
            pendingVerticalReanchor = false
            hapticFiredThisDrag = false
            isArmedToAddPage = false
            haptic.prepare()
            hidePullIndicator()
            // 连续快翻时若上一页减速尚未结束就开始下一次滑动，先提交已到达的页，防止活跃窗口滞后。
            if scrollDirection == .horizontal, !isApplyingProgrammaticPosition {
                reportVisiblePage()
            }
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView,
                                       withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            if scrollDirection == .horizontal, scroll.activePageIsPinching {
                // A pinch can begin while a previous paging swipe is still in flight.
                if let visiblePageID, let frame = resolvedFrame(for: visiblePageID) {
                    targetContentOffset.pointee.x = min(max(0, frame.minX),
                                                        max(0, scroll.contentSize.width - scroll.bounds.width))
                }
                isArmedToAddPage = false
                hidePullIndicator()
                return
            }
            let shouldAddPage = isArmedToAddPage && pullToAddEnabled
                && CFAbsoluteTimeGetCurrent() >= pullAddCooldownUntil
            isArmedToAddPage = false
            guard shouldAddPage else {
                hidePullIndicator(animated: true)
                return
            }

            pullAddCooldownUntil = CFAbsoluteTimeGetCurrent() + PullToAddPageMetrics.cooldown
            animateNextRequestedPage = true
            // 让 UIScrollView 先完成本次松手，再插入页面并请求跳转。
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard pullToAddEnabled, let onPullPastEndAddPage else {
                    animateNextRequestedPage = false
                    hidePullIndicator(animated: true)
                    return
                }
                onPullPastEndAddPage()
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                scheduleHideFloatingPageBadge()
                if scrollDirection == .horizontal {
                    reportVisiblePage()
                } else {
                    finishVerticalUserInteraction()
                }
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            scheduleHideFloatingPageBadge()
            if scrollDirection == .horizontal {
                reportVisiblePage()
            } else {
                finishVerticalUserInteraction()
            }
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            isAnimatingToPage = false
            reportVisiblePage()
            recordVerticalUserPosition()
            scheduleHideFloatingPageBadge()
        }

        /// 仅在直接拖动、未缩放时计算末页超滚距离并更新提示。
        private func updatePullPastEndState() {
            guard pullToAddEnabled,
                  onPullPastEndAddPage != nil,
                  scroll.isDragging,
                  !scroll.isHandlingPinch, !scroll.activePageIsPinching,
                  scroll.zoomScale <= 1.05, scroll.activePageZoomScale <= 1.05,
                  CFAbsoluteTimeGetCurrent() >= pullAddCooldownUntil
            else { return }

            let overscroll = currentOverscroll()
            let reveal = scrollDirection == .horizontal
                ? PullToAddPageMetrics.horizontalRevealOverscroll
                : PullToAddPageMetrics.revealOverscroll
            guard overscroll > reveal else {
                isArmedToAddPage = false
                hidePullIndicator()
                return
            }

            let armed = overscroll >= PullToAddPageMetrics.threshold
            isArmedToAddPage = armed
            if armed, !hapticFiredThisDrag {
                hapticFiredThisDrag = true
                haptic.impactOccurred()
            }
            showPullIndicator(armed: armed, overscroll: overscroll, reveal: reveal)
        }

        private func currentOverscroll() -> CGFloat {
            switch scrollDirection {
            case .horizontal:
                guard scroll.contentSize.width > 0 else { return 0 }
                let maxX = max(0, scroll.contentSize.width - scroll.bounds.width)
                return scroll.contentOffset.x - maxX
            case .vertical:
                guard scroll.contentSize.height > 0 else { return 0 }
                let maxY = max(0, scroll.contentSize.height - scroll.bounds.height)
                return scroll.contentOffset.y - maxY
            }
        }

        private func showPullIndicator(armed: Bool, overscroll: CGFloat, reveal: CGFloat) {
            let viewport = scroll.bounds
            let horizontal = scrollDirection == .horizontal
            if horizontal {
                guard let lastSlot = pageFrames.values.max(by: { $0.maxX < $1.maxX }) else { return }
                let slot = host.view.convert(lastSlot, to: scroll)
                let paperSize = lastPagePaperSize ?? slot.size
                let page = CGRect(x: slot.midX - paperSize.width / 2,
                                  y: slot.midY - paperSize.height / 2,
                                  width: paperSize.width,
                                  height: paperSize.height)
                let progress = min(1, (overscroll - reveal) / (PullToAddPageMetrics.threshold - reveal))
                // 从屏幕右边缘跟手展开，虚影左边缘最多滑到上一页白纸右侧 18pt 处。
                let adjacentX = min(viewport.maxX, page.maxX + 18)
                let x = viewport.maxX - (viewport.maxX - adjacentX) * progress
                pullIndicator.frame = CGRect(x: x, y: page.minY,
                                             width: page.width, height: page.height)
                pullIndicator.update(armed: armed, visibleWidth: min(page.width, viewport.maxX - x))
            } else {
                pullIndicator.frame = CGRect(x: viewport.midX - 110, y: viewport.maxY - 64,
                                             width: 220, height: 40)
                pullIndicator.update(armed: armed, visibleWidth: nil)
            }
            pullIndicator.alpha = 1
            pullIndicator.isHidden = false
        }

        private func hidePullIndicator(animated: Bool = false) {
            guard animated, !pullIndicator.isHidden else {
                pullIndicator.layer.removeAllAnimations()
                pullIndicator.alpha = 0
                pullIndicator.isHidden = true
                return
            }
            UIView.animate(withDuration: 0.22, delay: 0, options: .beginFromCurrentState) {
                self.pullIndicator.alpha = 0
            } completion: { [weak self] _ in
                guard let self, pullIndicator.alpha == 0 else { return }
                pullIndicator.isHidden = true
            }
        }

        private func showFloatingPageBadge() {
            guard floatingPageNumberEnabled else { return }
            hideBadgeWorkItem?.cancel()
            guard pageBadge.isHidden || pageBadge.alpha < 1 else { return }
            pageBadge.isHidden = false
            UIView.animate(withDuration: 0.16, delay: 0, options: .beginFromCurrentState) {
                self.pageBadge.alpha = 1
            }
        }

        private func positionFloatingPageBadge() {
            pageBadge.center = CGPoint(x: scroll.bounds.minX + pageBadge.bounds.width / 2 + 22,
                                       y: scroll.bounds.maxY - pageBadge.bounds.height / 2 - 22)
        }

        private func scheduleHideFloatingPageBadge() {
            hideBadgeWorkItem?.cancel()
            guard !pageBadge.isHidden else { return }
            let item = DispatchWorkItem { [weak self] in
                self?.hideFloatingPageBadge(animated: true)
            }
            hideBadgeWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: item)
        }

        private func hideFloatingPageBadge(animated: Bool = false) {
            hideBadgeWorkItem?.cancel()
            hideBadgeWorkItem = nil
            guard animated, !pageBadge.isHidden else {
                pageBadge.layer.removeAllAnimations()
                pageBadge.isHidden = true
                pageBadge.alpha = 0
                return
            }
            UIView.animate(withDuration: 0.25, delay: 0, options: .beginFromCurrentState) {
                self.pageBadge.alpha = 0
            } completion: { [weak self] _ in
                guard let self, pageBadge.alpha == 0 else { return }
                pageBadge.isHidden = true
            }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            if scrollDirection == .vertical && !isApplyingProgrammaticPosition { centerDocument() }
            canvasViewport?.updateDrawingRegions()
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            guard scrollDirection == .vertical, !isApplyingProgrammaticPosition else { return }
            scroll.isPinchInProgress = true
            pendingVerticalReanchor = false
            isArmedToAddPage = false
            hidePullIndicator()
            canvasViewport?.isPinching = true
            canvasViewport?.updateDrawingRegions()
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            guard scrollDirection == .vertical, !isApplyingProgrammaticPosition else { return }
            scroll.isPinchInProgress = false
            isApplyingProgrammaticPosition = true
            centerDocument(settling: !scroll.isHandlingPinch)
            isApplyingProgrammaticPosition = false
            canvasViewport?.isPinching = false
            canvasViewport?.updateDrawingRegions()
            finishVerticalUserInteraction()
            scroll.setNeedsLayout()
            publishVerticalZoomAfterUpdate()
        }

        private func updateRepresentativePageHeight(from frames: [UUID: CGRect]) {
            // The tallest page gives a stable fit reference for mixed-size documents.
            // Changing the visible page while panning must not change the active zoom range.
            representativePageHeight = frames.values.lazy.map(\.height).max() ?? 0
        }

        private func updateVerticalMinimumZoomScale() {
            guard scrollDirection == .vertical, scroll.bounds.height > 1,
                  representativePageHeight > 1, !scroll.isHandlingPinch,
                  !isApplyingProgrammaticPosition else { return }
            let usableHeight = max(1, scroll.bounds.height - EditorCanvasMetrics.verticalOuterPadding * 2)
            let minScale = NotebookReadingPosition.freeZoomMinimum(
                fitPageScale: usableHeight / representativePageHeight
            )
            guard abs(scroll.minimumZoomScale - minScale) > 0.0001 else { return }

            let previousZoom = scroll.zoomScale
            isApplyingProgrammaticPosition = true
            scroll.minimumZoomScale = minScale
            if scroll.zoomScale < minScale {
                scroll.setZoomScale(minScale, animated: false)
            }
            isApplyingProgrammaticPosition = false
            guard abs(previousZoom - scroll.zoomScale) > 0.0001 else { return }
            if anchorVerticalPosition != nil { pendingVerticalReanchor = true }
            publishVerticalZoomAfterUpdate()
        }

        private func publishVerticalZoomAfterUpdate() {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scrollDirection == .vertical,
                      self.pendingRestoreRequest == nil else { return }
                self.scroll.publishZoom(self.onZoomChanged)
            }
        }

        private func centerDocument(settling: Bool = false) {
            let target = ViewportPositionMath.centeringInsets(bounds: scroll.bounds.size, content: scroll.contentSize)
            if scrollDirection == .vertical {
                scroll.applyCenteringInsets(target, settling: settling)
            } else if scroll.contentInset != target {
                scroll.contentInset = target // Paging still needs its native terminal overscroll.
            }
        }

        private func updatePagingEnabled() {
            scroll.isPagingEnabled = scrollDirection == .horizontal
        }

        private func applyRequestedPage() {
            guard !isApplyingProgrammaticPosition, !scroll.isHandlingPinch else { return }
            if let request = pendingRestoreRequest, request.id != appliedRestoreRequestID {
                applyPendingRestore(request)
                return
            }
            guard let id = requestedPageID, let frame = resolvedFrame(for: id), scroll.bounds.height > 1,
                  scroll.bounds.width > 1,
                  abs(frame.width - scroll.bounds.width) <= 2 else { return }
            let offset: CGPoint
            switch scrollDirection {
            case .vertical:
                let currentScale = max(0.01, scroll.zoomScale)
                guard abs(scroll.contentSize.width - scroll.bounds.width * currentScale) <= 2,
                      frame.maxY * currentScale <= scroll.contentSize.height + 1 else { return }
                offset = CGPoint(x: scroll.contentOffset.x,
                                 y: verticalPageStartY(frame))
            case .horizontal:
                guard frame.maxX * scroll.zoomScale <= scroll.contentSize.width + 1 else { return }
                let maximumX = max(0, scroll.contentSize.width - scroll.bounds.width)
                let centeredX = frame.midX * scroll.zoomScale - scroll.bounds.width / 2
                offset = CGPoint(x: min(max(0, centeredX), maximumX), y: scroll.contentOffset.y)
            }
            let addingPage = animateNextRequestedPage
            let animated = addingPage && offset != scroll.contentOffset
            animateNextRequestedPage = false
            isAnimatingToPage = animated
            if !animated { isApplyingProgrammaticPosition = true }
            scroll.setContentOffset(offset, animated: animated)
            visiblePageID = id
            requestedPageID = nil
            pendingVerticalReanchor = false
            if !animated {
                isApplyingProgrammaticPosition = false
                recordVerticalUserPosition()
            }
            if addingPage { hidePullIndicator(animated: true) }
        }

        private func applyPendingRestore(_ request: ViewportRestoreRequest) {
            let id = request.position.pageID
            guard let frame = resolvedFrame(for: id),
                  scroll.bounds.width > 1, scroll.bounds.height > 1,
                  abs(frame.width - scroll.bounds.width) <= 2,
                  scroll.contentSize.width > 1, scroll.contentSize.height > 1
            else { return }

            switch scrollDirection {
            case .vertical:
                let currentScale = max(0.01, scroll.zoomScale)
                guard abs(scroll.contentSize.width - scroll.bounds.width * currentScale) <= 2,
                      frame.maxY <= scroll.contentSize.height / currentScale + 1,
                      frame.maxX <= scroll.contentSize.width / currentScale + 1
                else { return }

                let targetZoom = min(max(request.position.zoomScale, scroll.minimumZoomScale), scroll.maximumZoomScale)
                isApplyingProgrammaticPosition = true
                if abs(scroll.zoomScale - targetZoom) > 0.001 {
                    scroll.setZoomScale(targetZoom, animated: false)
                    scroll.layoutIfNeeded()
                }
                centerDocument()
                let offset: CGPoint
                if request.alignToPageStart {
                    offset = CGPoint(x: (scroll.contentSize.width - scroll.bounds.width) / 2,
                                     y: verticalPageStartY(frame))
                } else {
                    let paperRect = ViewportPositionMath.verticalPaperRect(for: frame)
                    offset = ViewportPositionMath.clampedContentOffset(
                        for: request.position.normalizedCenter,
                        paperRect: paperRect,
                        zoomScale: scroll.zoomScale,
                        boundsSize: scroll.bounds.size,
                        contentSize: scroll.contentSize,
                        contentInset: scroll.contentInset
                    )
                }
                scroll.setContentOffset(offset, animated: false)
                visiblePageID = id
                requestedPageID = nil
                appliedRestoreRequestID = request.id
                pendingRestoreRequest = nil
                pendingVerticalReanchor = false
                isApplyingProgrammaticPosition = false
                lastLayoutBoundsSize = scroll.bounds.size

                if request.alignToPageStart {
                    anchorVerticalPosition = currentReadingPosition()
                        ?? NotebookReadingPosition(pageID: id)
                } else {
                    anchorVerticalPosition = NotebookReadingPosition(
                        pageID: id,
                        zoomScale: scroll.zoomScale,
                        normalizedCenter: request.position.normalizedCenter,
                        minimum: scroll.minimumZoomScale
                    )
                }
                if let pos = anchorVerticalPosition {
                    positionBridge?.recordLivePosition(pos)
                }
                canvasViewport?.scrollView = scroll
                canvasViewport?.isPinching = false
                canvasViewport?.updateDrawingRegions()
                publishVerticalZoomAfterUpdate()
                let completedID = request.id
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.appliedRestoreRequestID == completedID else { return }
                    self.onRestoreCompleted?(completedID)
                }

            case .horizontal:
                guard frame.maxX * scroll.zoomScale <= scroll.contentSize.width + 1 else { return }
                let maximumX = max(0, scroll.contentSize.width - scroll.bounds.width)
                let centeredX = frame.midX * scroll.zoomScale - scroll.bounds.width / 2
                let offset = CGPoint(x: min(max(0, centeredX), maximumX), y: scroll.contentOffset.y)
                isApplyingProgrammaticPosition = true
                scroll.setContentOffset(offset, animated: false)
                visiblePageID = id
                requestedPageID = nil
                appliedRestoreRequestID = request.id
                pendingRestoreRequest = nil
                pendingVerticalReanchor = false
                isApplyingProgrammaticPosition = false
            }
        }

        private func verticalPageStartY(_ frame: CGRect) -> CGFloat {
            ViewportPositionMath.verticalTopOffsetY(for: frame, boundsHeight: scroll.bounds.height,
                                                    contentHeight: scroll.contentSize.height,
                                                    contentInset: scroll.contentInset, zoom: scroll.zoomScale)
        }

        private func reportVisiblePage() {
            guard requestedPageID == nil, pendingRestoreRequest == nil,
                  !pendingVerticalReanchor, !scroll.isHandlingPinch, !scroll.activePageIsPinching,
                  !isAnimatingToPage, !isApplyingProgrammaticPosition else { return }
            let frames = expectedPageFrames.isEmpty ? pageFrames : expectedPageFrames
            let center = CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
            let reading = scroll.convert(center, to: host.view)
            let id = ViewportPositionMath.visiblePageID(
                for: reading,
                in: frames,
                scrollDirection: scrollDirection,
                preferredPageID: visiblePageID
            )
            guard let id, id != visiblePageID else { return }
            visiblePageID = id
            DispatchQueue.main.async { [weak self] in
                guard let self, visiblePageID == id, requestedPageID == nil else { return }
                onPageChanged?(id)
            }
        }
    }

    private final class InkScrollView: ViewportZoomScrollView {
        private let pinchGate = HorizontalPinchGate()
        var scrollDirection: ScrollDirection = .vertical {
            didSet { pinchGate.isEnabled = scrollDirection == .horizontal }
        }
        var requiresTwoFingerPan = false
        var fingerDrawingEnabled = false
        var activePageScrollView: (() -> UIScrollView?)?
        var onContentSizeChanged: ((CGSize) -> Void)?

        private var activeZoomPage: ViewportZoomScrollView? {
            guard scrollDirection == .horizontal,
                  let page = activePageScrollView?() as? ViewportZoomScrollView,
                  page !== self, page.isDescendant(of: self) else { return nil }
            return page
        }

        var activePageIsPinching: Bool { activeZoomPage?.isHandlingPinch ?? false }
        var activePageZoomScale: CGFloat { activeZoomPage?.zoomScale ?? 1 }

        override init(frame: CGRect) {
            super.init(frame: frame)
            pinchGate.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            pinchGate.cancelsTouchesInView = false
            pinchGate.delaysTouchesEnded = false
            pinchGate.isEnabled = false
            addGestureRecognizer(pinchGate)
            panGestureRecognizer.require(toFail: pinchGate)
        }

        required init?(coder: NSCoder) { nil }

        override var contentSize: CGSize {
            didSet {
                if abs(contentSize.width - oldValue.width) > 0.5
                    || abs(contentSize.height - oldValue.height) > 0.5 {
                    onContentSizeChanged?(contentSize)
                }
            }
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panGestureRecognizer {
                if scrollDirection == .horizontal {
                    guard !activePageIsPinching, panGestureRecognizer.numberOfTouches < 2 else { return false }
                    let motion = panGestureRecognizer.pagingMotion(in: self)
                    guard abs(motion.x) >= abs(motion.y) else { return false }
                    if let page = activeZoomPage,
                       !ViewportPositionMath.canPageHorizontally(motion: motion, offset: page.contentOffset.x,
                                                                boundsWidth: page.bounds.width,
                                                                contentWidth: page.contentSize.width, inset: page.contentInset) {
                        return false
                    }
                }
                if requiresTwoFingerPan && panGestureRecognizer.numberOfTouches < 2 {
                    return false
                }
                if fingerDrawingEnabled && panGestureRecognizer.numberOfTouches == 1 {
                    var target = hitTest(gestureRecognizer.location(in: self), with: nil)
                    while let view = target, view !== self {
                        if view is PKCanvasView || (view as? DrawingCanvas.PageDrawingView)?.customEraserActive == true {
                            return false
                        }
                        target = view.superview
                    }
                }
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
    }
}

/// Only paging waits briefly for a second finger. Waiting for the actual pinch
/// to fail would stall genuine one-finger page swipes until that finger lifted.
private final class HorizontalPinchGate: UIGestureRecognizer {
    private var hasFirstTouch = false
    private var deadline: DispatchWorkItem?

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard state == .possible else { return }
        if hasFirstTouch || touches.count > 1 {
            deadline?.cancel()
            state = .recognized
        } else {
            hasFirstTouch = true
            let timeout = DispatchWorkItem { [weak self] in
                guard let self, self.state == .possible else { return }
                self.state = .failed
            }
            deadline = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(45), execute: timeout)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        if state == .possible { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        if state == .possible { state = .failed }
    }

    override func reset() {
        super.reset()
        deadline?.cancel()
        deadline = nil
        hasFirstTouch = false
    }
}

/// 末页超滚时滑入的「新纸张虚影页」：半透明纸面、虚线/实线描边、圆形 + 徽标与提示文字。
private final class PullToAddIndicatorView: UIView {
    private let card = UIView()
    private let iconView = UIImageView()
    private let label = UILabel()
    private let border = CAShapeLayer()
    private var visibleWidth: CGFloat?
    private var armed = false

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 240, height: 320))
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "editor.pullToAddPage"

        card.layer.cornerCurve = .continuous
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.12
        card.layer.shadowRadius = 10
        card.layer.shadowOffset = CGSize(width: 0, height: 4)
        card.layer.addSublayer(border)
        addSubview(card)

        iconView.contentMode = .scaleAspectFit
        label.font = .systemFont(ofSize: 14, weight: .semibold)
        label.textAlignment = .center
        label.numberOfLines = 3
        addSubview(iconView)
        addSubview(label)
        update(armed: false, visibleWidth: nil)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        card.frame = bounds
        border.frame = card.bounds
        border.path = UIBezierPath(roundedRect: card.bounds.insetBy(dx: 0.75, dy: 0.75),
                                   cornerRadius: card.layer.cornerRadius - 0.75).cgPath

        if let visibleWidth {
            // 图标与提示在已经露出的纸面上居中，避免被视口边缘截断。
            let iconSize = min(44, max(0, visibleWidth - 16), bounds.height / 3)
            let labelWidth = min(160, max(0, visibleWidth - 12))
            let labelHeight = min(54, label.sizeThatFits(CGSize(width: labelWidth, height: 54)).height)
            let centerX = visibleWidth / 2
            let top = (bounds.height - iconSize - 8 - labelHeight) / 2
            iconView.frame = CGRect(x: centerX - iconSize / 2, y: top,
                                    width: iconSize, height: iconSize)
            label.frame = CGRect(x: centerX - labelWidth / 2, y: iconView.frame.maxY + 8,
                                 width: labelWidth, height: labelHeight)
            iconView.alpha = min(1, max(0, (visibleWidth - 18) / 28))
            label.alpha = min(1, max(0, (visibleWidth - 32) / 34))
        } else {
            let labelWidth = ceil(label.intrinsicContentSize.width)
            let start = (bounds.width - 18 - 8 - labelWidth) / 2
            iconView.frame = CGRect(x: start, y: 11, width: 18, height: 18)
            label.frame = CGRect(x: iconView.frame.maxX + 8, y: 0,
                                 width: labelWidth, height: bounds.height)
            iconView.alpha = 1
            label.alpha = 1
        }
    }

    func update(armed: Bool, visibleWidth: CGFloat?) {
        defer {
            self.visibleWidth = visibleWidth
            setNeedsLayout()
        }
        let isGhost = visibleWidth != nil
        guard self.armed != armed || (self.visibleWidth != nil) != isGhost
                || label.text == nil else { return }
        self.armed = armed
        let text = armed ? "松开添加新页" : "继续拉动添加新页"
        label.text = text
        label.textColor = armed ? .label : .secondaryLabel
        iconView.image = UIImage(systemName: armed ? "plus.circle.fill" : "plus.circle")
        iconView.tintColor = armed ? .systemBlue : .secondaryLabel
        card.layer.cornerRadius = isGhost ? 6 : 20
        card.backgroundColor = UIColor.secondarySystemBackground.withAlphaComponent(0.88)
        border.strokeColor = (armed ? UIColor.systemBlue.withAlphaComponent(0.8) : .separator).cgColor
        border.fillColor = UIColor.clear.cgColor
        border.lineWidth = armed ? 1.5 : 1
        border.lineDashPattern = isGhost && !armed ? [5, 4] : nil
        accessibilityLabel = text
        accessibilityValue = armed ? "已就绪" : "提示"
    }
}

/// 翻页滚动时浮现在左下角的毛玻璃页码胶囊。
private final class FloatingPageBadgeView: UIView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    private let label = UILabel()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "editor.floatingPageBadge"
        layer.cornerRadius = 15
        layer.cornerCurve = .continuous
        layer.masksToBounds = true
        layer.borderWidth = 1
        layer.borderColor = UIColor.separator.withAlphaComponent(0.5).cgColor

        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        label.textColor = .label
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        addSubview(blur)
        blur.contentView.addSubview(label)
        bounds = CGRect(x: 0, y: 0, width: 74, height: 30)
        update(page: 1, count: 1)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        blur.frame = bounds
        label.frame = blur.contentView.bounds
    }

    func update(page: Int, count: Int) {
        let total = max(1, count)
        let text = "\(min(max(1, page), total)) / \(total)"
        accessibilityLabel = "页码"
        accessibilityValue = text
        guard label.text != text else { return }
        label.text = text
        let width = max(64, ceil(label.intrinsicContentSize.width) + 26)
        bounds = CGRect(origin: .zero, size: CGSize(width: width, height: 30))
        setNeedsLayout()
    }
}
