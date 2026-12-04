import SwiftUI

struct PageElementsView: View {
    let elements: [PageElement]
    let imageURL: (UUID) -> URL
    var selectedIDs: Set<UUID> = []
    var hiddenTextID: UUID?
    var imagePreview: ImageElement?

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(elements) { element in
                switch element {
                case .shape(let shape):
                    ShapePathView(path: shape.path, color: shape.stroke.color, lineWidth: shape.lineWidth,
                                  fill: shape.fill?.color)
                    if selectedIDs.contains(shape.id) {
                        let bounds = shape.path.boundingRect.insetBy(dx: -6, dy: -6)
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                            .frame(width: bounds.width, height: bounds.height)
                            .position(x: bounds.midX, y: bounds.midY)
                    }
                case .text(let box):
                    if box.id != hiddenTextID {
                        TextBoxLabel(box: box)
                            .offset(x: box.origin.x, y: box.origin.y)
                            .accessibilityIdentifier("page.text.\(box.id.uuidString)")
                    }
                case .image(let image):
                    let displayed = (imagePreview?.id == image.id ? imagePreview : nil) ?? image
                    PageImageView(image: displayed, assetURL: imageURL(image.assetID))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct ShapeDrawingSurface: View {
    let kind: ShapeKind
    let pen: PenSettings
    let onCreate: (ShapeElement) -> Void

    @Environment(\.self) private var environment
    @GestureState private var drag: DragGesture.Value?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let drag {
                    ShapePathView(path: kind.path(from: drag.startLocation, to: point(drag.location, in: geometry.size)),
                                  color: pen.color, lineWidth: pen.width)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3)
                .updating($drag) { value, state, _ in state = value }
                .onEnded { value in
                    let start = value.startLocation
                    let end = point(value.location, in: geometry.size)
                    let dx = end.x - start.x
                    let dy = end.y - start.y
                    guard hypot(dx, dy) >= 3, !kind.isClosed || (abs(dx) >= 3 && abs(dy) >= 3) else { return }
                    onCreate(ShapeElement(kind: kind, start: start, end: end,
                                          stroke: ElementColor(pen.color.resolve(in: environment)), lineWidth: pen.width))
                })
        }
    }

    private func point(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(max(0, point.x), size.width), y: min(max(0, point.y), size.height))
    }
}

private struct ShapePathView: View {
    let path: Path
    let color: Color
    let lineWidth: CGFloat
    var fill: Color? = nil

    var body: some View {
        let bounds = path.boundingRect.insetBy(dx: -lineWidth, dy: -lineWidth)
        let localPath = path.applying(CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
        ZStack {
            if let fill { localPath.fill(fill) }
            localPath.stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
        }
        .frame(width: bounds.width, height: bounds.height)
        .position(x: bounds.midX, y: bounds.midY)
        .allowsHitTesting(false)
    }
}
