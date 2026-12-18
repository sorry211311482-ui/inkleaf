import SwiftUI
import UIKit
import PencilKit
import Observation

/// 画布控制：把 PKCanvasView 的能力（撤销/重做）暴露给 SwiftUI 工具栏。
/// 画布与工具栏都持有同一个实例。
@Observable
final class CanvasController {
    let toolState: DrawingToolState
    let settings: AppSettings
    @ObservationIgnored weak var canvas: PKCanvasView?

    init(settings: AppSettings = .shared) {
        self.settings = settings
        toolState = DrawingToolState(defaults: settings.defaults)
        applyEraserSettings()
    }

    func applyEraserSettings() {
        toolState.eraserWidth = settings.eraserSize.width
        toolState.eraserMode = settings.eraserMode
        toolState.eraseHighlighterOnly = settings.eraseHighlighterOnly
    }

    /// 工具栏选中态和落笔时的线型共用相同的笔宽（含跨笔种限幅）与槽位解析。
    var widthSlots: [CGFloat] {
        let slots: [CGFloat]
        switch (toolState.mode, toolState.kind) {
        case (.ink, .marker): slots = settings.markerWidthSlots
        case (.ink, .pencil): slots = settings.pencilWidthSlots
        default: slots = settings.penWidthSlots
        }
        return slots.map { PenWidthSpec.clamped($0, for: toolState.kind) }
    }

    var selectedWidthSlot: Int? {
        toolState.settings(for: toolState.kind).selectedWidthSlot(in: widthSlots)
    }

    func strokeStyle(at slot: Int) -> InkStrokeStyle {
        guard toolState.mode == .ink, toolState.kind.isWritingFamily,
              settings.penStyleSlots.indices.contains(slot) else { return .solid }
        return settings.penStyleSlots[slot]
    }

    var activeStrokeStyle: InkStrokeStyle {
        guard let slot = selectedWidthSlot else { return .solid }
        return strokeStyle(at: slot)
    }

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
    case system
    case toggleEraser
    case toggleLastTool
    case showPalette
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .toggleEraser: return "切换橡皮擦"
        case .toggleLastTool: return "切换上一个工具"
        case .showPalette: return "显示调色板"
        case .none: return "关闭"
        }
    }

    enum Effect: Equatable {
        case toolChanged, showPalette, showInkAttributes, showToolPalette, none
    }

    /// 每次双击读取系统偏好。保留已保存的应用内选择，但始终尊重系统关闭和快捷指令。
    func perform(preferredAction: UIPencilPreferredAction, on tools: DrawingToolState) -> Effect {
        guard preferredAction != .ignore else { return .none }
        if #available(iOS 17.5, *), preferredAction == .runSystemShortcut { return .none }
        let action: UIPencilPreferredAction
        switch self {
        case .system: action = preferredAction
        case .toggleEraser: action = .switchEraser
        case .toggleLastTool: action = .switchPrevious
        case .showPalette: action = .showColorPalette
        case .none: return .none
        }
        switch action {
        case .switchPrevious:
            return tools.selectPreviousTool() ? .toolChanged : .none
        case .switchEraser:
            tools.toggleEraser()
            return .toolChanged
        case .showColorPalette: return .showPalette
        case .showInkAttributes: return .showInkAttributes
        case .showContextualPalette: return .showToolPalette
        default: return .none
        }
    }
}

/// Apple Pencil Pro 捏压 / 深按要执行的动作。
enum PencilSqueezeAction: String, CaseIterable, Identifiable {
    case toggleEraser
    case showToolPalette
    case toggleLastTool
    case showPalette
    case undo
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .toggleEraser: return "切换当前工具与橡皮擦"
        case .showToolPalette: return "呼出快捷工具盘"
        case .toggleLastTool: return "切换上次使用的工具"
        case .showPalette: return "打开颜色面板"
        case .undo: return "撤销上一笔"
        case .none: return "关闭"
        }
    }
}


/// 应用外观。
enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 编辑器滚动方向：纵向连续滚动或横向整页翻页。
enum ScrollDirection: String, CaseIterable, Identifiable {
    case vertical
    case horizontal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .vertical: return "纵向连续滚动"
        case .horizontal: return "横向翻页"
        }
    }
}

/// 横向翻页模式下的页面铺排方式：
/// - `fitWidth`：铺满视口宽度（仅留 GoodNotes 级窄边框），纸张更高时页内纵向顺滑滚动、左右滑动翻页；
/// - `fitPage`：整页缩放至完全可见，适合一屏总览。
enum PageFitMode: String, CaseIterable, Identifiable {
    case fitWidth
    case fitPage

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fitWidth: return "适应宽度"
        case .fitPage: return "适应整页"
        }
    }
}

/// 最近使用的自定义颜色。
struct RecentInkColor: Codable, Identifiable, Equatable {
    let id: UUID
    let red: Double
    let green: Double
    let blue: Double
    let opacity: Double

    init?(color: Color, id: UUID = UUID()) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        self.id = id
        self.red = Double(r)
        self.green = Double(g)
        self.blue = Double(b)
        self.opacity = Double(a)
    }

    /// UIKit and SwiftUI round-trip the same sRGB swatch at different precisions.
    func matches(_ other: RecentInkColor) -> Bool {
        let tolerance = 0.5 / 255
        return abs(red - other.red) <= tolerance && abs(green - other.green) <= tolerance
            && abs(blue - other.blue) <= tolerance && abs(opacity - other.opacity) <= tolerance
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }
}

/// 圆珠笔 / 钢笔三档槽位支持的笔画线型（参考 GoodNotes 笔画设置：纯色 / 虚线 / 点线）。
enum InkStrokeStyle: String, CaseIterable, Codable, Identifiable {
    case solid
    case dashed
    case dotted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solid: return "纯色"
        case .dashed: return "虚线"
        case .dotted: return "点线"
        }
    }
}

/// 橡皮擦模式。
enum EraserMode: String, CaseIterable, Identifiable {
    case whole
    case partial

    var id: String { rawValue }

    var title: String {
        switch self {
        case .whole: return "整笔"
        case .partial: return "局部"
        }
    }
}

/// 橡皮擦大小预设。
enum EraserSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }

    var width: CGFloat {
        switch self {
        case .small: return 16
        case .medium: return 36
        case .large: return 72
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
        static let pencilSqueeze = "settings.pencilSqueeze"
        static let scrollDirection = "settings.scrollDirection"
        static let pageFitMode = "settings.pageFitMode"
        static let favoritePens = "settings.favoritePens"
        static let appearance = "settings.appearance"
        static let eraserSize = "settings.eraserSize"
        static let eraserMode = "settings.eraserMode"
        static let eraseHighlighterOnly = "settings.eraseHighlighterOnly"
        static let recentColors = "settings.recentColors"
    }

    /// 允许手指绘图（真机默认关闭，模拟器默认开启）。
    var fingerDrawingEnabled: Bool {
        didSet { defaults.set(fingerDrawingEnabled, forKey: Key.fingerDrawing) }
    }

    /// Pencil 双击动作。
    var pencilDoubleTap: PencilDoubleTapAction {
        didSet { defaults.set(pencilDoubleTap.rawValue, forKey: Key.pencilDoubleTap) }
    }

    /// Pencil Pro 捏压动作。
    var pencilSqueeze: PencilSqueezeAction {
        didSet { defaults.set(pencilSqueeze.rawValue, forKey: Key.pencilSqueeze) }
    }

    /// 应用外观。
    var appearance: AppAppearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    /// 编辑器滚动方向。
    var scrollDirection: ScrollDirection {
        didSet { defaults.set(scrollDirection.rawValue, forKey: Key.scrollDirection) }
    }

    /// 横向翻页时的页面铺排方式（默认适应宽度，最大化 iPad 文献阅读与书写视野）。
    var pageFitMode: PageFitMode {
        didSet { defaults.set(pageFitMode.rawValue, forKey: Key.pageFitMode) }
    }

    /// 橡皮擦大小。
    var eraserSize: EraserSize {
        didSet { defaults.set(eraserSize.rawValue, forKey: Key.eraserSize) }
    }

    /// 橡皮擦模式：整笔或局部。
    var eraserMode: EraserMode {
        didSet { defaults.set(eraserMode.rawValue, forKey: Key.eraserMode) }
    }

    /// 只擦除荧光笔。
    var eraseHighlighterOnly: Bool {
        didSet { defaults.set(eraseHighlighterOnly, forKey: Key.eraseHighlighterOnly) }
    }

    static let markerPalette: [(String, Color)] = [
        ("荧光黄", Color(red: 1, green: 230/255, blue: 66/255)),
        ("荧光绿", Color(red: 110/255, green: 231/255, blue: 135/255)),
        ("荧光粉", Color(red: 1, green: 133/255, blue: 192/255)),
        ("荧光蓝", Color(red: 110/255, green: 200/255, blue: 1)),
        ("荧光橙", Color(red: 1, green: 180/255, blue: 84/255))
    ]

    /// 标准型铅笔默认五色：深黑、炭灰、浅灰、暖黄、石青。
    static let pencilPalette: [(String, Color)] = [
        ("深黑", Color(white: 0.12)),
        ("炭灰", Color(white: 0.34)),
        ("浅灰", Color(white: 0.62)),
        ("暖黄", Color(red: 0.98, green: 0.82, blue: 0.36)),
        ("石青", Color(red: 0.34, green: 0.55, blue: 0.62))
    ]
    var penWidthSlots: [CGFloat] {
        didSet { saveSlots(penWidthSlots, key: "penWidthSlots") }
    }
    var penStyleSlots: [InkStrokeStyle] {
        didSet { saveSlots(penStyleSlots, key: "penStyleSlots") }
    }
    var markerWidthSlots: [CGFloat] {
        didSet { saveSlots(markerWidthSlots, key: "markerWidthSlots") }
    }
    var penColorSlots: [RecentInkColor] {
        didSet { saveSlots(penColorSlots, key: "penColorSlots") }
    }
    var markerColorSlots: [RecentInkColor] {
        didSet { saveSlots(markerColorSlots, key: "markerColorSlots") }
    }
    /// 标准型铅笔独立的三档粗细槽位，与书写笔族 / 荧光笔完全隔离。
    var pencilWidthSlots: [CGFloat] {
        didSet { saveSlots(pencilWidthSlots, key: "pencilWidthSlots") }
    }
    /// 标准型铅笔独立的五色预设槽位（深黑、炭灰、浅灰、暖黄、石青）。
    var pencilColorSlots: [RecentInkColor] {
        didSet { saveSlots(pencilColorSlots, key: "pencilColorSlots") }
    }
    /// 圆珠笔「工具盘捷径（实验功能）」开关。
    var toolbarShortcutExperimentalEnabled: Bool {
        didSet {
            defaults.set(toolbarShortcutExperimentalEnabled,
                         forKey: "settings.toolbarShortcutExperimentalEnabled")
        }
    }
    /// 写作辅助：拼写与书写辅助开关（Feature #151）。
    var writingAssistSpellCheckEnabled: Bool {
        didSet {
            defaults.set(writingAssistSpellCheckEnabled,
                         forKey: "settings.writingAssistSpellCheck")
        }
    }
    /// 数学助手：手写数学识别与公式辅助开关（Feature #151）。
    var mathAssistEnabled: Bool {
        didSet {
            defaults.set(mathAssistEnabled,
                         forKey: "settings.mathAssistEnabled")
        }
    }
    /// 临时断开 Apple Pencil 并切换至手指书写模式（Feature #151）。
    var applePencilDisconnected: Bool {
        didSet {
            defaults.set(applePencilDisconnected,
                         forKey: "settings.applePencilDisconnected")
        }
    }
    @ObservationIgnored private var fingerDrawingBeforeDisconnect: Bool?
    var shapeAutoFill: Bool {
        didSet { defaults.set(shapeAutoFill, forKey: "settings.shapeAutoFill") }
    }
    var lassoFilterHandwriting: Bool {
        didSet { defaults.set(lassoFilterHandwriting, forKey: "settings.lassoFilterHandwriting") }
    }
    var lassoFilterText: Bool {
        didSet { defaults.set(lassoFilterText, forKey: "settings.lassoFilterText") }
    }
    var lassoFilterImages: Bool {
        didSet { defaults.set(lassoFilterImages, forKey: "settings.lassoFilterImages") }
    }
    var highlighterStraightLine: Bool {
        didSet { defaults.set(highlighterStraightLine, forKey: "settings.highlighterStraightLineManual") }
    }
    var eraserAutoDeselect: Bool {
        didSet { defaults.set(eraserAutoDeselect, forKey: "settings.eraserAutoDeselect") }
    }

    private func saveSlots<T: Encodable>(_ slots: [T], key: String) {
        defaults.set(try? JSONEncoder().encode(slots), forKey: "settings." + key)
    }

    /// 最近使用的颜色（最多 8 个，最近在前）。
    private(set) var recentColors: [RecentInkColor] {
        didSet {
            if let data = try? JSONEncoder().encode(recentColors) {
                defaults.set(data, forKey: Key.recentColors)
            }
        }
    }

    private(set) var favoritePens: [FavoritePen] {
        didSet {
            if let data = try? JSONEncoder().encode(favoritePens) {
                defaults.set(data, forKey: Key.favoritePens)
            }
        }
    }

    fileprivate let defaults: UserDefaults

    // 只在应用启动时执行一次。后续重建编辑器仍应恢复本次启动内的用户选择。
    static func prepareForLaunch(arguments: [String], defaults: UserDefaults = .standard) {
        let resetSettings = arguments.contains("-resetSettings")
        let libraryFixtures = ["-resetLibrary", "-seedPerformanceNotebook", "-seedPerformancePDF", "-seedMarginNotes"]
        guard resetSettings || arguments.contains(where: libraryFixtures.contains) else { return }
        DrawingToolState.resetSelection(in: defaults, includingPenSettings: resetSettings)
        if resetSettings {
            for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("settings.") {
                defaults.removeObject(forKey: key)
            }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func slots<T: Decodable>(_ key: String, fallback: [T]) -> [T] {
            guard let data = defaults.data(forKey: "settings." + key),
                  let saved = try? JSONDecoder().decode([T].self, from: data),
                  saved.count == fallback.count else { return fallback }
            return saved
        }
        func widthSlots(_ key: String, kind: PenKind) -> [CGFloat] {
            slots(key, fallback: PenWidthSpec.presets(for: kind)).map { width in
                // 画笔允许 10 pt。按钢笔重启时也要保留有效的共享原值，使用时再按当前笔种限幅。
                if kind.isWritingFamily, PenWidthSpec.range(for: .brush).contains(width) { return width }
                return PenWidthSpec.clamped(width, for: kind)
            }
        }
        penWidthSlots = widthSlots("penWidthSlots", kind: DrawingToolState.storedWritingPen(in: defaults))
        penStyleSlots = slots("penStyleSlots", fallback: [.solid, .solid, .solid])
        markerWidthSlots = widthSlots("markerWidthSlots", kind: .marker)
        let penColors: [Color] = [.black, .blue, .red, .green, .orange]
        penColorSlots = slots("penColorSlots", fallback: penColors.compactMap { RecentInkColor(color: $0) })
        markerColorSlots = slots("markerColorSlots", fallback: Self.markerPalette.compactMap { RecentInkColor(color: $0.1) })
        pencilWidthSlots = widthSlots("pencilWidthSlots", kind: .pencil)
        pencilColorSlots = slots("pencilColorSlots", fallback: Self.pencilPalette.compactMap { RecentInkColor(color: $0.1) })
        toolbarShortcutExperimentalEnabled =
            defaults.object(forKey: "settings.toolbarShortcutExperimentalEnabled") as? Bool ?? false
        writingAssistSpellCheckEnabled =
            defaults.object(forKey: "settings.writingAssistSpellCheck") as? Bool ?? true
        mathAssistEnabled =
            defaults.object(forKey: "settings.mathAssistEnabled") as? Bool ?? false
        applePencilDisconnected =
            defaults.object(forKey: "settings.applePencilDisconnected") as? Bool ?? false
        shapeAutoFill = defaults.object(forKey: "settings.shapeAutoFill") as? Bool ?? false
        lassoFilterHandwriting = defaults.object(forKey: "settings.lassoFilterHandwriting") as? Bool ?? true
        lassoFilterText = defaults.object(forKey: "settings.lassoFilterText") as? Bool ?? true
        lassoFilterImages = defaults.object(forKey: "settings.lassoFilterImages") as? Bool ?? true
        highlighterStraightLine = defaults.object(forKey: "settings.highlighterStraightLineManual") as? Bool ?? false
        eraserAutoDeselect = defaults.bool(forKey: "settings.eraserAutoDeselect")
        favoritePens = (defaults.data(forKey: Key.favoritePens)
            .flatMap { try? JSONDecoder().decode([FavoritePen].self, from: $0) } ?? []).map { $0.clampedWidth() }
        if defaults.object(forKey: Key.fingerDrawing) == nil {
            fingerDrawingEnabled = RuntimeEnvironment.isSimulator
        } else {
            fingerDrawingEnabled = defaults.bool(forKey: Key.fingerDrawing)
        }
        let raw = defaults.string(forKey: Key.pencilDoubleTap) ?? ""
        pencilDoubleTap = PencilDoubleTapAction(rawValue: raw) ?? .system
        let squeezeRaw = defaults.string(forKey: Key.pencilSqueeze) ?? ""
        pencilSqueeze = PencilSqueezeAction(rawValue: squeezeRaw) ?? .toggleEraser
        let appearanceRaw = defaults.string(forKey: Key.appearance) ?? ""
        appearance = AppAppearance(rawValue: appearanceRaw) ?? .system
        let scrollDirectionRaw = defaults.string(forKey: Key.scrollDirection) ?? ""
        scrollDirection = ScrollDirection(rawValue: scrollDirectionRaw) ?? .horizontal
        let pageFitModeRaw = defaults.string(forKey: Key.pageFitMode) ?? ""
        pageFitMode = PageFitMode(rawValue: pageFitModeRaw) ?? .fitWidth
        let eraserRaw = defaults.string(forKey: Key.eraserSize) ?? ""
        eraserSize = EraserSize(rawValue: eraserRaw) ?? .medium
        let modeRaw = defaults.string(forKey: Key.eraserMode) ?? ""
        eraserMode = EraserMode(rawValue: modeRaw) ?? .partial
        eraseHighlighterOnly = defaults.bool(forKey: Key.eraseHighlighterOnly)
        recentColors = defaults.data(forKey: Key.recentColors)
            .flatMap { try? JSONDecoder().decode([RecentInkColor].self, from: $0) } ?? []
        // 三支书写笔共用一组槽。首次载入后固定预设，避免切换到画笔再启动时改用另一组默认笔宽。
        if defaults.data(forKey: "settings.penWidthSlots") == nil {
            saveSlots(penWidthSlots, key: "penWidthSlots")
        }
    }

    /// 记录一次颜色选择；相同颜色去重并保持最近在前。
    func addRecentColor(_ color: Color) {
        guard let entry = RecentInkColor(color: color) else { return }
        recentColors.removeAll {
            abs($0.red - entry.red) < 0.005 &&
            abs($0.green - entry.green) < 0.005 &&
            abs($0.blue - entry.blue) < 0.005
        }
        recentColors.insert(entry, at: 0)
        if recentColors.count > 8 {
            recentColors = Array(recentColors.prefix(8))
        }
    }

    func matchingFavoritePen(for pen: FavoritePen) -> FavoritePen? {
        favoritePens.first { $0.hasSameSettings(as: pen) }
    }

    func isFavoritePen(_ pen: FavoritePen) -> Bool {
        matchingFavoritePen(for: pen) != nil
    }

    @discardableResult
    func toggleFavoritePen(_ pen: FavoritePen) -> Bool {
        if isFavoritePen(pen) {
            // Older versions could persist near-identical pens as separate favorites.
            favoritePens.removeAll { $0.hasSameSettings(as: pen) }
            return false
        }
        favoritePens.append(pen)
        return true
    }

    func addFavoritePen(_ pen: FavoritePen) {
        guard !isFavoritePen(pen) else { return }
        favoritePens.append(pen)
    }

    func removeFavoritePen(_ id: UUID) {
        favoritePens.removeAll { $0.id == id }
    }

    /// 切换 Apple Pencil 连接状态：断开时自动启用手指书写，重连时恢复断开前的手指书写偏好。
    func toggleApplePencilConnection() {
        if applePencilDisconnected {
            applePencilDisconnected = false
            if let previous = fingerDrawingBeforeDisconnect {
                fingerDrawingEnabled = previous
                fingerDrawingBeforeDisconnect = nil
            }
        } else {
            fingerDrawingBeforeDisconnect = fingerDrawingEnabled
            applePencilDisconnected = true
            fingerDrawingEnabled = true
        }
    }
}
