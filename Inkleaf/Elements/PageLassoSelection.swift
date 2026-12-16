import PencilKit
import SwiftUI

struct PageLassoSelection: Equatable {
    let pageID: UUID
    let elements: [PageElement]
    let strokes: IndexSet
    let drawing: PKDrawing

    static func enclosed(on pageID: UUID, by loop: Path, elements: [PageElement], drawing: PKDrawing,
                         settings: AppSettings) -> Self? {
        let included = elements.filter { element in
            let enabled: Bool
            switch element {
            case .text: enabled = settings.lassoFilterText
            case .image: enabled = settings.lassoFilterImages
            case .shape, .tape: enabled = settings.lassoFilterHandwriting
            }
            return enabled && element.isEnclosed(in: loop)
        }
        let ink = settings.lassoFilterHandwriting ? drawing.strokeIndices(inside: loop.cgPath) : []
        guard !included.isEmpty || !ink.isEmpty else { return nil }
        return Self(pageID: pageID, elements: included, strokes: ink, drawing: drawing)
    }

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
                || loop.contains(CGPoint(x: bounds.midX, y: bounds.midY))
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
        transformed(by: CGAffineTransform(translationX: distance.width, y: distance.height))
    }

    func transformed(by transform: CGAffineTransform) -> PageElement {
        let scale = hypot(transform.a, transform.b)
        let angle = atan2(transform.b, transform.a)
        switch self {
        case .shape(var shape):
            shape.start = shape.start.applying(transform)
            shape.end = shape.end.applying(transform)
            shape.lineWidth *= scale
            if shape.kind.isClosed && angle != 0 { shape.rotation = (shape.rotation ?? 0) + angle }
            return .shape(shape)
        case .text(var box):
            box.origin = box.origin.applying(transform)
            box.width *= scale
            if abs(scale - 1) > 0.0001 {
                box.editAttributes { text, range in
                    text.enumerateAttribute(.font, in: range) { attribute, run, _ in
                        if let font = attribute as? UIFont {
                            text.addAttribute(.font, value: font.withSize(font.pointSize * scale), range: run)
                        }
                    }
                }
            }
            return .text(box)
        case .image(var image):
            let center = image.center.applying(transform)
            let size = CGSize(width: image.frame.width * scale, height: image.frame.height * scale)
            image.frame = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                 width: size.width, height: size.height)
            if angle != 0 { image.rotation = image.angle + angle }
            return .image(image)
        case .tape(var tape):
            tape.start = tape.start.applying(transform)
            tape.end = tape.end.applying(transform)
            tape.thickness *= scale
            return .tape(tape)
        }
    }

    func recolored(_ color: ElementColor) -> PageElement {
        switch self {
        case .shape(var shape): shape.stroke = color; return .shape(shape)
        case .tape(var tape): tape.color = color; return .tape(tape)
        case .text(var box):
            box.color = color
            if box.richText != nil {
                box.editAttributes { $0.addAttribute(.foregroundColor, value: UIColor(color.color), range: $1) }
            }
            return .text(box)
        case .image: return self
        }
    }
}

private extension TextElement {
    mutating func editAttributes(_ edit: (NSMutableAttributedString, NSRange) -> Void) {
        let value = NSMutableAttributedString(attributedString: attributedText)
        let range = NSRange(location: 0, length: value.length)
        edit(value, range)
        if let data = try? value.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
            richText = data
        }
    }
}

struct LassoTransformPreview {
    let pageID: UUID
    let transform: CGAffineTransform
}

struct PageLassoMoveSurface: View {
    let selection: PageLassoSelection
    let externalPreview: GestureState<LassoTransformPreview?>
    let onTransform: (CGAffineTransform) -> Void
    let onColor: (Color) -> Void
    let onConvert: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    @State private var showsMenu = false

    private var preview: CGAffineTransform {
        guard let external = externalPreview.wrappedValue, external.pageID == selection.pageID else {
            return .identity
        }
        return external.transform
    }

    var body: some View {
        GeometryReader { geometry in
            let box = selection.bounds
            let center = CGPoint(x: box.midX, y: box.midY)
            let rotate = CGPoint(x: box.midX, y: max(18, box.minY - 24))
            let scale = CGPoint(x: box.maxX, y: box.maxY)
            ZStack(alignment: .topLeading) {
                Path(box).applying(preview)
                    .stroke(.blue, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .allowsHitTesting(false)
                Path { path in
                    path.move(to: CGPoint(x: box.midX, y: box.minY).applying(preview))
                    path.addLine(to: rotate.applying(preview))
                }.stroke(.blue).allowsHitTesting(false)
                Color.clear.frame(width: box.width, height: box.height)
                    .contentShape(Rectangle())
                    .gesture(drag { value in
                        CGAffineTransform(translationX: value.translation.width, y: value.translation.height)
                    })
                    .onTapGesture { showsMenu.toggle() }
                    .accessibilityElement()
                    .accessibilityLabel("套索选区")
                    .accessibilityIdentifier("editor.lasso.selectionBox")
                    .position(center)
                handle("scale", symbol: "arrow.up.left.and.arrow.down.right",
                       at: scale, center: center, boxSize: box.size, pageSize: geometry.size)
                handle("rotate", symbol: "arrow.clockwise",
                       at: rotate, center: center, boxSize: box.size, pageSize: geometry.size)
                if showsMenu {
                    HStack(spacing: 12) {
                        Menu("改色") {
                            ForEach(InkPalette.presets, id: \.name) { preset in
                                Button(preset.name) { showsMenu = false; onColor(preset.color) }
                            }
                        }
                        .disabled(selection.strokes.isEmpty && selection.elements.allSatisfy { if case .image = $0 { true } else { false } })
                        .accessibilityIdentifier("editor.lasso.menu.recolor")
                        Button("转文本") { showsMenu = false; onConvert() }
                            .disabled(selection.strokes.isEmpty)
                            .accessibilityIdentifier("editor.lasso.menu.toText")
                        Button("复制") { showsMenu = false; onCopy() }
                            .accessibilityIdentifier("editor.lasso.menu.copy")
                        Button("删除", role: .destructive, action: onDelete)
                            .accessibilityIdentifier("editor.lasso.menu.delete")
                    }
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .fixedSize()
                    .position(x: min(max(115, center.x), geometry.size.width - 115),
                              y: rotate.y > 52 ? rotate.y - 36 : min(geometry.size.height - 20, box.maxY + 38))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("editor.lasso.mixedSelection")
        }
    }

    private func drag(_ adjustment: @escaping (DragGesture.Value) -> CGAffineTransform) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(selection.pageID))
            .updating(externalPreview) { value, state, _ in
                state = LassoTransformPreview(pageID: selection.pageID, transform: adjustment(value))
            }
            .onEnded { showsMenu = false; onTransform(adjustment($0)) }
    }

    private func handle(_ name: String, symbol: String, at point: CGPoint, center: CGPoint,
                        boxSize: CGSize, pageSize: CGSize) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(.blue)
            .frame(width: 19, height: 19).background(.white, in: Circle())
            .overlay(Circle().stroke(.blue, lineWidth: 1.5))
            .frame(width: 36, height: 36).contentShape(Circle())
            .gesture(drag { value in
                let dx = point.x - center.x, dy = point.y - center.y
                let x = dx + value.translation.width, y = dy + value.translation.height
                var transform = CGAffineTransform(translationX: center.x, y: center.y)
                if name == "scale" {
                    let initialRadius = max(1, hypot(dx, dy))
                    let shortestSide = max(1, min(boxSize.width, boxSize.height))
                    let minFactor = min(1, 32 / shortestSide)
                    let maxFactor = max(1, min(pageSize.width / max(1, boxSize.width),
                                               pageSize.height / max(1, boxSize.height)) * 1.15)
                    let factor = min(maxFactor, max(minFactor, hypot(x, y) / initialRadius))
                    transform = transform.scaledBy(x: factor, y: factor)
                } else {
                    transform = transform.rotated(by: atan2(y, x) - atan2(dy, dx))
                }
                return transform.translatedBy(x: -center.x, y: -center.y)
            })
            .accessibilityLabel(name == "scale" ? "缩放选区" : "旋转选区")
            .accessibilityIdentifier("editor.lasso." + name + "Handle")
            .position(point.applying(preview))
    }
}
