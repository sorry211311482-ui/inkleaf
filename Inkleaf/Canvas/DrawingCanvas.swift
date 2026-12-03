import SwiftUI
import Observation
import PencilKit

// MARK: - 工具状态

/// 画笔种类。橡皮擦单独用 isEraser 表示，避免与 PKInkingTool 混淆。
enum PenKind: String, CaseIterable, Identifiable {
    case pen
    case ballpoint
    case pencil
    case marker

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pen: return "钢笔"
        case .ballpoint: return "圆珠笔"
        case .pencil: return "铅笔"
        case .marker: return "荧光笔"
        }
    }

    var systemImage: String {
        switch self {
        case .pen: return "pencil.tip"
        case .ballpoint: return "pen.line.tool"
        case .pencil: return "pencil"
        case .marker: return "highlighter"
        }
    }

    var inkType: PKInkingTool.InkType {
        switch self {
        case .pen: return .pen
        case .ballpoint: return .pen   // PencilKit 没有独立圆珠笔；见 PenKind.monolineNote
        case .pencil: return .pencil
        case .marker: return .marker
        }
    }
}

/// 画笔设置：种类、颜色、粗细。每种笔各自记住颜色与粗细。
struct PenSettings: Equatable {
    var color: Color
    /// 线宽，单位与 PencilKit 一致。
    var width: CGFloat

    static let defaults: [PenKind: PenSettings] = [
        .pen: PenSettings(color: .black, width: 3),
        .ballpoint: PenSettings(color: .black, width: 2),
        .pencil: PenSettings(color: .init(white: 0.25), width: 4),
        .marker: PenSettings(color: .yellow, width: 18)
    ]

    static func presetWidths(for kind: PenKind) -> [CGFloat] {
        switch kind {
        case .pen: return [1.5, 3, 6]
        case .ballpoint: return [1, 2, 4]
        case .pencil: return [2, 4, 8]
        case .marker: return [10, 18, 28]
        }
    }
}

/// 是否运行在模拟器上。模拟器无法提供 Apple Pencil，需要允许鼠标/手指绘图，
/// 否则只能在真机上测试书写。
enum RuntimeEnvironment {
    static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }
}

/// 编辑器的书写工具状态。
@Observable
final class DrawingToolState {
    var kind: PenKind = .pen
    var isEraser = false
    var eraserWidth: CGFloat = 20

    private var settings: [PenKind: PenSettings] = PenSettings.defaults

    func settings(for kind: PenKind) -> PenSettings {
        settings[kind] ?? PenSettings.defaults[kind] ?? PenSettings(color: .black, width: 3)
    }

    func update(color: Color, for kind: PenKind) {
        var current = settings(for: kind)
        current.color = color
        settings[kind] = current
    }

    func update(width: CGFloat, for kind: PenKind) {
        var current = settings(for: kind)
        current.width = width
        settings[kind] = current
    }

    /// 当前应使用的 PencilKit 工具。
    var tool: any PKTool {
        if isEraser {
            return PKEraserTool(.bitmap, width: eraserWidth)
        }
        let s = settings(for: kind)
        return PKInkingTool(kind.inkType, color: UIColor(s.color), width: s.width)
    }

    /// 选一块颜色或笔时，自动切回书写状态。
    func select(_ kind: PenKind) {
        self.kind = kind
        isEraser = false
    }
}

// MARK: - 画布

/// PencilKit 画布的 SwiftUI 封装。
/// - 只接受 Apple Pencil 绘制，手指用于滚动与缩放（防误触）。
/// - 手指绘图可在设置中开启。
struct DrawingCanvas: UIViewRepresentable {
    let pageID: UUID
    let initialDrawing: PKDrawing
    let tool: any PKTool
    var fingerDrawingEnabled: Bool
    let controller: CanvasController
    /// Apple Pencil 双击回调（第二代及 Apple Pencil Pro）。
    /// 放在 onDrawingChanged 之前，保证尾随闭包绑定到 onDrawingChanged。
    var onPencilTap: (() -> Void)? = nil
    let onDrawingChanged: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onPencilChanged: onPencilTap, onDrawingChanged: onDrawingChanged)
    }

    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.delegate = context.coordinator
        view.drawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        view.backgroundColor = .clear
        view.isOpaque = false
        view.alwaysBounceVertical = false
        view.alwaysBounceHorizontal = false
        view.minimumZoomScale = 1
        view.maximumZoomScale = 1
        view.isScrollEnabled = false         // 滚动交给外层 ScrollView
        view.tool = tool
        view.drawing = initialDrawing
        context.coordinator.canvas = view
        context.coordinator.pageID = pageID
        controller.canvas = view

        if #available(iOS 12.1, *) {
            let interaction = UIPencilInteraction()
            interaction.delegate = context.coordinator
            view.addInteraction(interaction)
            context.coordinator.pencilInteraction = interaction
        }
        return view
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        view.tool = tool
        let policy: PKCanvasViewDrawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        if view.drawingPolicy != policy {
            view.drawingPolicy = policy
        }
        if context.coordinator.pageID != pageID {
            context.coordinator.pageID = pageID
        }
        context.coordinator.onPencilChanged = onPencilTap
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate {
        var canvas: PKCanvasView?
        var pageID: UUID?
        var onPencilChanged: (() -> Void)?
        weak var pencilInteraction: UIPencilInteraction?
        private let controller: CanvasController
        private let onDrawingChanged: (PKDrawing) -> Void

        init(
            controller: CanvasController,
            onPencilChanged: (() -> Void)?,
            onDrawingChanged: @escaping (PKDrawing) -> Void
        ) {
            self.controller = controller
            self.onPencilChanged = onPencilChanged
            self.onDrawingChanged = onDrawingChanged
        }

        func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
            onPencilChanged?()
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            onDrawingChanged(canvasView.drawing)
            controller.bump()
        }
    }
}
