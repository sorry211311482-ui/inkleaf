import UIKit
import UIKit.UIGestureRecognizerSubclass

/// 监听书写停顿（GoodNotes 式落笔末端长按停留自动拉直为直线 + 不抬笔继续拖拽微调终点）以及套索路径，不阻断 PencilKit 原生手势。
final class CanvasTouchObserver: UIGestureRecognizer {
    static let holdDuration: TimeInterval = 0.40

    var onContact: (() -> Void)?
    /// 参数 1：若停留触发了直线拉直，传入 (起点, 吸附后终点)；参数 2：是否达到停顿时长（用于封闭几何图形识别）。
    var onLift: (((start: CGPoint, end: CGPoint)?, Bool) -> Void)?
    var onLassoTrace: (([CGPoint]) -> Void)?
    var previewInkColor: UIColor = .label
    var previewLineWidth: CGFloat = 3
    var holdStraightenEnabled = false
    /// 减少滞后（铅笔 / 荧光笔）：放大停顿判定容差，减少自然微颤触发的重复清空，
    /// 让笔迹更快稳定下来，降低跟手延迟的观感。
    var reduceLagEnabled = false

    private var activeTouch: UITouch?
    private var lastWindowPoint: CGPoint = .zero
    private var lastMotion: TimeInterval = 0
    private var holdAnchorInPage: CGPoint = .zero
    private var startInPage: CGPoint = .zero
    private var currentInPage: CGPoint = .zero
    private var snappedEndInPage: CGPoint = .zero
    private var hasSnappedLine = false
    private var holdWorkItem: DispatchWorkItem?
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    private let outline = CAShapeLayer()
    private let outlinePath = UIBezierPath()
    private let snappedPreview = CAShapeLayer()
    private var trace: [CGPoint] = []

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func reset() {
        super.reset()
        cancelHoldTimer()
        restorePreviewLayers()
        activeTouch = nil
        hasSnappedLine = false
        outline.removeFromSuperlayer()
        outlinePath.removeAllPoints()
        trace.removeAll(keepingCapacity: true)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard activeTouch == nil, touches.count == 1, let touch = touches.first else {
            finish(straightLine: nil, held: false)
            return
        }
        activeTouch = touch
        lastWindowPoint = touch.location(in: view?.window)
        lastMotion = touch.timestamp
        hasSnappedLine = false

        let pagePoint = touch.location(in: view?.superview ?? view)
        startInPage = pagePoint
        currentInPage = pagePoint
        holdAnchorInPage = pagePoint
        snappedEndInPage = pagePoint
        trace = [pagePoint]

        if onLassoTrace != nil, let page = view?.superview {
            outlinePath.removeAllPoints()
            outlinePath.move(to: pagePoint)
            outline.fillColor = nil
            outline.strokeColor = UIColor.systemBlue.cgColor
            outline.lineDashPattern = [5, 4]
            outline.lineWidth = 1.5
            outline.path = outlinePath.cgPath
            page.layer.addSublayer(outline)
        } else {
            haptic.prepare()
            onContact?()
            if holdStraightenEnabled {
                scheduleHoldTimer()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if let touch = activeTouch, touches.contains(touch) {
            trackMotion(of: touch)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = activeTouch, touches.contains(touch) else { return }
        trackMotion(of: touch)
        cancelHoldTimer()
        let held = hasSnappedLine || (touch.timestamp - lastMotion >= Self.holdDuration)
        if onLassoTrace != nil {
            onLassoTrace?(trace)
            finish(straightLine: nil, held: false)
        } else {
            let line: (CGPoint, CGPoint)?
            if hasSnappedLine {
                line = (startInPage, snappedEndInPage)
            } else if held && holdStraightenEnabled && StraightInkStroke.isLinearCandidate(trace) {
                line = (startInPage, StraightInkStroke.snappedEndpoint(from: startInPage, to: currentInPage))
            } else {
                line = nil
            }
            finish(straightLine: line, held: held)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        cancelHoldTimer()
        finish(straightLine: nil, held: false)
    }

    private func trackMotion(of touch: UITouch) {
        let windowPt = touch.location(in: view?.window)
        let pagePt = touch.location(in: view?.superview ?? view)
        currentInPage = pagePt

        if onLassoTrace != nil {
            if hypot(windowPt.x - lastWindowPoint.x, windowPt.y - lastWindowPoint.y) >= 3 {
                lastMotion = touch.timestamp
                lastWindowPoint = windowPt
                trace.append(pagePt)
                outlinePath.addLine(to: pagePt)
                outline.path = outlinePath.cgPath
            }
            return
        }

        if hasSnappedLine {
            // 已触发停留变直线：不抬笔继续移动笔尖可实时微调直线终点与角度（对齐 GoodNotes 手感）。
            snappedEndInPage = StraightInkStroke.snappedEndpoint(from: startInPage, to: pagePt)
            updateSnappedPreviewPath()
            return
        }

        if let prev = trace.last, hypot(pagePt.x - prev.x, pagePt.y - prev.y) >= 2 {
            trace.append(pagePt)
        }

        // 允许 Apple Pencil 握持时的自然生理微颤；开启减少滞后时放宽容差，
        // 避免抖动不断重置停顿计时，从而更快触发对齐/降延迟。
        let jitterTolerance: CGFloat = reduceLagEnabled ? 8.5 : 6.5
        if hypot(pagePt.x - holdAnchorInPage.x, pagePt.y - holdAnchorInPage.y) >= jitterTolerance {
            holdAnchorInPage = pagePt
            lastMotion = touch.timestamp
            lastWindowPoint = windowPt
            if holdStraightenEnabled {
                scheduleHoldTimer()
            }
        }
    }

    private func scheduleHoldTimer() {
        cancelHoldTimer()
        let item = DispatchWorkItem { [weak self] in
            self?.triggerHoldSnapIfEligible()
        }
        holdWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.holdDuration, execute: item)
    }

    private func cancelHoldTimer() {
        holdWorkItem?.cancel()
        holdWorkItem = nil
    }

    private func triggerHoldSnapIfEligible() {
        guard activeTouch != nil, !hasSnappedLine, holdStraightenEnabled else { return }
        guard StraightInkStroke.isLinearCandidate(trace) else { return }
        hasSnappedLine = true
        snappedEndInPage = StraightInkStroke.snappedEndpoint(from: startInPage, to: currentInPage)
        haptic.impactOccurred()

        if let page = view?.superview {
            view?.alpha = 0.28
            snappedPreview.fillColor = nil
            snappedPreview.strokeColor = previewInkColor.cgColor
            snappedPreview.lineWidth = max(1.5, previewLineWidth)
            snappedPreview.lineCap = .round
            updateSnappedPreviewPath()
            page.layer.addSublayer(snappedPreview)
        }
    }

    private func updateSnappedPreviewPath() {
        let path = UIBezierPath()
        path.move(to: startInPage)
        path.addLine(to: snappedEndInPage)
        snappedPreview.path = path.cgPath
    }

    private func restorePreviewLayers() {
        snappedPreview.removeFromSuperlayer()
        if let view, view.alpha < 1 {
            view.alpha = 1
        }
    }

    private func finish(straightLine: (start: CGPoint, end: CGPoint)?, held: Bool) {
        restorePreviewLayers()
        activeTouch = nil
        hasSnappedLine = false
        if onLassoTrace == nil {
            onLift?(straightLine, held)
        }
        state = .failed
    }
}
