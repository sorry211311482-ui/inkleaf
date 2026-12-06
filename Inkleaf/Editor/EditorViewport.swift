import PencilKit
import SwiftUI
import UIKit

private let pageCoordinateSpace = "editorViewportContent"

/// 滑过末页自动加页的阈值与时间参数（测试可直接核对）。
enum PullToAddPageMetrics {
    /// 超过该超滚距离才触发加页。
    static let threshold: CGFloat = 56
    /// 超滚超过该距离才显示胶囊提示。
    static let revealOverscroll: CGFloat = 12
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

/// The scroll view zooms the whole document while keeping page coordinates unchanged.
struct EditorViewport<Content: View>: UIViewControllerRepresentable {
    @Binding var pageID: UUID?
    @Binding var zoom: CGFloat
    let canvasViewport: CanvasViewport
    let historyController: CanvasController?
    let scrollDirection: ScrollDirection
    let scrollEnabled: Bool
    let fingerDrawingEnabled: Bool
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
                          scrollEnabled: scrollEnabled,
                          fingerDrawingEnabled: fingerDrawingEnabled,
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
            didSet { canvasViewport?.scrollView = scroll }
        }

        private let scroll = InkScrollView()
        private let host: UIHostingController<DocumentContent>
        private let pullIndicator = PullToAddIndicatorView()
        private let haptic = UIImpactFeedbackGenerator(style: .medium)
        private var isArmedToAddPage = false
        private var hapticFiredThisDrag = false
        private var pullAddCooldownUntil: CFAbsoluteTime = 0
        private var animateNextRequestedPage = false
        private var pageFrames: [UUID: CGRect] = [:]
        private var bindingPageID: UUID?
        private var visiblePageID: UUID?
        private var requestedPageID: UUID?
        private var scrollDirection: ScrollDirection = .vertical
        private var hostWidthConstraint: NSLayoutConstraint!
        private var hostHeightConstraint: NSLayoutConstraint!

        init(content: Content) {
            host = UIHostingController(rootView: DocumentContent(content: content, onPageFramesChanged: { _ in }))
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func loadView() {
            view = scroll
            scroll.accessibilityIdentifier = "editor.viewport"
            scroll.delegate = self
            scroll.minimumZoomScale = 0.5
            scroll.maximumZoomScale = 4
            scroll.bouncesZoom = false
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
            scroll.addSubview(pullIndicator)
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
        }

        func update(content: Content, pageID: UUID?, scrollDirection: ScrollDirection,
                    scrollEnabled: Bool, fingerDrawingEnabled: Bool,
                    onThreeFingerSwipeDown: (() -> Void)?) {
            self.onThreeFingerSwipeDown = onThreeFingerSwipeDown
            if scrollDirection != self.scrollDirection {
                loadViewIfNeeded()
                self.scrollDirection = scrollDirection
                hostWidthConstraint.isActive = scrollDirection == .vertical
                hostHeightConstraint.isActive = scrollDirection == .horizontal
                updatePagingEnabled()
                pageFrames = [:]
                requestedPageID = pageID ?? visiblePageID
                isArmedToAddPage = false
                hidePullIndicator()
            }
            // 即使只有一页（contentSize == bounds），也要保留弹性超滚，GoodNotes 式
            // “滑过末页加页”依赖这段可拖出的距离。
            scroll.alwaysBounceHorizontal = scrollDirection == .horizontal
            scroll.alwaysBounceVertical = scrollDirection == .vertical
            scroll.showsHorizontalScrollIndicator = scrollDirection != .horizontal
            if pageID != bindingPageID {
                bindingPageID = pageID
                if pageID != visiblePageID { requestedPageID = pageID }
            }
            scroll.isScrollEnabled = scrollEnabled
            scroll.pinchGestureRecognizer?.isEnabled = scrollEnabled
            scroll.fingerDrawingEnabled = fingerDrawingEnabled
            host.rootView = DocumentContent(content: content) { [weak self] frames in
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
            }
            applyRequestedPage()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { host.view }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            canvasViewport?.updateDrawingRegions()
            reportVisiblePage()
            updatePullPastEndState()
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            hapticFiredThisDrag = false
            isArmedToAddPage = false
            haptic.prepare()
        }

        func scrollViewWillEndDragging(_ scrollView: UIScrollView,
                                       withVelocity velocity: CGPoint,
                                       targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            let shouldAddPage = isArmedToAddPage
                && CFAbsoluteTimeGetCurrent() >= pullAddCooldownUntil
            isArmedToAddPage = false
            hidePullIndicator()
            guard shouldAddPage else { return }

            pullAddCooldownUntil = CFAbsoluteTimeGetCurrent() + PullToAddPageMetrics.cooldown
            hapticFiredThisDrag = false
            animateNextRequestedPage = true
            // 让 UIScrollView 先完成本次松手，再插入页面并请求跳转。
            DispatchQueue.main.async { [weak self] in
                self?.onPullPastEndAddPage?()
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            hapticFiredThisDrag = false
            isArmedToAddPage = false
            hidePullIndicator()
        }

        /// 仅在直接拖动、未缩放时计算末页超滚距离并更新提示。
        private func updatePullPastEndState() {
            guard onPullPastEndAddPage != nil,
                  scroll.isDragging,
                  scroll.zoomScale <= 1.05,
                  CFAbsoluteTimeGetCurrent() >= pullAddCooldownUntil
            else { return }

            let overscroll = currentOverscroll()
            guard overscroll > PullToAddPageMetrics.revealOverscroll else {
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
            showPullIndicator(armed: armed)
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

        private func showPullIndicator(armed: Bool) {
            pullIndicator.update(armed: armed)
            pullIndicator.isHidden = false
            pullIndicator.layer.zPosition = 10_000
            let size = pullIndicator.bounds.size
            let originX = scroll.contentOffset.x
            let originY = scroll.contentOffset.y
            switch scrollDirection {
            case .horizontal:
                pullIndicator.center = CGPoint(
                    x: originX + scroll.bounds.width - size.width / 2 - 20,
                    y: originY + scroll.bounds.midY
                )
            case .vertical:
                pullIndicator.center = CGPoint(
                    x: originX + scroll.bounds.midX,
                    y: originY + scroll.bounds.height - size.height / 2 - 24
                )
            }
        }

        private func hidePullIndicator() {
            pullIndicator.isHidden = true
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
            canvasViewport?.updateDrawingRegions()
            onZoomChanged?(scale)
        }

        private func centerDocument() {
            let inset = max(0, (scroll.bounds.width - scroll.contentSize.width) / 2)
            if scroll.contentInset.left != inset {
                scroll.contentInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
            }
        }

        private func updatePagingEnabled() {
            scroll.isPagingEnabled = scrollDirection == .horizontal && scroll.zoomScale <= 1.01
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
            let animated = animateNextRequestedPage
            animateNextRequestedPage = false
            scroll.setContentOffset(offset, animated: animated)
            visiblePageID = id
            requestedPageID = nil
        }

        private func reportVisiblePage() {
            guard requestedPageID == nil else { return }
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
        var fingerDrawingEnabled = false

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if fingerDrawingEnabled, gestureRecognizer === panGestureRecognizer,
               panGestureRecognizer.numberOfTouches == 1 {
                var target = hitTest(gestureRecognizer.location(in: self), with: nil)
                while let view = target, view !== self {
                    if view is PKCanvasView { return false }
                    target = view.superview
                }
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
    }
}

/// 末页超滚时显示的胶囊提示：未达阈值提示继续滑动，达到阈值高亮提示松手。
private final class PullToAddIndicatorView: UIView {
    private static let height: CGFloat = 40
    private let iconView = UIImageView()
    private let label = UILabel()

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 220, height: Self.height))
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityIdentifier = "editor.pullToAddPage"
        layer.cornerRadius = Self.height / 2
        layer.borderWidth = 1
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.16
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)

        iconView.contentMode = .scaleAspectFit
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.lineBreakMode = .byClipping
        addSubview(iconView)
        addSubview(label)
        update(armed: false)
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let iconSize: CGFloat = 18
        iconView.frame = CGRect(x: 14, y: (bounds.height - iconSize) / 2,
                                width: iconSize, height: iconSize)
        label.frame = CGRect(x: iconView.frame.maxX + 8, y: 0,
                             width: max(0, bounds.width - iconView.frame.maxX - 8 - 14),
                             height: bounds.height)
    }

    func update(armed: Bool) {
        let text = armed ? "松开添加新页" : "继续滑动添加新页"
        label.text = text
        label.textColor = armed ? .label : .secondaryLabel
        iconView.image = UIImage(systemName: armed ? "plus.circle.fill" : "plus.circle")
        iconView.tintColor = armed ? .systemBlue : .secondaryLabel
        backgroundColor = armed
            ? UIColor.systemBlue.withAlphaComponent(0.18)
            : UIColor.secondarySystemBackground.withAlphaComponent(0.94)
        layer.borderColor = (armed
            ? UIColor.systemBlue.withAlphaComponent(0.55)
            : UIColor.separator).cgColor
        accessibilityLabel = text
        accessibilityValue = armed ? "已就绪" : "提示"

        let textWidth = ceil(label.intrinsicContentSize.width)
        bounds = CGRect(x: 0, y: 0,
                        width: 14 + 18 + 8 + textWidth + 14,
                        height: Self.height)
        setNeedsLayout()
    }
}
