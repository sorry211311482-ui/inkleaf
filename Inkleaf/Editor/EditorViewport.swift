import PencilKit
import SwiftUI
import UIKit

private let pageCoordinateSpace = "editorViewportContent"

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
/// - 开启 bouncesZoom 弹性阻尼：低于 100% 时单页在屏幕正中柔和回弹归位到 100%，高于 100% 拥有原生惯性与边缘回弹。
struct HorizontalPageZoomContainer<PageContent: View>: UIViewControllerRepresentable {
    let pageID: UUID
    let isCurrentPage: Bool
    let paperSize: CGSize
    let requiresTwoFingerPan: Bool
    let fingerDrawingEnabled: Bool
    let canvasViewport: CanvasViewport
    let onZoomChanged: (CGFloat) -> Void
    @ViewBuilder let content: () -> PageContent

    func makeUIViewController(context: Context) -> Controller {
        Controller(content: content())
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.canvasViewport = canvasViewport
        controller.onZoomChanged = onZoomChanged
        controller.update(
            content: content(),
            isCurrentPage: isCurrentPage,
            paperSize: paperSize,
            requiresTwoFingerPan: requiresTwoFingerPan,
            fingerDrawingEnabled: fingerDrawingEnabled
        )
    }

    final class Controller: UIViewController, UIScrollViewDelegate {
        var onZoomChanged: ((CGFloat) -> Void)?
        weak var canvasViewport: CanvasViewport?

        private let pageScroll = PageZoomScrollView()
        private let zoomContainer = UIView()
        private let paperHost: UIHostingController<PageContent>
        private var isCurrentPage = false
        private var targetPaperSize: CGSize = .zero
        private var appliedPaperSize: CGSize = .zero
        private var appliedBoundsSize: CGSize = .zero

        init(content: PageContent) {
            paperHost = UIHostingController(rootView: content)
            super.init(nibName: nil, bundle: nil)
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
            if isCurrentPage {
                canvasViewport?.updateDrawingRegions()
            }
        }

        func update(content: PageContent, isCurrentPage: Bool, paperSize: CGSize,
                    requiresTwoFingerPan: Bool, fingerDrawingEnabled: Bool) {
            loadViewIfNeeded()
            let becameCurrent = isCurrentPage && !self.isCurrentPage
            let leftCurrent = !isCurrentPage && self.isCurrentPage
            self.isCurrentPage = isCurrentPage
            self.targetPaperSize = paperSize
            pageScroll.requiresTwoFingerPan = requiresTwoFingerPan
            pageScroll.fingerDrawingEnabled = fingerDrawingEnabled
            paperHost.rootView = content

            if leftCurrent, pageScroll.zoomScale > 1.001 {
                resetZoomToFit()
            }
            applyPaperGeometryIfNeeded()
            updateCenteringInsets()

            if isCurrentPage {
                if canvasViewport?.scrollView !== pageScroll {
                    canvasViewport?.scrollView = pageScroll
                }
                if becameCurrent {
                    onZoomChanged?(max(1.0, pageScroll.zoomScale))
                }
                canvasViewport?.updateDrawingRegions()
            }
        }

        private func applyPaperGeometryIfNeeded() {
            let boundsSize = pageScroll.bounds.size
            guard boundsSize.width > 1, boundsSize.height > 1,
                  targetPaperSize.width > 1, targetPaperSize.height > 1 else { return }
            let sizeChanged = abs(targetPaperSize.width - appliedPaperSize.width) > 0.5
                || abs(targetPaperSize.height - appliedPaperSize.height) > 0.5
                || abs(boundsSize.width - appliedBoundsSize.width) > 0.5
                || abs(boundsSize.height - appliedBoundsSize.height) > 0.5
            guard sizeChanged else { return }

            appliedPaperSize = targetPaperSize
            appliedBoundsSize = boundsSize
            let hadZoom = pageScroll.zoomScale > 1.001
            if hadZoom {
                pageScroll.setZoomScale(1.0, animated: false)
            }
            zoomContainer.transform = .identity
            zoomContainer.frame = CGRect(origin: .zero, size: targetPaperSize)
            pageScroll.contentSize = targetPaperSize
            updateCenteringInsets()
            pageScroll.contentOffset = CGPoint(x: -pageScroll.contentInset.left,
                                               y: -pageScroll.contentInset.top)
            if hadZoom && isCurrentPage {
                onZoomChanged?(1.0)
            }
        }

        private func resetZoomToFit() {
            pageScroll.setZoomScale(1.0, animated: false)
            zoomContainer.transform = .identity
            if appliedPaperSize.width > 1 {
                zoomContainer.frame = CGRect(origin: .zero, size: appliedPaperSize)
                pageScroll.contentSize = appliedPaperSize
            }
            updateCenteringInsets()
            pageScroll.contentOffset = CGPoint(x: -pageScroll.contentInset.left,
                                               y: -pageScroll.contentInset.top)
        }

        private func updateCenteringInsets() {
            let boundsSize = pageScroll.bounds.size
            guard boundsSize.width > 0, boundsSize.height > 0 else { return }
            let contentSize = pageScroll.contentSize
            let hInset = max(0, (boundsSize.width - contentSize.width) / 2)
            let vInset = max(0, (boundsSize.height - contentSize.height) / 2)
            let target = UIEdgeInsets(top: vInset, left: hInset, bottom: vInset, right: hInset)
            if pageScroll.contentInset != target {
                pageScroll.contentInset = target
            }
            let zoomed = pageScroll.zoomScale > 1.01 || pageScroll.isZooming || pageScroll.isZoomBouncing
            pageScroll.bounces = zoomed
            pageScroll.alwaysBounceVertical = pageScroll.zoomScale > 1.01
            pageScroll.alwaysBounceHorizontal = contentSize.width > boundsSize.width
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { zoomContainer }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            if isCurrentPage {
                canvasViewport?.scrollView = pageScroll
                canvasViewport?.isPinching = true
                canvasViewport?.updateDrawingRegions()
            }
            updateCenteringInsets()
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            updateCenteringInsets()
            if isCurrentPage {
                canvasViewport?.updateDrawingRegions()
            }
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            let settledScale = max(1.0, scale)
            updateCenteringInsets()
            if settledScale <= 1.005 {
                pageScroll.contentOffset = CGPoint(x: -pageScroll.contentInset.left,
                                                   y: -pageScroll.contentInset.top)
            }
            if isCurrentPage {
                canvasViewport?.isPinching = false
                canvasViewport?.updateDrawingRegions()
                onZoomChanged?(settledScale <= 1.005 ? 1.0 : settledScale)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if isCurrentPage {
                canvasViewport?.updateDrawingRegions()
            }
        }
    }

    private final class PageZoomScrollView: UIScrollView {
        var requiresTwoFingerPan = false
        var fingerDrawingEnabled = false

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panGestureRecognizer {
                // 100% 整页适配状态下，将滑动手势直接交给外层横向翻页器以顺滑翻页与拉出末页虚影。
                if zoomScale <= 1.01 && !isZooming && !isZoomBouncing {
                    return false
                }
                if requiresTwoFingerPan && panGestureRecognizer.numberOfTouches < 2 {
                    return false
                }
                if fingerDrawingEnabled && panGestureRecognizer.numberOfTouches == 1 {
                    var target = hitTest(gestureRecognizer.location(in: self), with: nil)
                    while let view = target, view !== self {
                        if view is PKCanvasView { return false }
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
    var onThreeFingerSwipeDown: (() -> Void)?
    /// 在末页继续拖动超过阈值并松手时调用；nil 时保持原有行为。
    var onPullPastEndAddPage: (() -> Void)? = nil
    @ViewBuilder let content: () -> Content

    func makeUIViewController(context: Context) -> Controller {
        Controller(content: content())
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onPageChanged = { pageID = $0 }
        controller.onZoomChanged = { zoom = $0 }
        controller.onPullPastEndAddPage = onPullPastEndAddPage
        controller.canvasViewport = canvasViewport
        controller.historyController = historyController
        controller.update(content: content(), pageID: pageID, scrollDirection: scrollDirection,
                          requiresTwoFingerPan: requiresTwoFingerPan,
                          fingerDrawingEnabled: fingerDrawingEnabled,
                          lastPagePaperSize: lastPagePaperSize,
                          pageCount: pageCount, currentPageNumber: currentPageNumber,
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

    final class Controller: UIViewController, UIScrollViewDelegate {
        var onPageChanged: ((UUID) -> Void)?
        var onZoomChanged: ((CGFloat) -> Void)?
        var onThreeFingerSwipeDown: (() -> Void)?
        var onPullPastEndAddPage: (() -> Void)?
        weak var historyController: CanvasController?
        weak var canvasViewport: CanvasViewport? {
            didSet {
                if scrollDirection == .vertical {
                    canvasViewport?.scrollView = scroll
                }
            }
        }

        private let scroll = InkScrollView()
        private let host: UIHostingController<DocumentContent>
        private let pullIndicator = PullToAddIndicatorView()
        private let pageBadge = FloatingPageBadgeView()
        private let haptic = UIImpactFeedbackGenerator(style: .light)
        private var isArmedToAddPage = false
        private var hapticFiredThisDrag = false
        private var pullAddCooldownUntil: CFAbsoluteTime = 0
        private var animateNextRequestedPage = false
        private var isAnimatingToPage = false
        private var pageFrames: [UUID: CGRect] = [:]
        private var lastPagePaperSize: CGSize?
        private var bindingPageID: UUID?
        private var visiblePageID: UUID?
        private var requestedPageID: UUID?
        private var scrollDirection: ScrollDirection = .vertical
        private var hideBadgeWorkItem: DispatchWorkItem?
        private var pullToAddEnabled = true
        private var floatingPageNumberEnabled = true
        private var hostWidthConstraint: NSLayoutConstraint!
        private var hostHeightConstraint: NSLayoutConstraint!

        init(content: Content) {
            host = UIHostingController(rootView: DocumentContent(
                content: content,
                onPageFramesChanged: { _ in }
            ))
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func loadView() {
            view = scroll
            scroll.accessibilityIdentifier = "editor.viewport"
            scroll.delegate = self
            scroll.minimumZoomScale = 1.0
            scroll.maximumZoomScale = 4.0
            scroll.bouncesZoom = true
            scroll.contentInsetAdjustmentBehavior = .never
            scroll.backgroundColor = .clear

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

            addChild(host)
            host.safeAreaRegions = []
            host.sizingOptions = .intrinsicContentSize
            host.view.backgroundColor = .clear
            host.view.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(host.view)
            hostWidthConstraint = host.view.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
            hostHeightConstraint = host.view.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
            NSLayoutConstraint.activate([
                host.view.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
                host.view.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
                host.view.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
                host.view.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
                hostWidthConstraint
            ])
            host.didMove(toParent: self)

            scroll.alwaysBounceHorizontal = true
            scroll.alwaysBounceVertical = true
            pullIndicator.isHidden = true
            pullIndicator.layer.zPosition = 2
            scroll.addSubview(pullIndicator)

            pageBadge.isHidden = true
            pageBadge.alpha = 0
            pageBadge.layer.zPosition = 1
            scroll.addSubview(pageBadge)
        }

        private func historyTap(touches: Int, action: Selector) -> UITapGestureRecognizer {
            let gesture = UITapGestureRecognizer(target: self, action: action)
            gesture.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            gesture.numberOfTouchesRequired = touches
            return gesture
        }

        @objc private func undoWithTap(_ gesture: UITapGestureRecognizer) {
            selectCanvas(for: gesture)
            historyController?.undo()
        }

        @objc private func redoWithTap(_ gesture: UITapGestureRecognizer) {
            selectCanvas(for: gesture)
            historyController?.redo()
        }

        @objc private func exitFocusWithSwipe(_ gesture: UISwipeGestureRecognizer) {
            onThreeFingerSwipeDown?()
        }

        private func selectCanvas(for gesture: UITapGestureRecognizer) {
            var target = scroll.hitTest(gesture.location(in: scroll), with: nil)
            while let view = target, view !== scroll {
                if let page = view as? DrawingCanvas.PageDrawingView {
                    historyController?.canvas = page.canvas
                    return
                }
                target = view.superview
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            centerDocument()
            updatePagingEnabled()
            applyRequestedPage()
            canvasViewport?.updateDrawingRegions()
            positionFloatingPageBadge()
        }

        func update(content: Content, pageID: UUID?, scrollDirection: ScrollDirection,
                    requiresTwoFingerPan: Bool, fingerDrawingEnabled: Bool,
                    lastPagePaperSize: CGSize?,
                    pageCount: Int, currentPageNumber: Int,
                    pullToAddEnabled: Bool, floatingPageNumberEnabled: Bool,
                    onThreeFingerSwipeDown: (() -> Void)?) {
            self.onThreeFingerSwipeDown = onThreeFingerSwipeDown
            self.pullToAddEnabled = pullToAddEnabled
            self.floatingPageNumberEnabled = floatingPageNumberEnabled
            self.lastPagePaperSize = lastPagePaperSize
            if !pullToAddEnabled {
                isArmedToAddPage = false
                hidePullIndicator()
            }
            if !floatingPageNumberEnabled { hideFloatingPageBadge() }
            pageBadge.update(page: currentPageNumber, count: pageCount)
            positionFloatingPageBadge()
            if scrollDirection != self.scrollDirection {
                loadViewIfNeeded()
                self.scrollDirection = scrollDirection
                if scroll.zoomScale > 1.001 {
                    scroll.setZoomScale(1.0, animated: false)
                }
                onZoomChanged?(1.0)
                // 横向模式下外层只做纯分页器（缩放交给每页独立 HorizontalPageZoomContainer）；
                // 纵向长卷模式下外层直接提供 1.0...4.0 原生弹性双指缩放。
                scroll.minimumZoomScale = 1.0
                scroll.maximumZoomScale = scrollDirection == .horizontal ? 1.0 : 4.0
                scroll.bouncesZoom = scrollDirection == .vertical
                scroll.pinchGestureRecognizer?.isEnabled = scrollDirection == .vertical
                if scrollDirection == .vertical {
                    canvasViewport?.scrollView = scroll
                }
                hostWidthConstraint.isActive = scrollDirection == .vertical
                hostHeightConstraint.isActive = scrollDirection == .horizontal
                updatePagingEnabled()
                pageFrames = [:]
                requestedPageID = pageID ?? visiblePageID
                isAnimatingToPage = false
                isArmedToAddPage = false
                hidePullIndicator()
                hideFloatingPageBadge()
            }
            // 即使只有一页（contentSize == bounds），也要保留弹性超滚，GoodNotes 式
            // “滑过末页加页”依赖这段可拖出的距离。
            scroll.alwaysBounceHorizontal = scrollDirection == .horizontal
            scroll.alwaysBounceVertical = scrollDirection == .vertical
            scroll.showsHorizontalScrollIndicator = scrollDirection != .horizontal
            if pageID != bindingPageID {
                bindingPageID = pageID
                if pageID != visiblePageID {
                    requestedPageID = pageID
                }
            }
            scroll.isScrollEnabled = true
            scroll.pinchGestureRecognizer?.isEnabled = scrollDirection == .vertical
            scroll.requiresTwoFingerPan = requiresTwoFingerPan
            scroll.fingerDrawingEnabled = fingerDrawingEnabled
            host.rootView = DocumentContent(content: content, onPageFramesChanged: { [weak self] frames in
                guard let self else { return }
                let previousFrame = visiblePageID.flatMap { self.pageFrames[$0] }
                pageFrames = frames
                if requestedPageID == nil, let visiblePageID, let previousFrame,
                   let frame = frames[visiblePageID],
                   abs(frame.minX - previousFrame.minX) > 1 || abs(frame.minY - previousFrame.minY) > 1 {
                    requestedPageID = visiblePageID
                }
                applyRequestedPage()
                if let visiblePageID, frames[visiblePageID] == nil { reportVisiblePage() }
            })
            applyRequestedPage()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            scrollDirection == .vertical ? host.view : nil
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if scrollDirection == .vertical {
                canvasViewport?.updateDrawingRegions()
            }
            reportVisiblePage()
            updatePullPastEndState()
            if scroll.isDragging || scroll.isDecelerating || isAnimatingToPage {
                showFloatingPageBadge()
            }
            positionFloatingPageBadge()
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isAnimatingToPage = false
            hapticFiredThisDrag = false
            isArmedToAddPage = false
            haptic.prepare()
            hidePullIndicator()
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView,
                                       withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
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
            if !decelerate { scheduleHideFloatingPageBadge() }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            scheduleHideFloatingPageBadge()
        }

        func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
            isAnimatingToPage = false
            reportVisiblePage()
            scheduleHideFloatingPageBadge()
        }

        /// 仅在直接拖动、未缩放时计算末页超滚距离并更新提示。
        private func updatePullPastEndState() {
            guard pullToAddEnabled,
                  onPullPastEndAddPage != nil,
                  scroll.isDragging,
                  scroll.zoomScale <= 1.05,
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
            centerDocument()
            updatePagingEnabled()
            canvasViewport?.updateDrawingRegions()
            reportVisiblePage()
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            canvasViewport?.isPinching = true
            canvasViewport?.updateDrawingRegions()
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            canvasViewport?.isPinching = false
            let settledScale = max(1.0, scale)
            centerDocument()
            updatePagingEnabled()
            canvasViewport?.updateDrawingRegions()
            onZoomChanged?(settledScale <= 1.005 ? 1.0 : settledScale)
        }

        private func centerDocument() {
            let horizontalInset = max(0, (scroll.bounds.width - scroll.contentSize.width) / 2)
            let verticalInset = max(0, (scroll.bounds.height - scroll.contentSize.height) / 2)
            let target = UIEdgeInsets(top: verticalInset, left: horizontalInset,
                                      bottom: verticalInset, right: horizontalInset)
            if scroll.contentInset != target {
                scroll.contentInset = target
            }
        }

        private func updatePagingEnabled() {
            scroll.isPagingEnabled = scrollDirection == .horizontal
        }

        private func applyRequestedPage() {
            guard let id = requestedPageID, let frame = pageFrames[id], scroll.bounds.height > 0,
                  scroll.bounds.width > 0 else { return }
            let offset: CGPoint
            switch scrollDirection {
            case .vertical:
                guard frame.maxY * scroll.zoomScale <= scroll.contentSize.height + 1 else { return }
                let maximumY = max(0, scroll.contentSize.height - scroll.bounds.height)
                offset = CGPoint(x: scroll.contentOffset.x,
                                 y: min(frame.minY * scroll.zoomScale, maximumY))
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
            scroll.setContentOffset(offset, animated: animated)
            visiblePageID = id
            requestedPageID = nil
            if addingPage { hidePullIndicator(animated: true) }
        }

        private func reportVisiblePage() {
            guard requestedPageID == nil, !isAnimatingToPage else { return }
            let center = CGPoint(x: scroll.bounds.midX, y: scroll.bounds.midY)
            let reading = scroll.convert(center, to: host.view)
            let id = pageFrames.min(by: {
                let first = scrollDirection == .vertical
                    ? abs($0.value.midY - reading.y)
                    : abs($0.value.midX - reading.x)
                let second = scrollDirection == .vertical
                    ? abs($1.value.midY - reading.y)
                    : abs($1.value.midX - reading.x)
                return first < second
            })?.key
            guard let id, id != visiblePageID else { return }
            visiblePageID = id
            DispatchQueue.main.async { [weak self] in
                guard let self, visiblePageID == id, requestedPageID == nil else { return }
                onPageChanged?(id)
            }
        }
    }

    private final class InkScrollView: UIScrollView {
        var requiresTwoFingerPan = false
        var fingerDrawingEnabled = false

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === panGestureRecognizer {
                if requiresTwoFingerPan && panGestureRecognizer.numberOfTouches < 2 {
                    return false
                }
                if fingerDrawingEnabled && panGestureRecognizer.numberOfTouches == 1 {
                    var target = hitTest(gestureRecognizer.location(in: self), with: nil)
                    while let view = target, view !== self {
                        if view is PKCanvasView { return false }
                        target = view.superview
                    }
                }
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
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
