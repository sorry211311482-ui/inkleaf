import SwiftUI

enum PageElement: Codable, Hashable, Identifiable {
    case shape(ShapeElement)
    case text(TextElement)
    case image(ImageElement)
    case tape(TapeElement)

    var id: UUID {
        switch self {
        case .shape(let shape): return shape.id
        case .text(let text): return text.id
        case .image(let image): return image.id
        case .tape(let tape): return tape.id
        }
    }
}

struct TapeElement: Codable, Hashable, Identifiable {
    var id = UUID()
    var start: CGPoint
    var end: CGPoint
    var thickness: CGFloat
    var color: ElementColor
    var isRevealed = false

    var length: CGFloat { hypot(end.x - start.x, end.y - start.y) }
    var center: CGPoint { CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2) }
    var angle: Angle { .radians(atan2(end.y - start.y, end.x - start.x)) }
    var bounds: CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y))
            .insetBy(dx: -thickness / 2, dy: -thickness / 2)
    }
}

struct TextElement: Codable, Hashable, Identifiable {
    static let fontSize: CGFloat = 18

    var id = UUID()
    var origin: CGPoint
    var width: CGFloat
    var text: String = ""
    var richText: Data?
    var color: ElementColor
}

struct ElementColor: Codable, Hashable {
    private let red: Float
    private let green: Float
    private let blue: Float
    private let opacity: Float

    init(_ color: Color.Resolved) {
        red = color.linearRed
        green = color.linearGreen
        blue = color.linearBlue
        opacity = color.opacity
    }

    var color: Color {
        Color(.sRGBLinear, red: Double(red), green: Double(green), blue: Double(blue), opacity: Double(opacity))
    }
}

enum ShapeKind: String, Codable, CaseIterable, Identifiable {
    case line, rectangle, ellipse, triangle, arrow

    var id: String { rawValue }

    var title: String {
        switch self {
        case .line: return "直线"
        case .rectangle: return "矩形"
        case .ellipse: return "椭圆"
        case .triangle: return "三角形"
        case .arrow: return "箭头"
        }
    }

    var systemImage: String {
        switch self {
        case .line: return "line.diagonal"
        case .rectangle: return "rectangle"
        case .ellipse: return "oval"
        case .triangle: return "triangle"
        case .arrow: return "arrow.up.right"
        }
    }

    var isClosed: Bool { self != .line && self != .arrow }

    func path(from start: CGPoint, to end: CGPoint) -> Path {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let rect = CGRect(x: start.x, y: start.y, width: dx, height: dy).standardized
        return Path { path in
            switch self {
            case .line, .arrow:
                path.move(to: start)
                path.addLine(to: end)
                if self == .arrow {
                    let direction = atan2(dy, dx)
                    let size = min(24, hypot(dx, dy) * 0.35)
                    for angle in [direction - .pi / 6, direction + .pi / 6] {
                        path.move(to: end)
                        path.addLine(to: CGPoint(x: end.x - size * cos(angle), y: end.y - size * sin(angle)))
                    }
                }
            case .rectangle:
                path.addRect(rect)
            case .ellipse:
                path.addEllipse(in: rect)
            case .triangle:
                path.move(to: CGPoint(x: rect.midX, y: rect.minY))
                path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                path.closeSubpath()
            }
        }
    }
}

struct ShapeElement: Codable, Hashable, Identifiable {
    var id = UUID()
    let kind: ShapeKind
    var start: CGPoint
    var end: CGPoint
    var stroke: ElementColor
    var lineWidth: CGFloat
    var fill: ElementColor?

    mutating func applyAutoFill(_ enabled: Bool) {
        if enabled && kind.isClosed {
            fill = ElementColor(stroke.color.opacity(0.18).resolve(in: EnvironmentValues()))
        }
    }

    var rotation: CGFloat?

    var path: Path {
        guard let rotation, rotation != 0 else { return kind.path(from: start, to: end) }
        let axes = CGAffineTransform(translationX: start.x, y: start.y).rotated(by: rotation)
        return kind.path(from: .zero, to: end.applying(axes.inverted())).applying(axes)
    }
}
