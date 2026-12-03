import SwiftUI
import UIKit
import PencilKit
import Observation

/// 画布控制：把 PKCanvasView 的能力（撤销/重做）暴露给 SwiftUI 工具栏。
/// 画布与工具栏都持有同一个实例。
@Observable
final class CanvasController {
    @ObservationIgnored weak var canvas: PKCanvasView?

    var canUndo: Bool { canvas?.undoManager?.canUndo ?? false }
    var canRedo: Bool { canvas?.undoManager?.canRedo ?? false }

    func undo() {
        canvas?.undoManager?.undo()
        bump()
    }

    func redo() {
        canvas?.undoManager?.redo()
        bump()
    }

    /// 强制刷新依赖 canUndo/canRedo 的界面。
    func bump() { revision &+= 1 }
    private(set) var revision: Int = 0
}

/// Apple Pencil 双击要执行的动作。
enum PencilDoubleTapAction: String, CaseIterable, Identifiable {
    case toggleEraser
    case toggleLastTool
    case showPalette
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleEraser: return "切换橡皮擦"
        case .toggleLastTool: return "切换上一支笔"
        case .showPalette: return "显示调色板"
        case .none: return "关闭"
        }
    }
}

/// 用户设置。存于 UserDefaults，所有视图共享。
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private enum Key {
        static let fingerDrawing = "settings.fingerDrawing"
        static let pencilDoubleTap = "settings.pencilDoubleTap"
        static let scrollDirection = "settings.scrollDirection"
        static let favoritePens = "settings.favoritePens"
    }

    /// 允许手指绘图（真机默认关闭，模拟器默认开启）。
    var fingerDrawingEnabled: Bool {
        didSet { defaults.set(fingerDrawingEnabled, forKey: Key.fingerDrawing) }
    }

    /// Pencil 双击动作。
    var pencilDoubleTap: PencilDoubleTapAction {
        didSet { defaults.set(pencilDoubleTap.rawValue, forKey: Key.pencilDoubleTap) }
    }

    private(set) var favoritePens: [FavoritePen] {
        didSet {
            if let data = try? JSONEncoder().encode(favoritePens) {
                defaults.set(data, forKey: Key.favoritePens)
            }
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        favoritePens = defaults.data(forKey: Key.favoritePens)
            .flatMap { try? JSONDecoder().decode([FavoritePen].self, from: $0) } ?? []
        if defaults.object(forKey: Key.fingerDrawing) == nil {
            fingerDrawingEnabled = RuntimeEnvironment.isSimulator
        } else {
            fingerDrawingEnabled = defaults.bool(forKey: Key.fingerDrawing)
        }
        let raw = defaults.string(forKey: Key.pencilDoubleTap) ?? ""
        pencilDoubleTap = PencilDoubleTapAction(rawValue: raw) ?? .toggleEraser
    }

    func addFavoritePen(_ pen: FavoritePen) {
        guard !favoritePens.contains(where: { $0.hasSameSettings(as: pen) }) else { return }
        favoritePens.append(pen)
    }

    func removeFavoritePen(_ id: UUID) {
        favoritePens.removeAll { $0.id == id }
    }
}
