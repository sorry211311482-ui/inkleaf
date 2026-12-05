import PencilKit
import SwiftUI
import UIKit

private let pageCoordinateSpace = "editorViewportContent"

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
    @ViewBuilder let content: () -> Content

    func makeUIViewController(context: Context) -> Controller {
        Controller(content: content())
    }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.onPageChanged = { pageID = $0 }
        controller.onZoomChanged = { zoom = $0 }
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
        weak var historyController: CanvasController?
        weak var canvasViewport: CanvasViewport? {
            didSet { canvasViewport?.scrollView = scroll }
        }

        private let scroll = InkScrollView()
        private let host: UIHostingController<DocumentContent>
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
            }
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
            switch scrollDirection {
            case .vertical:
                guard frame.maxY * scroll.zoomScale <= scroll.contentSize.height + 1 else { return }
                let maximumY = max(0, scroll.contentSize.height - scroll.bounds.height)
                let offset = CGPoint(x: scroll.contentOffset.x, y: min(frame.minY * scroll.zoomScale, maximumY))
                scroll.setContentOffset(offset, animated: false)
            case .horizontal:
                guard frame.maxX * scroll.zoomScale <= scroll.contentSize.width + 1 else { return }
                let maximumX = max(0, scroll.contentSize.width - scroll.bounds.width)
                let centeredX = frame.midX * scroll.zoomScale - scroll.bounds.width / 2
                let offset = CGPoint(x: min(max(0, centeredX), maximumX), y: scroll.contentOffset.y)
                scroll.setContentOffset(offset, animated: false)
            }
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
