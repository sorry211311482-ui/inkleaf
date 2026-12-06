import PencilKit
import SwiftUI

struct PageLassoSelection: Equatable {
    let pageID: UUID
    let elements: [PageElement]
    let strokes: IndexSet
    let drawing: PKDrawing

    var bounds: CGRect {
        let elementBounds = elements.reduce(CGRect.null) { $0.union($1.lassoBounds) }
        let ink = drawing.strokes
        return strokes.reduce(elementBounds) { $0.union(ink[$1].renderBounds) }.insetBy(dx: -8, dy: -8)
    }
}

extension PageElement {
    func isEnclosed(in loop: Path) -> Bool {
        switch self {
        case .shape:
            let bounds = lassoBounds
            return loop.contains(CGPoint(x: bounds.midX, y: bounds.midY))
        case .text:
            let bounds = lassoBounds
            return ImageCorner.allCases.allSatisfy { loop.contains($0.point(in: bounds)) }
        case .image(let image):
            return ImageCorner.allCases.allSatisfy { loop.contains($0.position(in: image)) }
        case .tape(let tape):
            return loop.contains(tape.start) && loop.contains(tape.end)
        }
    }

    var lassoBounds: CGRect {
        switch self {
        case .shape(let shape):
            return shape.path.boundingRect
        case .text(let box):
            return CGRect(origin: box.origin, size: CGSize(width: box.width, height: box.displayHeight))
        case .image(let image):
            let centered = CGRect(x: -image.frame.width / 2, y: -image.frame.height / 2,
                                  width: image.frame.width, height: image.frame.height)
            return centered.applying(CGAffineTransform(rotationAngle: image.angle))
                .offsetBy(dx: image.center.x, dy: image.center.y)
        case .tape(let tape):
            return tape.bounds
        }
    }

    func translated(by distance: CGSize) -> PageElement {
        let transform = CGAffineTransform(translationX: distance.width, y: distance.height)
        switch self {
        case .shape(let shape):
            return .shape(ShapeElement(id: shape.id, kind: shape.kind, start: shape.start.applying(transform),
                                       end: shape.end.applying(transform), stroke: shape.stroke,
                                       lineWidth: shape.lineWidth, fill: shape.fill))
        case .text(var box):
            box.origin = box.origin.applying(transform)
            return .text(box)
        case .image(var image):
            image.frame = image.frame.offsetBy(dx: distance.width, dy: distance.height)
            return .image(image)
        case .tape(var tape):
            tape.start = tape.start.applying(transform)
            tape.end = tape.end.applying(transform)
            return .tape(tape)
        }
    }
}

struct PageLassoMoveSurface: View {
    let selection: PageLassoSelection
    let onMove: (CGSize) -> Void
    let onDeselect: () -> Void
    @GestureState private var translation: CGSize = .zero

    var body: some View {
        let box = selection.bounds
        RoundedRectangle(cornerRadius: 4)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            .frame(width: box.width, height: box.height)
            .contentShape(Rectangle())
            .accessibilityLabel("套索选区")
            .accessibilityIdentifier("editor.lasso.mixedSelection")
            .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named(selection.pageID))
                .updating($translation) { drag, state, _ in state = drag.translation }
                .onEnded { onMove($0.translation) })
            .simultaneousGesture(TapGesture().onEnded { onDeselect() })
            .position(x: box.midX + translation.width, y: box.midY + translation.height)
    }
}
