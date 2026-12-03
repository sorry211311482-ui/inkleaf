import SwiftUI

/// 用 Core Graphics 绘制纸张模板，作为画布下方的背景层（矢量，放大不糊）。
struct PaperBackground: View {
    let template: PaperTemplate

    /// 页面宽度对应的逻辑单位。所有模板按这个宽度设计，缩放由上层负责。
    private let spacing: CGFloat = 28

    var body: some View {
        Canvas { context, size in
            switch template {
            case .blank:
                break
            case .lined:
                drawLines(context: context, size: size, spacing: spacing)
            case .grid:
                drawGrid(context: context, size: size, spacing: spacing)
            case .dotted:
                drawDots(context: context, size: size, spacing: spacing)
            case .cornell:
                drawCornell(context: context, size: size)
            }
        }
    }

    private var lineColor: Color {
        .black.opacity(0.16)
    }

    private func drawLines(context: GraphicsContext, size: CGSize, spacing: CGFloat) {
        var y = spacing
        while y < size.height {
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y))
            path.addLine(to: CGPoint(x: size.width, y: y))
            context.stroke(path, with: .color(lineColor), lineWidth: 0.8)
            y += spacing
        }
    }

    private func drawGrid(context: GraphicsContext, size: CGSize, spacing: CGFloat) {
        drawLines(context: context, size: size, spacing: spacing)
        var x = spacing
        while x < size.width {
            var path = Path()
            path.move(to: CGPoint(x: x, y: 0))
            path.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(path, with: .color(lineColor), lineWidth: 0.8)
            x += spacing
        }
    }

    private func drawDots(context: GraphicsContext, size: CGSize, spacing: CGFloat) {
        let radius: CGFloat = 1.1
        var y = spacing
        while y < size.height {
            var x = spacing
            while x < size.width {
                context.fill(
                    Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)),
                    with: .color(.black.opacity(0.28))
                )
                x += spacing
            }
            y += spacing
        }
    }

    private func drawCornell(context: GraphicsContext, size: CGSize) {
        drawLines(context: context, size: size, spacing: spacing)

        let strong = Color.black.opacity(0.35)
        let margin: CGFloat = 96
        let summaryTop = size.height * 0.78

        var vertical = Path()
        vertical.move(to: CGPoint(x: margin, y: 0))
        vertical.addLine(to: CGPoint(x: margin, y: summaryTop))
        context.stroke(vertical, with: .color(strong), lineWidth: 1.4)

        var horizontal = Path()
        horizontal.move(to: CGPoint(x: 0, y: summaryTop))
        horizontal.addLine(to: CGPoint(x: size.width, y: summaryTop))
        context.stroke(horizontal, with: .color(strong), lineWidth: 1.4)
    }
}

#Preview {
    VStack(spacing: 12) {
        PaperBackground(template: .lined).frame(width: 200, height: 260)
        PaperBackground(template: .grid).frame(width: 200, height: 260)
        PaperBackground(template: .dotted).frame(width: 200, height: 260)
        PaperBackground(template: .cornell).frame(width: 200, height: 260)
    }
}
