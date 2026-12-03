import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Observes ink pauses and lasso paths without replacing PencilKit's own gestures.
final class CanvasTouchObserver: UIGestureRecognizer {
    var onContact: (() -> Void)?
    var onLift: ((Bool) -> Void)?
    var onLassoTrace: (([CGPoint]) -> Void)?
    private var activeTouch: UITouch?
    private var lastPoint: CGPoint = .zero
    private var lastMotion: TimeInterval = 0
    private var trace: [CGPoint] = []

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }

    override func reset() {
        super.reset()
        activeTouch = nil
        trace.removeAll(keepingCapacity: true)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard activeTouch == nil, touches.count == 1, let touch = touches.first else {
            finish(held: false)
            return
        }
        activeTouch = touch
        lastPoint = touch.location(in: view?.window)
        lastMotion = touch.timestamp
        if onLassoTrace != nil { trace = [touch.location(in: view?.superview)] }
        else { onContact?() }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if let touch = activeTouch, touches.contains(touch) { trackMotion(of: touch) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = activeTouch, touches.contains(touch) else { return }
        trackMotion(of: touch)
        onLassoTrace?(trace)
        finish(held: touch.timestamp - lastMotion >= 0.5)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        finish(held: false)
    }

    private func trackMotion(of touch: UITouch) {
        let point = touch.location(in: view?.window)
        if hypot(point.x - lastPoint.x, point.y - lastPoint.y) >= 3 {
            lastMotion = touch.timestamp
            lastPoint = point
            if onLassoTrace != nil { trace.append(touch.location(in: view?.superview)) }
        }
    }

    private func finish(held: Bool) {
        activeTouch = nil
        if onLassoTrace == nil { onLift?(held) }
        state = .failed
    }
}
