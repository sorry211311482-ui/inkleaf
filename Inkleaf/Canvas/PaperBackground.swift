import SwiftUI
import UIKit

extension PaperColor {
    var surface: Color {
        switch self {
        case .white: return .white
        case .cream: return Color(red: 0.98, green: 0.94, blue: 0.85)
        case .dark: return Color(red: 0.12, green: 0.13, blue: 0.16)
        }
    }
}

/// 逐块绘制纸张纹理，让长卷可以增长而无需为整页分配位图。
struct PaperBackground: UIViewRepresentable {
    let template: PaperTemplate
    var color: PaperColor = .white

    func makeUIView(context: Context) -> SurfaceView {
        let surface = SurfaceView()
        surface.isUserInteractionEnabled = false
        surface.isOpaque = false
        surface.backgroundColor = .clear
        return surface
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.template = template
        view.paperColor = color
        view.updateTiles()
    }

    final class SurfaceView: UIView {
        override class var layerClass: AnyClass { PaperTiles.self }
        var template: PaperTemplate = .blank
        var paperColor: PaperColor = .white

        override init(frame: CGRect) {
            super.init(frame: frame)
            if let tiles = layer as? PaperTiles {
                tiles.isOpaque = false
                tiles.tileSize = CGSize(width: 512, height: 512)
                tiles.levelsOfDetail = 1
                tiles.levelsOfDetailBias = 2
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateTiles()
        }

        func updateTiles() {
            guard let tiles = layer as? PaperTiles else { return }
            let scale = max(1, traitCollection.displayScale)
            if scale != tiles.contentsScale { tiles.contentsScale = scale }
            tiles.update(template: template, color: paperColor, size: bounds.size)
        }
    }

    private final class PaperTiles: CATiledLayer {
        private struct Style: Equatable {
            var template: PaperTemplate = .blank
            var color: PaperColor = .white
            var size: CGSize = .zero

            func ink(opacity: CGFloat) -> CGColor {
                CGColor(gray: color == .dark ? 1 : 0, alpha: opacity)
            }
        }

        private let lock = NSLock()
        private var paperStyle = Style()
        private let spacing: CGFloat = 28

        override class func fadeDuration() -> CFTimeInterval { 0 }

        func update(template: PaperTemplate, color: PaperColor, size: CGSize) {
            let next = Style(template: template, color: color, size: size)
            let changed = lock.withLock {
                guard paperStyle != next else { return false }
                paperStyle = next
                return true
            }
            if changed { setNeedsDisplay() }
        }

        override func draw(in context: CGContext) {
            let style = lock.withLock { paperStyle }
            let page = CGRect(origin: .zero, size: style.size)
            let rect = context.boundingBoxOfClipPath.insetBy(dx: -2, dy: -2).intersection(page)
            guard !rect.isEmpty, style.template != .blank else { return }

            let rows = marks(rect.minY, rect.maxY)
            let columns = marks(rect.minX, rect.maxX)
            if style.template == .dotted {
                context.setFillColor(style.ink(opacity: 0.28))
                for y in rows {
                    for x in columns {
                        context.fillEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                    }
                }
                return
            }

            context.setStrokeColor(style.ink(opacity: 0.16))
            context.setLineWidth(0.8)
            for y in rows {
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            if style.template == .grid {
                for x in columns {
                    context.move(to: CGPoint(x: x, y: rect.minY))
                    context.addLine(to: CGPoint(x: x, y: rect.maxY))
                }
            }
            context.strokePath()

            if style.template == .cornell {
                let summaryTop = style.size.height * 0.78
                context.setStrokeColor(style.ink(opacity: 0.35))
                context.setLineWidth(1.4)
                context.move(to: CGPoint(x: 96, y: 0))
                context.addLine(to: CGPoint(x: 96, y: summaryTop))
                context.move(to: CGPoint(x: 0, y: summaryTop))
                context.addLine(to: CGPoint(x: style.size.width, y: summaryTop))
                context.strokePath()
            }
        }

        private func marks(_ minimum: CGFloat, _ maximum: CGFloat) -> StrideTo<CGFloat> {
            stride(from: max(spacing, ceil(minimum / spacing) * spacing), to: maximum, by: spacing)
        }
    }
}

#Preview {
    VStack(spacing: 12) {
        PaperBackground(template: .lined).frame(width: 200, height: 260)
        PaperBackground(template: .grid).frame(width: 200, height: 260)
        PaperBackground(template: .cornell).frame(width: 200, height: 260)
    }
}
