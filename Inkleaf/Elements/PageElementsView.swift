import SwiftUI

struct PageElementsView: View {
    let elements: [PageElement]
    let imageURL: (UUID) -> URL
    var selectedIDs: Set<UUID> = []
    var hiddenTextID: UUID?
    var imagePreview: ImageElement?
    var showsTape = true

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
                case .tape(let tape):
                    if showsTape {
                        TapeStripView(tape: tape)
                            .rotationEffect(tape.angle)
                            .position(tape.center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

/// Draw tapes above both PDF/typed text and PencilKit. Only each strip is hit-testable.
struct TapeElementsView: View {
    let elements: [PageElement]
    let isInteractive: Bool
    let onToggle: (TapeElement) -> Void
    let onDelete: ((UUID) -> Void)?

    var body: some View {
        ForEach(elements) { element in
            if case .tape(let tape) = element {
                Group {
                    if isInteractive {
                        if let onDelete {
                            tapeButton(tape)
                                .contextMenu {
                                    Button("删除遮挡胶带", systemImage: "trash", role: .destructive) {
                                        onDelete(tape.id)
                                    }
                                    .accessibilityIdentifier("editor.tape.delete")
                                }
                        } else {
                            tapeButton(tape)
                        }
                    } else {
                        TapeStripView(tape: tape).allowsHitTesting(false)
                    }
                }
                .rotationEffect(tape.angle)
                .position(tape.center)
            }
        }
    }

    private func tapeButton(_ tape: TapeElement) -> some View {
        Button { onToggle(tape) } label: {
            TapeStripView(tape: tape).contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("遮挡胶带")
        .accessibilityValue(tape.isRevealed ? "已揭开" : "已遮挡")
        .accessibilityHint(tape.isRevealed ? "轻点恢复遮挡" : "轻点揭开")
        .accessibilityIdentifier("editor.tape.strip.\(tape.id.uuidString)")
    }
}

struct ShapeDrawingSurface: View {
    let kind: ShapeKind
    let isAutoShape: Bool
    let elements: [PageElement]
    let pen: PenSettings
    let onUpdate: (ShapeElement) -> Void
    let onCreate: (ShapeElement) -> Void

    @Environment(\.self) private var environment
    @State private var selectedID: UUID?
    @State private var points: [CGPoint] = []
    @GestureState private var tracking = false

    private enum Edit { case start, end, move }

    private var shapes: [ShapeElement] {
        elements.compactMap { if case .shape(let shape) = $0 { return shape }; return nil }
    }

    private func hit(_ point: CGPoint, shape: ShapeElement) -> Bool {
        (shape.kind.isClosed && shape.path.contains(point))
            || shape.path.strokedPath(StrokeStyle(lineWidth: max(20, shape.lineWidth))).contains(point)
    }

    private func edit(at point: CGPoint, shape: ShapeElement) -> Edit? {
        if hypot(point.x - shape.start.x, point.y - shape.start.y) <= 18 { return .start }
        if hypot(point.x - shape.end.x, point.y - shape.end.y) <= 18 { return .end }
        return hit(point, shape: shape) ? .move : nil
    }

    private func adjusted(_ shape: ShapeElement, from start: CGPoint, to end: CGPoint) -> ShapeElement? {
        guard let edit = edit(at: start, shape: shape) else { return nil }
        let offset = CGAffineTransform(translationX: end.x - start.x, y: end.y - start.y)
        var adjusted = shape
        if edit != .end { adjusted.start = shape.start.applying(offset) }
        if edit != .start { adjusted.end = shape.end.applying(offset) }
        return adjusted
    }

    var body: some View {
        let selected = shapes.first { $0.id == selectedID }
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.clear
                if let start = points.first, let last = points.last {
                    if let selected, let preview = adjusted(selected, from: start, to: last) {
                        preview.path.stroke(.blue, lineWidth: 2)
                    } else if isAutoShape {
                        smoothTrace.stroke(pen.color, style: StrokeStyle(lineWidth: pen.width, lineCap: .round, lineJoin: .round))
                    } else {
                        kind.path(from: start, to: last).stroke(pen.color, lineWidth: pen.width)
                    }
                }
                if let selected {
                    let shown = points.first.flatMap { start in points.last.flatMap { adjusted(selected, from: start, to: $0) } } ?? selected
                    handle(shown.start, name: "start")
                    handle(shown.end, name: "end")
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, tracking, _ in tracking = true }
                .onChanged { value in
                    if points.isEmpty { points = [value.startLocation] }
                    points.append(clamp(value.location, in: geometry.size))
                }
                .onEnded { value in
                    defer { points.removeAll(keepingCapacity: true) }
                    let start = value.startLocation
                    let end = clamp(value.location, in: geometry.size)
                    let trace = points + [end]
                    guard trace.contains(where: { hypot($0.x - start.x, $0.y - start.y) >= 4 }) else {
                        selectedID = shapes.last(where: { hit(start, shape: $0) })?.id
                        return
                    }
                    if let selected, let updated = adjusted(selected, from: start, to: end) {
                        if selected != updated { onUpdate(updated) }
                        return
                    }
                    selectedID = nil
                    let color = ElementColor(pen.color.resolve(in: environment))
                    var result: ShapeElement?
                    if isAutoShape {
                        result = ShapeFitter.fit(trace, stroke: color, lineWidth: pen.width)
                    } else if !kind.isClosed || (abs(end.x - start.x) >= 3 && abs(end.y - start.y) >= 3) {
                        result = ShapeElement(kind: kind, start: start, end: end, stroke: color, lineWidth: pen.width)
                    }
                    if let result { onCreate(result) }
                })
            .onChange(of: tracking) { if !tracking { points.removeAll(keepingCapacity: true) } }
        }
    }

    private var smoothTrace: Path {
        Path { path in
            guard var previous = points.first else { return }
            path.move(to: previous)
            for next in points.dropFirst() {
                path.addQuadCurve(to: CGPoint(x: (previous.x + next.x) / 2, y: (previous.y + next.y) / 2),
                                  control: previous)
                previous = next
            }
            path.addLine(to: previous)
        }
    }

    private func handle(_ point: CGPoint, name: String) -> some View {
        Circle().fill(.white).overlay(Circle().stroke(.blue, lineWidth: 2))
            .frame(width: 14, height: 14)
            .accessibilityElement()
            .accessibilityLabel(name == "start" ? "起点" : "终点")
            .accessibilityIdentifier("editor.shape.handle." + name)
            .position(point)
    }

    private func clamp(_ point: CGPoint, in size: CGSize) -> CGPoint {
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
