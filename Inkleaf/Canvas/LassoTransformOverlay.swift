import PencilKit
import UIKit

/// 自由圈选与变形手柄。拖动时只预览选框，松手提交一次变换。
final class LassoTransformOverlay: UIView, UIGestureRecognizerDelegate {
    var onTransform: ((IndexSet, CGAffineTransform) -> Void)?
    var onRecolor: ((IndexSet, UIColor) -> Void)?

    private enum Handle {
        case scale, rotate

        var label: String {
            switch self {
            case .scale: return "等比缩放选区"
            case .rotate: return "旋转选区"
            }
        }

        var identifier: String {
            switch self {
            case .scale: return "lasso.transform.scale"
            case .rotate: return "lasso.transform.rotate"
            }
        }
    }

    private struct Drag {
        let handle: Handle
        let start: CGPoint
        let anchor: CGPoint
        let center: CGPoint

        func transform(at point: CGPoint) -> CGAffineTransform {
            let startVector = CGVector(dx: anchor.x - center.x, dy: anchor.y - center.y)
            let vector = CGVector(dx: startVector.dx + point.x - start.x, dy: startVector.dy + point.y - start.y)
            let centered = CGAffineTransform(translationX: -center.x, y: -center.y)
            let adjustment: CGAffineTransform
            switch handle {
            case .scale:
                let projection = vector.dx * startVector.dx + vector.dy * startVector.dy
                let squaredLength = startVector.dx * startVector.dx + startVector.dy * startVector.dy
                let ratio = min(max(projection / squaredLength, 0.1), 10)
                adjustment = CGAffineTransform(scaleX: ratio, y: ratio)
            case .rotate:
                let angle = atan2(vector.dy, vector.dx) - atan2(startVector.dy, startVector.dx)
                adjustment = CGAffineTransform(rotationAngle: angle)
            }
            let restoreCenter = CGAffineTransform(translationX: center.x, y: center.y)
            return centered.concatenating(adjustment).concatenating(restoreCenter)
        }
    }

    private static let handleRadius: CGFloat = 10
    private static let handleTarget: CGFloat = 23
    private let colorButton = UIButton(type: .system)
    private var drawing = PKDrawing()
    private var selection = IndexSet()
    private var selectionBounds: CGRect?
    private var trace: [CGPoint] = []
    private var drag: Drag?
    private var preview = CGAffineTransform.identity

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw

        let pointer = UILongPressGestureRecognizer(target: self, action: #selector(trackPointer(_:)))
        pointer.minimumPressDuration = 0
        pointer.delegate = self
        addGestureRecognizer(pointer)

        var configuration = UIButton.Configuration.bordered()
        configuration.title = "颜色"
        configuration.baseBackgroundColor = .systemBackground
        colorButton.configuration = configuration
        colorButton.accessibilityIdentifier = "lasso.color"
        colorButton.showsMenuAsPrimaryAction = true
        colorButton.menu = UIMenu(title: "颜色", children: InkPalette.presets.map { preset in
            let color = UIColor(preset.color)
            let image = UIImage(systemName: "circle.fill")?.withTintColor(color, renderingMode: .alwaysOriginal)
            return UIAction(title: preset.name, image: image) { [weak self] _ in
                guard let self, !self.selection.isEmpty else { return }
                self.onRecolor?(self.selection, color)
            }
        })
        colorButton.isHidden = true
        addSubview(colorButton)
    }

    required init?(coder: NSCoder) { nil }

    func updateDrawing(_ drawing: PKDrawing, selectedIndices: IndexSet? = nil) {
        self.drawing = drawing
        setSelection(selectedIndices ?? selection)
    }

    func updateAfterExternalEdit(_ drawing: PKDrawing) {
        guard self.drawing != drawing else { return }
        endTracking()
        updateDrawing(drawing, selectedIndices: [])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutSelectionControls()
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setStrokeColor(UIColor.systemBlue.cgColor)
        context.setLineWidth(1.5)
        context.setLineDash(phase: 0, lengths: [4, 3])

        if trace.count > 1 {
            context.addLines(between: trace)
            context.strokePath()
        } else if let box = selectionBounds {
            let corners = [
                CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.maxX, y: box.minY),
                CGPoint(x: box.maxX, y: box.maxY), CGPoint(x: box.minX, y: box.maxY)
            ]
            context.addLines(between: corners.map { $0.applying(preview) })
            context.closePath()
            context.strokePath()
            context.setLineDash(phase: 0, lengths: [])

            let rotate = handlePosition(.rotate, box: box, transform: preview)
            context.move(to: CGPoint(x: box.midX, y: box.minY).applying(preview))
            context.addLine(to: rotate)
            context.strokePath()
            drawHandle(.rotate, at: rotate, in: context)
            drawHandle(.scale, at: handlePosition(.scale, box: box, transform: preview), in: context)
        }
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        // 编辑页的返回手势也识别横向拖动，调整手柄应先收到这次手势。
        guard let ancestor = otherGestureRecognizer.view, ancestor !== self else { return false }
        return otherGestureRecognizer is UIPanGestureRecognizer && isDescendant(of: ancestor)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.view?.isDescendant(of: colorButton) != true
    }

    @objc private func trackPointer(_ pointer: UILongPressGestureRecognizer) {
        let point = pointer.location(in: self)
        switch pointer.state {
        case .began: beginTracking(at: point)
        case .changed: continueTracking(at: point)
        case .ended: finishTracking(at: point)
        case .cancelled, .failed: endTracking()
        default: break
        }
    }

    private func beginTracking(at point: CGPoint) {
        if let box = selectionBounds, let handle = handle(at: point, box: box) {
            drag = Drag(handle: handle, start: point, anchor: handleAnchor(handle, box: box),
                        center: CGPoint(x: box.midX, y: box.midY))
        } else {
            setSelection([])
            trace = [point]
        }
    }

    private func continueTracking(at point: CGPoint) {
        if let drag {
            preview = drag.transform(at: point)
        } else if !trace.isEmpty {
            trace.append(point)
        }
        setNeedsDisplay()
    }

    private func finishTracking(at point: CGPoint) {
        if let drag {
            let transform = drag.transform(at: point)
            endTracking()
            if hypot(point.x - drag.start.x, point.y - drag.start.y) >= 2 {
                onTransform?(selection, transform)
            }
        } else if !trace.isEmpty {
            trace.append(point)
            let indices = enclosedStrokes()
            endTracking()
            setSelection(indices)
        }
    }

    private func enclosedStrokes() -> IndexSet {
        guard trace.count >= 3 else { return [] }
        let loop = CGMutablePath()
        loop.addLines(between: trace)
        loop.closeSubpath()
        return drawing.strokeIndices(inside: loop)
    }

    private func setSelection(_ indices: IndexSet) {
        let strokes = drawing.strokes
        selection = indices.intersection(IndexSet(integersIn: strokes.indices))
        let inkBounds = selection.reduce(CGRect.null) { $0.union(strokes[$1].renderBounds) }
        selectionBounds = inkBounds.isNull ? nil : inkBounds.insetBy(dx: -8, dy: -8)
        layoutSelectionControls()
        setNeedsDisplay()
    }

    private func endTracking() {
        trace.removeAll(keepingCapacity: true)
        drag = nil
        preview = .identity
        setNeedsDisplay()
    }

    private func handle(at point: CGPoint, box: CGRect) -> Handle? {
        let candidates: [Handle] = [.rotate, .scale]
        return candidates.min(by: { distance($0) < distance($1) }).flatMap {
            distance($0) <= Self.handleTarget ? $0 : nil
        }

        func distance(_ handle: Handle) -> CGFloat {
            let position = handlePosition(handle, box: box)
            return hypot(point.x - position.x, point.y - position.y)
        }
    }

    private func handleAnchor(_ handle: Handle, box: CGRect) -> CGPoint {
        switch handle {
        case .scale: return CGPoint(x: box.maxX, y: box.maxY)
        case .rotate: return CGPoint(x: box.midX, y: box.minY - 26)
        }
    }

    private func handlePosition(_ handle: Handle, box: CGRect, transform: CGAffineTransform = .identity) -> CGPoint {
        let anchor = handleAnchor(handle, box: box).applying(transform)
        let inset = Self.handleRadius + 2
        return CGPoint(
            x: min(max(anchor.x, bounds.minX + inset), bounds.maxX - inset),
            y: min(max(anchor.y, bounds.minY + inset), bounds.maxY - inset)
        )
    }

    private func drawHandle(_ handle: Handle, at center: CGPoint, in context: CGContext) {
        let radius = Self.handleRadius
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
        context.setFillColor(UIColor.systemBackground.cgColor)
        context.fillEllipse(in: rect)
        context.strokeEllipse(in: rect)

        let symbol = handle == .scale ? "arrow.up.left.and.arrow.down.right" : "arrow.clockwise"
        let config = UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
        if let image = UIImage(systemName: symbol, withConfiguration: config)?.withTintColor(.systemBlue) {
            image.draw(at: CGPoint(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2))
        }
    }

    private func layoutSelectionControls() {
        colorButton.isHidden = selectionBounds == nil
        guard let box = selectionBounds else {
            accessibilityElements = nil
            return
        }
        let rotate = handlePosition(.rotate, box: box)
        let scale = handlePosition(.scale, box: box)
        let buttonSize = CGSize(width: 64, height: 44)
        let gap = Self.handleTarget + 4
        let y = min(max(rotate.y - buttonSize.height / 2, bounds.minY), max(bounds.minY, bounds.maxY - buttonSize.height))
        let scaleTarget = CGRect(x: scale.x, y: scale.y, width: 0, height: 0)
            .insetBy(dx: -Self.handleTarget, dy: -Self.handleTarget)
        let right = CGRect(origin: CGPoint(x: rotate.x + gap, y: y), size: buttonSize)
        let left = right.offsetBy(dx: -2 * gap - buttonSize.width, dy: 0)
        let below = CGRect(origin: CGPoint(x: max(bounds.minX, rotate.x - buttonSize.width / 2),
                                           y: max(rotate.y, scale.y) + gap), size: buttonSize)
        let buttonFrame = [right, left, below].first { bounds.contains($0) && !$0.intersects(scaleTarget) }
        colorButton.frame = buttonFrame ?? .zero
        colorButton.isHidden = buttonFrame == nil

        let handles: [Handle] = [.scale, .rotate]
        let handleElements = handles.map { handle in
            let element = AdjustableHandle(accessibilityContainer: self)
            element.accessibilityLabel = handle.label
            element.accessibilityIdentifier = handle.identifier
            element.accessibilityTraits = .adjustable
            let position = handlePosition(handle, box: box)
            let target = Self.handleTarget
            element.accessibilityFrameInContainerSpace = CGRect(x: position.x - target, y: position.y - target,
                                                                width: target * 2, height: target * 2)
            element.adjust = { [weak self] direction in
                self?.adjust(handle, direction: direction)
            }
            return element
        }
        accessibilityElements = handleElements as [Any] + (buttonFrame == nil ? [] : [colorButton])
    }

    private func adjust(_ handle: Handle, direction: CGFloat) {
        guard let box = selectionBounds else { return }
        let centered = CGAffineTransform(translationX: -box.midX, y: -box.midY)
        let adjustment: CGAffineTransform
        switch handle {
        case .scale:
            let ratio = direction > 0 ? 1.1 : 1 / 1.1
            adjustment = CGAffineTransform(scaleX: ratio, y: ratio)
        case .rotate:
            adjustment = CGAffineTransform(rotationAngle: direction * .pi / 12)
        }
        let restoreCenter = CGAffineTransform(translationX: box.midX, y: box.midY)
        let transform = centered.concatenating(adjustment).concatenating(restoreCenter)
        onTransform?(selection, transform)
    }

    private final class AdjustableHandle: UIAccessibilityElement {
        var adjust: ((CGFloat) -> Void)?

        override func accessibilityIncrement() { adjust?(1) }
        override func accessibilityDecrement() { adjust?(-1) }
    }
}

extension PKDrawing {
    func strokeIndices(inside loop: CGPath) -> IndexSet {
        let loopBounds = loop.boundingBox
        let ink = strokes
        return IndexSet(ink.indices.filter { index in
            let stroke = ink[index]
            guard loopBounds.intersects(stroke.renderBounds) else { return false }
            let mask = stroke.mask
            func encloses(_ point: PKStrokePoint) -> Bool {
                (mask?.contains(point.location) ?? true)
                    && loop.contains(point.location.applying(stroke.transform), using: .evenOdd)
            }
            if stroke.path.count == 1, let point = stroke.path.first {
                return encloses(point)
            }
            return stroke.path.interpolatedPoints(by: .distance(3)).contains(where: encloses)
        })
    }
}
