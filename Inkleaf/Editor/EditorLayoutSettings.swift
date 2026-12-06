import Foundation
import Observation

/// 编辑器布局与手势设置。存于 UserDefaults，所有视图共享。
@Observable
final class EditorLayoutSettings {
    static let shared = EditorLayoutSettings()

    private enum Key {
        static let pullToAddPage = "settings.pullToAddPage"
        static let undoRedoOnRight = "settings.undoRedoOnRight"
        static let showFloatingPageNumber = "settings.showFloatingPageNumber"
    }

    /// 末页继续拖动时是否允许自动新增页面。
    var pullToAddPageEnabled: Bool {
        didSet { defaults.set(pullToAddPageEnabled, forKey: Key.pullToAddPage) }
    }

    /// 撤销 / 重做按钮靠右显示；默认居左。
    var undoRedoOnRight: Bool {
        didSet { defaults.set(undoRedoOnRight, forKey: Key.undoRedoOnRight) }
    }

    /// 翻页滚动时是否在视口角落浮现页码胶囊。
    var showFloatingPageNumber: Bool {
        didSet { defaults.set(showFloatingPageNumber, forKey: Key.showFloatingPageNumber) }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pullToAddPageEnabled = Self.bool(
            forKey: Key.pullToAddPage, defaultValue: true, in: defaults
        )
        undoRedoOnRight = Self.bool(
            forKey: Key.undoRedoOnRight, defaultValue: false, in: defaults
        )
        showFloatingPageNumber = Self.bool(
            forKey: Key.showFloatingPageNumber, defaultValue: true, in: defaults
        )
    }

    private static func bool(forKey key: String, defaultValue: Bool,
                             in defaults: UserDefaults) -> Bool {
        guard defaults.object(forKey: key) != nil else { return defaultValue }
        return defaults.bool(forKey: key)
    }
}
