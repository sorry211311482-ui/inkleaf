import PencilKit
import SwiftUI

enum ShapeFitter {
    static func fit(_ stroke: PKStroke, lineWidth: CGFloat) -> ShapeElement? {
        guard stroke.path.count >= 3 else { return nil }
        let points = stroke.path.interpolatedPoints(by: .distance(2)).map { $0.location.applying(stroke.transform) }
        let color = Color(uiColor: stroke.ink.color).resolve(in: EnvironmentValues())
        return fit(points, stroke: ElementColor(color), lineWidth: lineWidth)
    }

    static func fit(_ points: [CGPoint], stroke: ElementColor, lineWidth: CGFloat) -> ShapeElement? {
        guard let first = points.first, let last = points.last, points.count >= 2 else { return nil }
        let bounds = points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
        let diagonal = hypot(bounds.width, bounds.height)
        guard diagonal >= 22 else { return nil }

        let chord = hypot(last.x - first.x, last.y - first.y)
        let travel = zip(points, points.dropFirst()).reduce(CGFloat.zero) {
            $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)
        }
        let kind: ShapeKind
        let start: CGPoint
        let end: CGPoint
        if chord >= travel * 0.9 && points.allSatisfy({ distanceSquared($0, to: first, last) <= pow(chord * 0.08, 2) }) {
            kind = .line
            start = first
            end = last
        } else {
            guard chord <= diagonal * 0.22, min(bounds.width, bounds.height) >= 18,
                  let closed = closedKind(points, bounds: bounds) else { return nil }
            kind = closed
            start = bounds.origin
            end = CGPoint(x: bounds.maxX, y: bounds.maxY)
        }
        return ShapeElement(kind: kind, start: start, end: end, stroke: stroke, lineWidth: lineWidth)
    }

    private static func closedKind(_ points: [CGPoint], bounds: CGRect) -> ShapeKind? {
        let stride = max(1, points.count / 72)
        let normalized = points.enumerated().compactMap { index, point in
            index % stride == 0 ? CGPoint(x: 2 * (point.x - bounds.midX) / bounds.width,
                                          y: 2 * (point.y - bounds.midY) / bounds.height) : nil
        }
        guard let first = normalized.first else { return nil }
        let trace = normalized + [first]
        let rectangle = [CGPoint(x: -1, y: -1), CGPoint(x: 1, y: -1), CGPoint(x: 1, y: 1),
                         CGPoint(x: -1, y: 1), CGPoint(x: -1, y: -1)]
        let triangle = [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 1), CGPoint(x: -1, y: 1), CGPoint(x: 0, y: -1)]
        let ellipse = (0...48).map { index -> CGPoint in
            let angle = CGFloat(index) * .pi / 24
            return CGPoint(x: cos(angle), y: sin(angle))
        }
        let outlines: [(ShapeKind, [CGPoint])] = [(.rectangle, rectangle), (.triangle, triangle), (.ellipse, ellipse)]
        let matches = outlines.map { kind, outline in
            (kind, (averageError(trace, to: outline) + averageError(samples(of: outline), to: trace)) / 2)
        }.sorted { $0.1 < $1.1 }
        guard let best = matches.first, best.1 < 0.04, best.1 + 0.004 < matches[1].1 else { return nil }
        return best.0
    }

    private static func samples(of outline: [CGPoint]) -> [CGPoint] {
        zip(outline, outline.dropFirst()).flatMap { start, end in
            let count = max(1, Int(ceil(hypot(end.x - start.x, end.y - start.y) * 8)))
            return (0..<count).map { step in
                let fraction = CGFloat(step) / CGFloat(count)
                return CGPoint(x: start.x + fraction * (end.x - start.x), y: start.y + fraction * (end.y - start.y))
            }
        }
    }

    private static func averageError(_ points: [CGPoint], to outline: [CGPoint]) -> CGFloat {
        let segments = Array(zip(outline, outline.dropFirst()))
        return points.reduce(CGFloat.zero) { total, point in
            total + (segments.map { distanceSquared(point, to: $0.0, $0.1) }.min() ?? 0)
        } / CGFloat(points.count)
    }

    private static func distanceSquared(_ point: CGPoint, to start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        let fraction = lengthSquared == 0 ? 0 : min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        let x = point.x - start.x - fraction * dx
        let y = point.y - start.y - fraction * dy
        return x * x + y * y
    }
}
