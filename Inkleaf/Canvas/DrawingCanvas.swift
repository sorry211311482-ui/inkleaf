import SwiftUI
import Observation
import PencilKit

// MARK: - 工具状态

/// 书写时可用的画笔种类。
public enum PenKind: String, CaseIterable, Codable, Identifiable {
    case pen
    case ballpoint
    case brush
    case pencil
    case marker

    /// 工具栏与画笔弹窗展示的 4 种核心书写笔（按 GoodNotes 常用顺序排列）。
    static let toolbarCases: [PenKind] = [.ballpoint, .pen, .pencil, .marker]

    /// 共享书写槽位（粗细 / 颜色 / 笔画线型）的笔族：钢笔、圆珠笔、画笔。
    /// 铅笔与荧光笔各自使用完全独立的槽位，互不影响。
    static var writingFamilyCases: [PenKind] { [.pen, .ballpoint, .brush] }

    /// 是否属于共享书写槽位的笔族。
    var isWritingFamily: Bool { Self.writingFamilyCases.contains(self) }

    public var id: String { rawValue }

    var title: String {
        switch self {
        case .brush: return "画笔"
        case .pen: return "钢笔"
        case .ballpoint: return "圆珠笔"
        case .pencil: return "铅笔"
        case .marker: return "荧光笔"
        }
    }

    var tip: String {
        switch self {
        case .pen: return "压感笔锋，随力度自然表现粗细变化。"
        case .ballpoint: return "线宽均匀顺滑，适合公式推导与小字。"
        case .brush: return "用压力控制水彩笔触。"
        case .pencil: return "倾斜与压感兼备，呈现真实铅笔颗粒质感。"
        case .marker: return "半透明斜平头宽笔刷，默认自由涂画，可开启绘制直线。"
        }
    }

    var systemImage: String {
        switch self {
        case .brush: return "paintbrush.pointed"
        case .pen: return "pencil.tip"
        case .ballpoint: return "scribble.variable"
        case .pencil: return "pencil"
        case .marker: return "highlighter"
        }
    }

    var inkType: PKInkingTool.InkType {
        switch self {
        case .pen: return .fountainPen
        case .ballpoint: return .monoline
        case .brush: return .watercolor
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
    // 槽位可编辑，多个槽可能同宽或同色。仅在值仍匹配时优先使用上次选中的槽。
    var widthSlot: Int?
    var colorSlot: Int?

    func selectedWidthSlot(in widths: [CGFloat]) -> Int? {
        if let widthSlot, widths.indices.contains(widthSlot), widths[widthSlot] == width { return widthSlot }
        return widths.firstIndex(of: width)
    }

    func selectedColorSlot(in colors: [RecentInkColor]) -> Int? {
        guard let ink = RecentInkColor(color: color) else { return nil }
        if let colorSlot, colors.indices.contains(colorSlot), colors[colorSlot].matches(ink) { return colorSlot }
        return colors.firstIndex { $0.matches(ink) }
    }

    func inkColor(on paperColor: PaperColor) -> Color {
        guard paperColor == .dark, let rgb = RecentInkColor(color: color),
              rgb.red == 0, rgb.green == 0, rgb.blue == 0 else { return color }
        return .white
    }

    static let defaults: [PenKind: PenSettings] = [
        .pen: PenSettings(color: .black, width: PenWidthSpec.presets(for: .pen)[1]),
        .ballpoint: PenSettings(color: .black, width: PenWidthSpec.presets(for: .ballpoint)[1]),
        .pencil: PenSettings(color: .init(white: 0.25), width: PenWidthSpec.presets(for: .pencil)[1]),
        .brush: PenSettings(color: .black, width: PenWidthSpec.presets(for: .brush)[1]),
        .marker: PenSettings(color: AppSettings.markerPalette[0].1, width: PenWidthSpec.presets(for: .marker)[1])
    ]

    static func presetWidths(for kind: PenKind) -> [CGFloat] {
        PenWidthSpec.presets(for: kind)
    }
}

struct FavoritePen: Codable, Identifiable {
    let id: UUID
    let kind: PenKind
    private(set) var width: CGFloat
    private let red: Float
    private let green: Float
    private let blue: Float
    private let opacity: Float

    init(kind: PenKind, width: CGFloat, color: Color.Resolved) {
        id = UUID()
        self.kind = kind
        self.width = PenWidthSpec.clamped(width, for: kind)
        red = color.linearRed
        green = color.linearGreen
        blue = color.linearBlue
        opacity = color.opacity
    }

    var color: Color {
        if red == 0, green == 0, blue == 0, opacity == 1 { return .black }
        return Color(.sRGBLinear, red: Double(red), green: Double(green), blue: Double(blue),
                     opacity: Double(opacity))
    }

    func clampedWidth() -> Self {
        var favorite = self
        favorite.width = PenWidthSpec.clamped(width, for: kind)
        return favorite
    }

    func hasSameSettings(as other: FavoritePen) -> Bool {
        let componentTolerance: Float = 0.005
        return kind == other.kind
            && abs(width - other.width) <= 0.01
            && abs(red - other.red) <= componentTolerance
            && abs(green - other.green) <= componentTolerance
            && abs(blue - other.blue) <= componentTolerance
            && abs(opacity - other.opacity) <= componentTolerance
    }
}

enum InkPalette {
    static let presets: [(name: String, color: Color)] = [
        ("黑色", .black), ("深灰色", .init(white: 0.4)), ("浅灰色", .init(white: 0.62)), ("白色", .white),
        ("红色", .red), ("橙色", .orange), ("黄色", .yellow), ("绿色", .green),
        ("青色", .teal), ("蓝色", .blue), ("靛蓝色", .indigo), ("紫色", .purple)
    ]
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
    enum Mode: Equatable, Codable {
        case ink, eraser, lasso, transform, shape, text, image, pdfText
        case overlay(PageOverlayTool)
    }

    // 只有实际工具或子类型变化才写入历史。颜色、粗细等仍由各工具独立持有。
    private struct Selection: Equatable, Codable {
        let mode: Mode
        var pen: PenKind?
        var shape: ShapeKind?
    }

    // 非书写工具也要保留最近的笔种，供返回画笔、双击和擦后自动回切使用。
    private struct ToolHistory: Codable {
        let mode: Mode
        let kind: PenKind
        let shape: ShapeKind?
        let previousTool: Selection?
        let previousPen: PenKind
    }

    @ObservationIgnored private var previousTool: Selection?
    private var modeBeforeReading: Mode?
    var isReadOnlyMode: Bool { modeBeforeReading != nil }
    private(set) var mode: Mode = .ink
    private(set) var kind: PenKind = .pen
    private(set) var isAutoShape = true
    private(set) var shapeKind: ShapeKind = .line
    var eraserWidth = EraserSize.medium.width
    var eraserMode: EraserMode = .partial
    var eraseHighlighterOnly = false

    // 保留独立的笔种历史，供只切换笔种的操作使用。
    private var previousPen: PenKind = .pen
    private var settings: [PenKind: PenSettings] = PenSettings.defaults

    /// 最近一次选中的书写笔族笔具（钢笔 / 圆珠笔 / 画笔），跨重启保留。
    private(set) var lastSelectedWritingPen: PenKind = .pen

    /// 每支笔的高级参数（笔尖锐度、压力、稳定性等），按笔种独立持久化。
    private var parameters: [PenKind: PenParameters] = PenParameters.defaults

    @ObservationIgnored private let defaults: UserDefaults
    private static let penSettingsKey = "tools.penSettings"
    private static let penParametersKey = "tools.penParameters"
    private static let lastWritingPenKey = "tools.lastSelectedWritingPen"
    private static let historyKey = "tools.history"

    static func resetSelection(in defaults: UserDefaults, includingPenSettings: Bool) {
        defaults.removeObject(forKey: historyKey)
        defaults.removeObject(forKey: lastWritingPenKey)
        if includingPenSettings {
            defaults.removeObject(forKey: penSettingsKey)
            defaults.removeObject(forKey: penParametersKey)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        loadSettings()
        loadParameters()
        lastSelectedWritingPen = Self.storedWritingPen(in: defaults)
        guard let data = defaults.data(forKey: Self.historyKey),
              let history = try? JSONDecoder().decode(ToolHistory.self, from: data) else {
            kind = lastSelectedWritingPen
            return
        }
        // 直接恢复，不通过 apply 把启动时的默认钢笔写进 previousTool。
        mode = history.mode
        kind = history.kind
        isAutoShape = history.shape == nil
        shapeKind = history.shape ?? .line
        previousTool = history.previousTool
        previousPen = history.previousPen
    }

    static func storedWritingPen(in defaults: UserDefaults) -> PenKind {
        let raw = defaults.string(forKey: lastWritingPenKey) ?? ""
        guard let kind = PenKind(rawValue: raw), kind.isWritingFamily else { return .pen }
        return kind
    }

    /// 读取某支笔当前的高级参数（缺省时回落到该笔种默认值）。
    func penParameters(for kind: PenKind) -> PenParameters {
        (parameters[kind] ?? PenParameters.defaults(for: kind)).clamped()
    }

    /// 整体写入某支笔的高级参数并持久化。
    func update(parameters newValue: PenParameters, for kind: PenKind) {
        parameters[kind] = newValue.clamped()
        persistParameters()
    }

    /// 以可变闭包方式修改某支笔的高级参数并持久化。
    func updateParameters(for kind: PenKind, _ mutate: (inout PenParameters) -> Void) {
        var current = penParameters(for: kind)
        mutate(&current)
        update(parameters: current, for: kind)
    }

    func settings(for kind: PenKind) -> PenSettings {
        settings[kind] ?? PenSettings.defaults[kind] ?? PenSettings(color: .black, width: 3)
    }

    func update(color: Color, for kind: PenKind, slot: Int? = nil) {
        var current = settings(for: kind)
        current.color = color
        current.colorSlot = slot
        settings[kind] = current
        persistSettings()
    }

    func update(width: CGFloat, for kind: PenKind, slot: Int? = nil) {
        var current = settings(for: kind)
        current.width = PenWidthSpec.clamped(width, for: kind)
        current.widthSlot = slot
        settings[kind] = current
        persistSettings()
    }

    /// 当前应使用的 PencilKit 工具。
    func tool(on paperColor: PaperColor) -> any PKTool & Equatable {
        switch mode {
        case .ink:
            let pen = settings(for: kind)
            let color = UIColor(pen.inkColor(on: paperColor))
            return PKInkingTool(kind.inkType, color: kind == .marker ? color.withAlphaComponent(0.38) : color, width: pen.width)
        case .eraser:
            if eraseHighlighterOnly {
                // 原生橡皮擦无法按笔种过滤，改用自绘手势只擦荧光笔。
                return PKLassoTool()
            }
            // PencilKit applies the width to the bitmap eraser. Its vector eraser
            // does not expose a configurable width.
            let type: PKEraserTool.EraserType = eraserMode == .whole ? .vector : .fixedWidthBitmap
            return PKEraserTool(type, width: eraserWidth)
        case .lasso, .transform, .shape, .text, .image, .pdfText, .overlay:
            return PKLassoTool()
        }
    }


    /// 每种笔的颜色与粗细在重启后保留。
    private func loadSettings() {
        guard let raw = defaults.dictionary(forKey: Self.penSettingsKey) as? [String: [String: Double]] else {
            return
        }
        for (rawKind, values) in raw {
            guard let kind = PenKind(rawValue: rawKind),
                  let r = values["r"], let g = values["g"], let b = values["b"],
                  let a = values["a"], let w = values["w"]
            else { continue }
            settings[kind] = PenSettings(
                color: Color(.sRGB, red: r, green: g, blue: b, opacity: a),
                width: PenWidthSpec.clamped(w, for: kind),
                widthSlot: values["widthSlot"].flatMap(Int.init(exactly:)),
                colorSlot: values["colorSlot"].flatMap(Int.init(exactly:))
            )
        }
    }

    private func persistSettings() {
        var raw: [String: [String: Double]] = [:]
        for (kind, pen) in settings {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(pen.color).getRed(&r, green: &g, blue: &b, alpha: &a) else { continue }
            var values = [
                "r": Double(r), "g": Double(g), "b": Double(b),
                "a": Double(a), "w": Double(pen.width)
            ]
            values["widthSlot"] = pen.widthSlot.map(Double.init)
            values["colorSlot"] = pen.colorSlot.map(Double.init)
            raw[kind.rawValue] = values
        }
        defaults.set(raw, forKey: Self.penSettingsKey)
    }

    private func loadParameters() {
        guard let data = defaults.data(forKey: Self.penParametersKey),
              let saved = try? JSONDecoder().decode([String: PenParameters].self, from: data) else {
            return
        }
        for (rawKind, value) in saved {
            guard let kind = PenKind(rawValue: rawKind) else { continue }
            parameters[kind] = value.clamped()
        }
    }

    private func persistParameters() {
        var raw: [String: PenParameters] = [:]
        for (kind, value) in parameters {
            raw[kind.rawValue] = value.clamped()
        }
        guard let data = try? JSONEncoder().encode(raw) else { return }
        defaults.set(data, forKey: Self.penParametersKey)
    }

    private func selection(for mode: Mode) -> Selection {
        Selection(mode: mode, pen: mode == .ink ? kind : nil,
                  shape: mode == .shape && !isAutoShape ? shapeKind : nil)
    }

    /// 阅读时默认让单指翻页，也允许主动划词。两者均不改变编辑工具与双击历史。
    func toggleReadOnlyMode() {
        if let editingMode = modeBeforeReading {
            mode = editingMode
            modeBeforeReading = nil
        } else {
            modeBeforeReading = mode
            mode = .ink
        }
    }

    private func apply(_ next: Selection) {
        if isReadOnlyMode {
            if next.mode == .ink || next.mode == .pdfText { mode = next.mode }
            return
        }
        let current = selection(for: mode)
        if let pen = next.pen, pen.isWritingFamily, lastSelectedWritingPen != pen {
            lastSelectedWritingPen = pen
            defaults.set(pen.rawValue, forKey: Self.lastWritingPenKey)
        }
        guard next != current else { return }
        previousTool = current
        if let pen = next.pen, pen != kind {
            previousPen = kind
            kind = pen
        }
        if next.mode == .shape {
            isAutoShape = next.shape == nil
            if let shape = next.shape { shapeKind = shape }
        }
        mode = next.mode
        let history = ToolHistory(mode: mode, kind: kind, shape: isAutoShape ? nil : shapeKind,
                                  previousTool: previousTool, previousPen: previousPen)
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Self.historyKey)
        }
    }

    func select(_ pen: PenKind) {
        apply(Selection(mode: .ink, pen: pen))
    }

    func select(_ favorite: FavoritePen) {
        settings[favorite.kind] = PenSettings(color: favorite.color, width: favorite.width)
        persistSettings()
        select(favorite.kind)
    }

    func selectAutoShape() {
        apply(Selection(mode: .shape))
    }

    func selectShape(_ kind: ShapeKind) {
        apply(Selection(mode: .shape, shape: kind))
    }

    func select(_ nextMode: Mode) {
        apply(selection(for: nextMode))
    }

    @discardableResult
    func selectPreviousTool() -> Bool {
        guard let previousTool else { return false }
        apply(previousTool)
        return true
    }

    func restoreAfterAutoErase() {
        if mode == .eraser { selectPreviousTool() }
    }

    func toggleEraser() {
        if mode == .eraser { selectPreviousTool() }
        else { select(.eraser) }
    }

    func selectPreviousPen() {
        select(mode == .ink ? previousPen : kind)
    }
}

// MARK: - 画布

/// Keeps PencilKit's backing surface limited to the part of a magnified page on screen.
final class CanvasViewport {
    weak var scrollView: UIScrollView?
    var isPinching = false
    private let pages = NSHashTable<DrawingCanvas.PageDrawingView>.weakObjects()

    var isHandlingZoom: Bool {
        isPinching || scrollView?.isZooming == true || scrollView?.isZoomBouncing == true
    }

    var hasPendingInk: Bool { pages.allObjects.contains { $0.hasPendingInk } }

    var maximumBackingZoom: CGFloat { max(1, scrollView?.zoomScale ?? 1) }

    func register(_ page: DrawingCanvas.PageDrawingView) {
        pages.add(page)
    }

    func page(for pageID: UUID) -> DrawingCanvas.PageDrawingView? {
        pages.allObjects.first { $0.pageID == pageID }
    }

    func canvas(for pageID: UUID) -> PKCanvasView? { page(for: pageID)?.canvas }

    func visibleRegion(for pageID: UUID) -> CGRect? {
        guard let page = page(for: pageID) else { return nil }
        let region = visibleRegion(in: page)
        return region.isEmpty ? nil : region
    }

    func updateDrawingRegions() {
        for page in pages.allObjects where page.needsViewportLayout {
            page.layoutCanvas()
        }
    }

    func visibleRegion(in page: UIView) -> CGRect {
        guard let scrollView, page.isDescendant(of: scrollView) else { return .null }
        return scrollView.convert(scrollView.bounds, to: page).intersection(page.bounds)
    }
}


/// 「只擦除荧光笔」的笔迹过滤：普通笔迹保留，只移除命中点的荧光笔笔迹。
enum HighlighterEraser {
    static func remainingStrokes(in drawing: PKDrawing, at point: CGPoint, radius: CGFloat) -> [PKStroke] {
        drawing.strokes.filter { stroke in
            guard stroke.ink.inkType == .marker else { return true }
            return !stroke.renderBounds.insetBy(dx: -radius, dy: -radius).contains(point)
        }
    }
}

/// 落笔停顿自动拉直（适用于圆珠笔 / 钢笔 / 铅笔 / 荧光笔全部墨水笔触）以及荧光笔直线模式。
enum StraightInkStroke {
    static func isLinearCandidate(_ points: [CGPoint]) -> Bool {
        guard let first = points.first, let last = points.last, points.count >= 2 else { return false }
        let chord = hypot(last.x - first.x, last.y - first.y)
        guard chord >= 18 else { return false }
        let travel = zip(points, points.dropFirst()).reduce(CGFloat.zero) {
            $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y)
        }
        return travel > 0 && chord >= travel * 0.68
    }

    static func snappedEndpoint(from start: CGPoint, to rawEnd: CGPoint) -> CGPoint {
        let dx = rawEnd.x - start.x
        let dy = rawEnd.y - start.y
        guard hypot(dx, dy) >= 10 else { return rawEnd }
        let snapRadians = 5.5 * CGFloat.pi / 180
        if atan2(abs(dy), abs(dx)) < snapRadians {
            return CGPoint(x: rawEnd.x, y: start.y)
        }
        if atan2(abs(dx), abs(dy)) < snapRadians {
            return CGPoint(x: start.x, y: rawEnd.y)
        }
        return rawEnd
    }

    static func fitted(_ stroke: PKStroke, start overrideStart: CGPoint? = nil,
                       end overrideEnd: CGPoint? = nil,
                       horizontalSnapDegrees: CGFloat = 5.5) -> PKStroke? {
        let path = stroke.path
        guard let rawFirst = path.first, let rawLast = path.last else { return nil }
        let inv = stroke.transform.inverted()
        let start = overrideStart.map { $0.applying(inv) } ?? rawFirst.location
        let rawTarget = overrideEnd.map { $0.applying(inv) } ?? rawLast.location
        guard start != rawTarget else { return nil }

        let dx = rawTarget.x - start.x
        let dy = rawTarget.y - start.y
        let snapRad = horizontalSnapDegrees * .pi / 180
        let finalEnd: CGPoint
        if overrideEnd != nil {
            finalEnd = rawTarget
        } else if atan2(abs(dy), abs(dx)) < snapRad {
            finalEnd = CGPoint(x: rawTarget.x, y: (start.y + rawTarget.y) / 2)
        } else if atan2(abs(dx), abs(dy)) < snapRad {
            finalEnd = CGPoint(x: (start.x + rawTarget.x) / 2, y: rawTarget.y)
        } else {
            finalEnd = rawTarget
        }

        let sampleCount = max(12, path.count)
        let midSample = path[path.count / 2]
        let totalDuration = max(0.05, rawLast.timeOffset - rawFirst.timeOffset)
        let points: [PKStrokePoint] = (0..<sampleCount).map { index in
            let t = CGFloat(index) / CGFloat(sampleCount - 1)
            let location = CGPoint(
                x: start.x + (finalEnd.x - start.x) * t,
                y: start.y + (finalEnd.y - start.y) * t
            )
            return PKStrokePoint(
                location: location,
                timeOffset: rawFirst.timeOffset + Double(t) * totalDuration,
                size: midSample.size,
                opacity: midSample.opacity,
                force: max(0.55, midSample.force),
                azimuth: midSample.azimuth,
                altitude: midSample.altitude,
                secondaryScale: midSample.secondaryScale
            )
        }
        return PKStroke(
            ink: stroke.ink,
            path: PKStrokePath(controlPoints: points, creationDate: path.creationDate),
            transform: stroke.transform,
            mask: stroke.mask,
            randomSeed: stroke.randomSeed
        )
    }
}

enum HighlighterLine {
    static func fitted(_ stroke: PKStroke) -> PKStroke? {
        let path = stroke.path
        guard stroke.ink.inkType == .marker, let start = path.first?.location,
              let end = path.last?.location, start != end else { return nil }
        let dx = end.x - start.x, dy = end.y - start.y
        let horizontal = atan2(abs(dy), abs(dx)) < 12 * .pi / 180
        let points = path.enumerated().map { index, point in
            let t = CGFloat(index) / CGFloat(path.count - 1)
            let location = CGPoint(x: start.x + dx * t,
                                   y: horizontal ? (start.y + end.y) / 2 : start.y + dy * t)
            return PKStrokePoint(location: location, timeOffset: point.timeOffset, size: point.size,
                                 opacity: point.opacity, force: point.force, azimuth: point.azimuth,
                                 altitude: point.altitude, secondaryScale: point.secondaryScale)
        }
        return PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate),
                        transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
    }
}

/// 将单条实线 PKStroke 切分为 GoodNotes 风格均匀「虚线 / 点线」段序列（支持自由曲线与停留拉直直线）。
enum DashedInkStroke {
    static func sliced(_ stroke: PKStroke, style: InkStrokeStyle, width: CGFloat) -> [PKStroke] {
        guard style != .solid else { return [stroke] }
        let samples = Array(stroke.path.interpolatedPoints(by: .distance(1.5)))
        guard samples.count >= 3 else { return [stroke] }

        let onLength: CGFloat = style == .dashed ? max(8, width * 3.0) : max(1.6, width * 0.50)
        let gapLength: CGFloat = style == .dashed ? max(6, width * 2.3) : max(5.2, width * 2.1)
        let period = onLength + gapLength

        var segments: [[PKStrokePoint]] = []
        var currentSegment: [PKStrokePoint] = [samples[0]]
        var traveled: CGFloat = 0

        for idx in 1..<samples.count {
            let prev = samples[idx - 1]
            let curr = samples[idx]
            traveled += hypot(curr.location.x - prev.location.x, curr.location.y - prev.location.y)
            let phase = traveled.truncatingRemainder(dividingBy: period)
            if phase <= onLength {
                currentSegment.append(curr)
            } else if !currentSegment.isEmpty {
                segments.append(currentSegment)
                currentSegment.removeAll(keepingCapacity: true)
            }
        }
        if !currentSegment.isEmpty {
            segments.append(currentSegment)
        }

        let built: [PKStroke] = segments.compactMap { pts in
            let controlPoints: [PKStrokePoint]
            if pts.count >= 2 {
                controlPoints = pts
            } else if let single = pts.first {
                let nudged = PKStrokePoint(
                    location: CGPoint(x: single.location.x + 0.35, y: single.location.y),
                    timeOffset: single.timeOffset + 0.002,
                    size: single.size,
                    opacity: single.opacity,
                    force: single.force,
                    azimuth: single.azimuth,
                    altitude: single.altitude,
                    secondaryScale: single.secondaryScale
                )
                controlPoints = [single, nudged]
            } else {
                return nil
            }
            return PKStroke(
                ink: stroke.ink,
                path: PKStrokePath(controlPoints: controlPoints, creationDate: stroke.path.creationDate),
                transform: stroke.transform,
                mask: stroke.mask,
                randomSeed: stroke.randomSeed
            )
        }
        return built.isEmpty ? [stroke] : built
    }
}

extension PKDrawing {
    /// 始终在浅色 TraitCollection 下渲染字面墨色，避免系统深色模式下黑色笔迹被反相为纯白。
    func literalImage(from rect: CGRect, scale: CGFloat) -> UIImage {
        var rendered = UIImage()
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            rendered = self.image(from: rect, scale: scale)
        }
        return rendered
    }
}

enum PencilHoverPreviewPolicy {
    static func isEraserTool(_ tool: any PKTool, highlightEraserActive: Bool) -> Bool {
        tool is PKEraserTool || highlightEraserActive
    }

    static func shouldShow(
        isEraserTool: Bool,
        isUsingTool: Bool,
        isDrawingGestureActive: Bool,
        hoverState: UIGestureRecognizer.State
    ) -> Bool {
        isEraserTool && !isUsingTool && !isDrawingGestureActive
            && (hoverState == .began || hoverState == .changed)
    }
}

/// The cursor and erasing geometry both use unscaled page coordinates.
struct PageEraser: Equatable {
    enum Mode { case partial, whole, highlighterOnly }

    let mode: Mode
    let width: CGFloat

    func apply(to drawing: PKDrawing, from start: CGPoint, to end: CGPoint) -> PKDrawing? {
        var drag = Drag(drawing)
        return drag.apply(self, from: start, to: end)
    }

    /// Reuse page-space bounds throughout a drag. Only changed strokes need new bounds.
    struct Drag {
        private var drawing: PKDrawing
        private var strokes: [BoundedStroke]

        init(_ drawing: PKDrawing) {
            self.drawing = drawing
            self.strokes = drawing.strokes.map(BoundedStroke.init)
        }

        mutating func apply(_ eraser: PageEraser, from start: CGPoint, to end: CGPoint) -> PKDrawing? {
            let capsule = Capsule(start: start, end: end, radius: eraser.width / 2)
            var updated: [BoundedStroke] = []
            var unchangedStart = 0
            for (index, entry) in strokes.enumerated() {
                guard capsule.bounds.intersects(entry.bounds),
                      eraser.mode != .highlighterOnly || entry.stroke.ink.inkType == .marker,
                      let pieces = eraser.erase(entry.stroke, with: capsule) else { continue }
                updated.append(contentsOf: strokes[unchangedStart..<index])
                updated.append(contentsOf: pieces.map(BoundedStroke.init))
                unchangedStart = index + 1
            }
            guard unchangedStart > 0 else { return nil }
            updated.append(contentsOf: strokes[unchangedStart...])
            strokes = updated
            drawing.strokes = strokes.map(\.stroke)
            return drawing
        }
    }

    private struct BoundedStroke {
        let stroke: PKStroke
        let bounds: CGRect

        init(_ stroke: PKStroke) {
            self.stroke = stroke
            self.bounds = stroke.renderBounds
        }
    }

    private func erase(_ stroke: PKStroke, with capsule: Capsule) -> [PKStroke]? {
        let path = stroke.path
        guard let first = path.first else { return nil }
        let transform = stroke.transform
        let scale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d)) / 2
        let end = CGFloat(path.count - 1)
        let visibleRanges = stroke.mask == nil ? [CGFloat.zero...end] : stroke.maskedPathRanges
        var hits: [ClosedRange<CGFloat>] = []

        for range in visibleRanges {
            var lower = range.lowerBound
            var point = lower == 0 ? first : path.interpolatedPoint(at: lower)
            if lower == range.upperBound {
                let location = point.location.applying(transform)
                if capsule.interval(from: location, to: location, extraRadius: max(point.size.width, point.size.height) * scale) != nil {
                    if mode != .partial || path.count == 1 { return [] }
                    hits.append(lower...lower)
                }
            }
            while lower < range.upperBound {
                // Sample the rendered spline between control indices, including tight turns.
                let upper = min(range.upperBound, lower + 0.5)
                let next = path.interpolatedPoint(at: upper)
                let radius = max(point.size.width, point.size.height, next.size.width, next.size.height) * scale
                if let interval = capsule.interval(from: point.location.applying(transform),
                                                   to: next.location.applying(transform),
                                                   extraRadius: radius) {
                    if mode != .partial { return [] }
                    let span = upper - lower
                    let cut = (lower + interval.lowerBound * span)...(lower + interval.upperBound * span)
                    if cut.upperBound - cut.lowerBound > 0.00001 {
                        if let last = hits.last, cut.lowerBound <= last.upperBound {
                            hits[hits.count - 1] = last.lowerBound...max(last.upperBound, cut.upperBound)
                        } else {
                            hits.append(cut)
                        }
                    }
                }
                lower = upper
                point = next
            }
        }
        guard !hits.isEmpty else { return nil }

        var pieces: [PKStroke] = []
        var position: CGFloat = 0
        for cut in hits {
            if cut.lowerBound > position {
                pieces.append(piece(of: stroke, range: position...cut.lowerBound))
            }
            position = cut.upperBound
        }
        if position < end { pieces.append(piece(of: stroke, range: position...end)) }
        return pieces
    }

    private func piece(of stroke: PKStroke, range: ClosedRange<CGFloat>) -> PKStroke {
        let path = stroke.path
        var points = [path.interpolatedPoint(at: range.lowerBound)]
        let firstInterior = Int(range.lowerBound.rounded(.down)) + 1
        let lastInterior = Int(range.upperBound.rounded(.up)) - 1
        if firstInterior <= lastInterior {
            points.append(contentsOf: path[firstInterior...lastInterior])
        }
        points.append(path.interpolatedPoint(at: range.upperBound))
        var piece = PKStroke(ink: stroke.ink, path: PKStrokePath(controlPoints: points, creationDate: path.creationDate),
                             transform: stroke.transform, mask: stroke.mask, randomSeed: stroke.randomSeed)
        if #available(iOS 27.0, *) { piece.renderGroupID = stroke.renderGroupID }
        return piece
    }

    private struct Capsule {
        let start: CGPoint
        let end: CGPoint
        let radius: CGFloat
        let bounds: CGRect
        private let direction: CGVector
        private let length: CGFloat

        init(start: CGPoint, end: CGPoint, radius: CGFloat) {
            self.start = start
            self.end = end
            self.radius = radius
            let dx = end.x - start.x
            let dy = end.y - start.y
            length = hypot(dx, dy)
            direction = length > 0 ? CGVector(dx: dx / length, dy: dy / length) : .zero
            bounds = CGRect(x: min(start.x, end.x) - radius, y: min(start.y, end.y) - radius,
                            width: abs(dx) + 2 * radius, height: abs(dy) + 2 * radius)
        }

        func interval(from a: CGPoint, to b: CGPoint, extraRadius: CGFloat) -> ClosedRange<CGFloat>? {
            let radius = radius + extraRadius
            let broadPhase = bounds.insetBy(dx: -extraRadius, dy: -extraRadius)
            guard max(a.x, b.x) >= broadPhase.minX, min(a.x, b.x) <= broadPhase.maxX,
                  max(a.y, b.y) >= broadPhase.minY, min(a.y, b.y) <= broadPhase.maxY else { return nil }
            let dx = b.x - a.x, dy = b.y - a.y
            let squaredLength = dx * dx + dy * dy
            let leading = diskInterval(center: start, x: a.x, y: a.y, dx: dx, dy: dy,
                                       squaredLength: squaredLength, radius: radius)
            guard length > 0 else { return leading }

            let trailing = diskInterval(center: end, x: a.x, y: a.y, dx: dx, dy: dy,
                                        squaredLength: squaredLength, radius: radius)
            let x = a.x - start.x, y = a.y - start.y
            let along = x * direction.dx + y * direction.dy
            let across = y * direction.dx - x * direction.dy
            let alongDelta = dx * direction.dx + dy * direction.dy
            let acrossDelta = dy * direction.dx - dx * direction.dy
            var lower: CGFloat = 1
            var upper: CGFloat = 0
            if let axial = slabInterval(at: along, delta: alongDelta, between: 0...length),
               let lateral = slabInterval(at: across, delta: acrossDelta, between: (-radius)...radius) {
                lower = max(axial.lowerBound, lateral.lowerBound)
                upper = min(axial.upperBound, lateral.upperBound)
                if lower > upper { (lower, upper) = (1, 0) }
            }
            for interval in [leading, trailing] {
                if let interval {
                    lower = min(lower, interval.lowerBound)
                    upper = max(upper, interval.upperBound)
                }
            }
            return lower <= upper ? lower...upper : nil
        }

        private func diskInterval(center: CGPoint, x: CGFloat, y: CGFloat, dx: CGFloat, dy: CGFloat,
                                  squaredLength: CGFloat, radius: CGFloat) -> ClosedRange<CGFloat>? {
            let x = x - center.x, y = y - center.y
            let squaredRadius = radius * radius
            guard squaredLength > 0 else { return x * x + y * y <= squaredRadius ? 0...1 : nil }
            let projection = -(x * dx + y * dy) / squaredLength
            let cross = x * dy - y * dx
            let reach = squaredRadius - cross * cross / squaredLength
            guard reach >= 0 else { return nil }
            let halfSpan = sqrt(reach / squaredLength)
            let lower = max(0, projection - halfSpan)
            let upper = min(1, projection + halfSpan)
            return lower <= upper ? lower...upper : nil
        }

        private func slabInterval(at origin: CGFloat, delta: CGFloat,
                                  between limits: ClosedRange<CGFloat>) -> ClosedRange<CGFloat>? {
            guard delta != 0 else { return limits.contains(origin) ? 0...1 : nil }
            let a = (limits.lowerBound - origin) / delta
            let b = (limits.upperBound - origin) / delta
            let lower = max(0, min(a, b))
            let upper = min(1, max(a, b))
            return lower <= upper ? lower...upper : nil
        }
    }
}

/// PencilKit 画布的 SwiftUI 封装。
/// - 只接受 Apple Pencil 绘制，手指用于滚动与缩放（防误触）。
/// - 手指绘图可在设置中开启。
struct DrawingCanvas: UIViewRepresentable {
    let pageID: UUID
    let initialDrawing: PKDrawing
    /// 该页笔迹是否已经按需读取；懒加载完成后由 updateUIView 应用到画布。
    let drawingLoaded: Bool
    let tool: any PKTool & Equatable
    let adjustsSelection: Bool
    let viewportZoom: CGFloat
    let viewport: CanvasViewport
    let isRoll: Bool
    var fingerDrawingEnabled: Bool
    let controller: CanvasController
    var onRecognizedShape: ((ShapeElement) -> Void)? = nil
    var onLassoTrace: (([CGPoint]) -> Void)? = nil
    var textAtPoint: ((CGPoint) -> TextElement?)? = nil
    var onEditText: ((TextElement) -> Void)? = nil
    var onPasteSelection: ((CGPoint) -> Void)? = nil
    /// 高亮专用橡皮：只擦除荧光笔笔迹。
    var highlightEraserActive: Bool = false
    var eraserWidth = EraserSize.medium.width
    /// 当前笔种的高级参数快照：确保滑块或开关变更时触发 updateUIView 同步 touchObserver。
    var penParameters: PenParameters = PenParameters()
    let onDrawingChanged: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onDrawingChanged: onDrawingChanged)
    }

    func makeUIView(context: Context) -> PageDrawingView {
        let page = PageDrawingView()
        page.pageID = pageID
        page.isRoll = isRoll
        let view = page.canvas
        // 锁定浅色字面色彩空间，彻底防止系统深色模式下 PencilKit 把黑色墨水自动反相为白色导致在白纸上看不见。
        view.overrideUserInterfaceStyle = .light
        view.drawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        view.backgroundColor = .clear
        view.isOpaque = false
        view.alwaysBounceVertical = false
        view.alwaysBounceHorizontal = false
        view.minimumZoomScale = 1
        view.maximumZoomScale = 1
        view.isScrollEnabled = false         // 滚动交给外层 ScrollView
        view.contentInsetAdjustmentBehavior = .never
        view.delaysContentTouches = false
        view.delegate = context.coordinator
        context.coordinator.page = page
        page.inputIsPending = { [weak coordinator = context.coordinator] in coordinator?.hasPendingInk ?? false }
        if drawingLoaded { page.applyInitialDrawing(initialDrawing) }
        view.addGestureRecognizer(context.coordinator.touchObserver)
        view.addGestureRecognizer(context.coordinator.textDoubleTap)
        view.drawingGestureRecognizer.require(toFail: context.coordinator.textDoubleTap)
        view.addGestureRecognizer(context.coordinator.pastePress)
        page.addInteraction(context.coordinator.pasteMenu)
        view.drawingGestureRecognizer.require(toFail: context.coordinator.pastePress)
        page.addGestureRecognizer(context.coordinator.eraseGesture)
        let hover = UIHoverGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleHover(_:))
        )
        hover.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        page.addGestureRecognizer(hover)
        context.coordinator.onPasteSelection = onPasteSelection
        context.coordinator.configureTextEditing(textAtPoint, onEdit: onEditText)
        context.coordinator.configureTool(tool, highlightEraserActive: highlightEraserActive,
                                          eraserWidth: eraserWidth, usesCustomLasso: onLassoTrace != nil)
        context.coordinator.configureObservation(onRecognizedShape, onLassoTrace: onLassoTrace,
                                                 tool: tool, fingerDrawingEnabled: fingerDrawingEnabled)
        page.viewport = viewport
        viewport.register(page)
        page.setAdjustmentEnabled(adjustsSelection, controller: controller)
        page.setViewportZoom(viewportZoom)

        view.disableInteractiveZoom()
        return page
    }

    func updateUIView(_ page: PageDrawingView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onDrawingChanged = onDrawingChanged
        let view = page.canvas
        if drawingLoaded { page.applyInitialDrawing(initialDrawing) }
        coordinator.configureTool(tool, highlightEraserActive: highlightEraserActive,
                                  eraserWidth: eraserWidth, usesCustomLasso: onLassoTrace != nil)
        page.setAdjustmentEnabled(adjustsSelection, controller: controller)
        page.setViewportZoom(viewportZoom)
        let policy: PKCanvasViewDrawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        if view.drawingPolicy != policy {
            view.drawingPolicy = policy
        }
        coordinator.onPasteSelection = onPasteSelection
        coordinator.configureTextEditing(textAtPoint, onEdit: onEditText)
        coordinator.configureObservation(onRecognizedShape, onLassoTrace: onLassoTrace,
                                         tool: tool, fingerDrawingEnabled: fingerDrawingEnabled)
        view.disableInteractiveZoom()
    }

    final class PageCanvasView: PKCanvasView {
        private let pageUndoManager = UndoManager()
        override var undoManager: UndoManager? { pageUndoManager }

        // The outer viewport owns the pinch. PencilKit only uses zoom for backing resolution.
        func disableInteractiveZoom() {
            bouncesZoom = false
            pinchGestureRecognizer?.isEnabled = false
        }
    }

    private final class EraserCursorView: UIView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = UIColor.white.withAlphaComponent(0.18)
            layer.borderColor = UIColor.systemBlue.withAlphaComponent(0.75).cgColor
            layer.borderWidth = 1.25
            isHidden = true
        }

        required init?(coder: NSCoder) { nil }

        func setDiameter(_ width: CGFloat) {
            bounds.size = CGSize(width: width, height: width)
            layer.cornerRadius = width / 2
        }

        func show(at point: CGPoint, width: CGFloat) {
            setDiameter(width)
            center = point
            isHidden = false
        }
    }

    final class PageDrawingView: UIView {
        let canvas = PageCanvasView()
        private let eraserCursor = EraserCursorView()
        var pageID: UUID?
        private(set) var appliedInitialDrawing = false
        private(set) var isApplyingInitialDrawing = false
        var inputIsPending: (() -> Bool)?
        var hasPendingInk: Bool { inputIsPending?() ?? false }
        private var transformOverlay: LassoTransformOverlay?
        var customEraserActive = false {
            didSet { canvas.isUserInteractionEnabled = !customEraserActive && transformOverlay == nil }
        }
        private var renderingZoom: CGFloat = 1
        private var renderedRegion = CGRect.null
        private var renderedPageSize = CGSize.zero
        weak var viewport: CanvasViewport?

        var isRoll = false
        var needsViewportLayout: Bool { renderingZoom > 1 || isRoll }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            addSubview(canvas)
            eraserCursor.accessibilityIdentifier = "canvas.eraserCursor"
            addSubview(eraserCursor)
        }

        required init?(coder: NSCoder) { nil }

        func applyInitialDrawing(_ drawing: PKDrawing) {
            guard !appliedInitialDrawing else { return }
            appliedInitialDrawing = true
            isApplyingInitialDrawing = true
            canvas.drawing = drawing
            isApplyingInitialDrawing = false
            transformOverlay?.updateDrawing(drawing)
            isUserInteractionEnabled = true
        }

        func showCursor(at point: CGPoint, width: CGFloat) {
            eraserCursor.show(at: point, width: width)
        }

        func hideCursor() {
            eraserCursor.isHidden = true
        }

        func resizeCursor(to width: CGFloat) {
            eraserCursor.setDiameter(width)
        }

        func setViewportZoom(_ zoom: CGFloat) {
            let scale = max(1, zoom)
            guard scale != renderingZoom else { return }
            renderingZoom = scale
            setNeedsLayout()
        }

        func setAdjustmentEnabled(_ enabled: Bool, controller: CanvasController) {
            if !enabled || !appliedInitialDrawing {
                guard let transformOverlay else { return }
                transformOverlay.removeFromSuperview()
                self.transformOverlay = nil
                canvas.isUserInteractionEnabled = !customEraserActive
                canvas.accessibilityElementsHidden = false
                return
            }
            guard transformOverlay == nil else { return }

            var indices = IndexSet()
            if #available(iOS 27.0, *), controller.canvas === canvas {
                let selectedIDs = canvas.selection
                let strokes = canvas.drawing.strokes
                indices = IndexSet(strokes.indices.filter { selectedIDs.contains(strokes[$0].id) })
                canvas.selection = []
            }
            let overlay = LassoTransformOverlay(frame: bounds)
            overlay.updateDrawing(canvas.drawing, selectedIndices: indices)
            overlay.onTransform = { [weak self, weak controller] indices, transform in
                guard let self, let controller else { return }
                var updated = self.canvas.drawing
                var strokes = updated.strokes
                for index in indices where strokes.indices.contains(index) {
                    strokes[index] = self.transformedStroke(strokes[index], by: transform)
                }
                updated.strokes = strokes
                controller.canvas = self.canvas
                self.applyAdjustment(updated)
                controller.bump()
            }
            overlay.onRecolor = { [weak self, weak controller] indices, color in
                guard let self, let controller, self.recolorSelection(indices, with: color) else { return }
                controller.canvas = self.canvas
                controller.bump()
            }
            addSubview(overlay)
            transformOverlay = overlay
            canvas.isUserInteractionEnabled = false
            canvas.accessibilityElementsHidden = true
        }

        private func transformedStroke(_ original: PKStroke, by transform: CGAffineTransform) -> PKStroke {
            var adjusted = original
            adjusted.transform = adjusted.transform.concatenating(transform)
            // PencilKit can reuse rendered ink for an existing ID even when its transform changes.
            if #available(iOS 27.0, *) {
                adjusted.id = UUID()
                return adjusted
            }
            return PKStroke(ink: adjusted.ink, path: adjusted.path, transform: adjusted.transform,
                            mask: adjusted.mask, randomSeed: adjusted.randomSeed)
        }

        func transformLassoStrokes(_ indices: IndexSet, by transform: CGAffineTransform) {
            guard !indices.isEmpty else { return }
            var updated = canvas.drawing
            var strokes = updated.strokes
            for index in indices where strokes.indices.contains(index) {
                strokes[index] = transformedStroke(strokes[index], by: transform)
            }
            updated.strokes = strokes
            applyAdjustment(updated, actionName: "调整套索选区")
        }

        func pasteLassoStrokes(_ ink: PKDrawing, by distance: CGSize) {
            guard !ink.strokes.isEmpty else { return }
            let transform = CGAffineTransform(translationX: distance.width, y: distance.height)
            var updated = canvas.drawing
            updated.strokes += ink.strokes.map { transformedStroke($0, by: transform) }
            applyAdjustment(updated, actionName: "粘贴套索选区")
        }

        @discardableResult
        func recolorSelection(_ indices: IndexSet, with color: UIColor) -> Bool {
            let resolvedColor = color.resolvedColor(with: traitCollection)
            let colorSpace = CGColorSpace(name: CGColorSpace.extendedSRGB)
            func rgbComponents(of color: UIColor) -> ArraySlice<CGFloat>? {
                guard let colorSpace else { return nil }
                return color.cgColor.converted(to: colorSpace, intent: .defaultIntent, options: nil)?.components?.prefix(3)
            }
            let chosenRGB = rgbComponents(of: resolvedColor)
            var updated = canvas.drawing
            var strokes = updated.strokes
            var changed = false
            for index in indices where strokes.indices.contains(index) {
                var stroke = strokes[index]
                let originalColor = stroke.ink.color
                // PencilKit can round the stored color and return it in a different color space.
                if let chosenRGB, let originalRGB = rgbComponents(of: originalColor),
                   zip(chosenRGB, originalRGB).allSatisfy({ abs($0.0 - $0.1) < 0.00001 }) {
                    continue
                }
                stroke.ink.color = resolvedColor.withAlphaComponent(originalColor.cgColor.alpha)
                if #available(iOS 27.0, *) {
                    stroke.id = UUID()
                } else {
                    stroke = PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform,
                                      mask: stroke.mask, randomSeed: stroke.randomSeed)
                }
                strokes[index] = stroke
                changed = true
            }
            guard changed else { return false }
            updated.strokes = strokes
            applyAdjustment(updated, actionName: "更改笔迹颜色")
            return true
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layoutCanvas()
            transformOverlay?.frame = bounds
        }

        func layoutCanvas() {
            guard !bounds.isEmpty else { return }
            let visible = needsViewportLayout ? viewport?.visibleRegion(in: self) ?? .null : .null
            if isRoll, visible.isEmpty { return }
            let currentScale = canvas.zoomScale
            let isZooming = !visible.isEmpty && viewport?.isHandlingZoom == true
            let maximumScale = viewport?.maximumBackingZoom ?? 1
            let scale: CGFloat
            if isZooming {
                // Reuse the existing backing throughout the pinch. If a cropped page reveals
                // new ink, grow it with overscan and cap its pixel cost as the page shrinks.
                if renderedPageSize == bounds.size && renderedRegion.contains(visible) { return }
                scale = min(currentScale, maximumScale * 1.5)
            } else {
                scale = visible.isEmpty ? 1 : min(renderingZoom, maximumScale)
            }
            let cropsCanvas = scale > 1 || isRoll
            if scale == canvas.zoomScale, renderedPageSize == bounds.size,
               (!cropsCanvas || renderedRegion.contains(visible)) { return }

            // The extra margin avoids resizing the PencilKit surface on every small pan.
            let marginX = isZooming ? max(32, visible.width / 4) : 32
            let marginY = isZooming ? max(32, visible.height / 4) : 32
            let region = cropsCanvas ? visible.insetBy(dx: -marginX, dy: -marginY).intersection(bounds) : bounds
            if scale == currentScale, region == renderedRegion, renderedPageSize == bounds.size { return }
            let renderedSize = CGSize(width: region.width * scale, height: region.height * scale)
            canvas.bounds.size = renderedSize
            canvas.center = CGPoint(x: region.midX, y: region.midY)
            canvas.transform = CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)
            if canvas.zoomScale != scale {
                canvas.maximumZoomScale = max(scale, canvas.zoomScale)
                canvas.minimumZoomScale = min(scale, canvas.zoomScale)
                canvas.setZoomScale(scale, animated: false)
                canvas.maximumZoomScale = scale
                canvas.minimumZoomScale = scale
            }
            // Changing the programmatic zoom range can re-enable UIKit's recognizer.
            canvas.disableInteractiveZoom()
            canvas.contentSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
            canvas.contentOffset = CGPoint(x: region.minX * scale, y: region.minY * scale)
            renderedRegion = region
            renderedPageSize = bounds.size
        }

        func applyAdjustment(_ updated: PKDrawing, actionName: String = "调整笔迹") {
            guard appliedInitialDrawing else { return }
            let previous = canvas.drawing
            canvas.undoManager?.registerUndo(withTarget: self) { page in
                page.applyAdjustment(previous, actionName: actionName)
            }
            canvas.undoManager?.setActionName(actionName)
            transformOverlay?.updateDrawing(updated)
            canvas.drawing = updated
        }

        func drawingDidChange() {
            transformOverlay?.updateAfterExternalEdit(canvas.drawing)
        }
    }

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIGestureRecognizerDelegate,
                             UIEditMenuInteractionDelegate {
        var onDrawingChanged: (PKDrawing) -> Void
        weak var page: PageDrawingView?
        var onPasteSelection: ((CGPoint) -> Void)?
        private var eraser: PageEraser?
        private var lastErasePoint: CGPoint?
        private var hoverIsActive = false
        private var isUsingTool = false
        private var awaitsNativeCommit = false
        private var eraseStartDrawing: PKDrawing?
        private var eraseDrag: PageEraser.Drag?
        private var updatingErasePreview = false
        private let controller: CanvasController
        private var onRecognizedShape: ((ShapeElement) -> Void)?
        private var contactNumber = 0
        private var nativeInputNumber = 0
        private var drawingRevision = 0
        private var pendingHoldLine: (start: CGPoint, end: CGPoint)?
        private var heldBeforeLift = false
        private var strokeInput: StrokeInput?

        private struct StrokeInput {
            let before: PKDrawing
            let pen: PKInkingTool
            let style: InkStrokeStyle
            let straightMarker: Bool
        }

        var hasPendingInk: Bool {
            isUsingTool || hasActiveDrawingGesture || awaitsNativeCommit || strokeInput != nil ||
                lastErasePoint != nil || touchObserver.isTrackingTouch
        }

        private var hasActiveDrawingGesture: Bool {
            let state = page?.canvas.drawingGestureRecognizer.state
            return state == .began || state == .changed
        }

        private var textAtPoint: ((CGPoint) -> TextElement?)?
        private var onEditText: ((TextElement) -> Void)?

        lazy var eraseGesture: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(handleErase(_:)))
            gesture.minimumPressDuration = 0
            gesture.allowableMovement = .greatestFiniteMagnitude
            gesture.isEnabled = false
            return gesture
        }()

        lazy var textDoubleTap: UITapGestureRecognizer = {
            let tap = UITapGestureRecognizer(target: self, action: #selector(editText(_:)))
            tap.numberOfTapsRequired = 2
            tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            tap.delegate = self
            return tap
        }()

        lazy var pasteMenu = UIEditMenuInteraction(delegate: self)

        lazy var pastePress: UILongPressGestureRecognizer = {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(presentPasteMenu(_:)))
            press.minimumPressDuration = 0.45
            press.allowableMovement = 8
            press.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            press.delegate = self
            return press
        }()

        lazy var touchObserver: CanvasTouchObserver = {
            let observer = CanvasTouchObserver(target: nil, action: nil)
            observer.cancelsTouchesInView = false
            observer.delaysTouchesBegan = false
            observer.delaysTouchesEnded = false
            observer.onContact = { [weak self] in
                guard let self else { return }
                contactNumber &+= 1
                heldBeforeLift = false
                pendingHoldLine = nil
                if !isUsingTool { strokeInput = nil }
            }
            observer.onLift = { [weak self] straightLine, held in
                guard let self else { return }
                pendingHoldLine = straightLine
                heldBeforeLift = held
                scheduleStrokeReplacement()
            }
            return observer
        }()

        init(
            controller: CanvasController,
            onDrawingChanged: @escaping (PKDrawing) -> Void
        ) {
            self.controller = controller
            self.onDrawingChanged = onDrawingChanged
        }

        func configureTool<T: PKTool & Equatable>(_ tool: T, highlightEraserActive: Bool,
                                                  eraserWidth: CGFloat, usesCustomLasso: Bool = false) {
            guard let page else { return }
            let mode: PageEraser.Mode?
            if highlightEraserActive {
                mode = .highlighterOnly
            } else if let nativeEraser = tool as? PKEraserTool {
                mode = nativeEraser.eraserType == .vector ? .whole : .partial
            } else {
                mode = nil
            }
            if mode != eraser?.mode {
                finishErase(in: page, commit: false)
            }
            if mode != nil, eraser?.width != eraserWidth {
                page.resizeCursor(to: eraserWidth)
            }
            eraser = mode.map { PageEraser(mode: $0, width: eraserWidth) }
            let customErase = eraser != nil
            let canvas = page.canvas
            if page.customEraserActive != customErase { page.customEraserActive = customErase }
            if customErase {
                // A native eraser on PKCanvasView can draw its own hover/contact preview.
                // Keep PencilKit as an ink renderer during erase, not an input target.
                if !(canvas.tool is PKLassoTool) { canvas.tool = PKLassoTool() }
            } else if (canvas.tool as? T) != tool {
                // Assigning the same tool again can discard an active PencilKit selection.
                canvas.tool = tool
            }
            let eraseEnabled = customErase && page.appliedInitialDrawing
            if eraseGesture.isEnabled != eraseEnabled { eraseGesture.isEnabled = eraseEnabled }
            let usesNativeGesture = page.appliedInitialDrawing && !customErase && !usesCustomLasso
            if canvas.drawingGestureRecognizer.isEnabled != usesNativeGesture {
                canvas.drawingGestureRecognizer.isEnabled = usesNativeGesture
            }
        }

        @objc func handleHover(_ gesture: UIHoverGestureRecognizer) {
            guard let page, page.appliedInitialDrawing, lastErasePoint == nil else { return }
            switch gesture.state {
            case .began: hoverIsActive = true
            case .changed: break
            default: hoverIsActive = false
            }
            let drawingState = page.canvas.drawingGestureRecognizer.state
            let point = gesture.location(in: page)
            guard let eraser, hoverIsActive, page.bounds.contains(point), PencilHoverPreviewPolicy.shouldShow(
                isEraserTool: true,
                isUsingTool: isUsingTool || eraseGesture.state == .began || eraseGesture.state == .changed,
                isDrawingGestureActive: drawingState == .began || drawingState == .changed,
                hoverState: gesture.state
            ) else {
                page.hideCursor()
                return
            }
            page.showCursor(at: point, width: eraser.width)
        }

        func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
            guard page?.appliedInitialDrawing == true else { return }
            contactNumber &+= 1
            nativeInputNumber &+= 1
            isUsingTool = true
            page?.hideCursor()
            pendingHoldLine = nil
            heldBeforeLift = false
            if let pen = canvasView.tool as? PKInkingTool {
                awaitsNativeCommit = true
                // 同宽不同线型时 PKInkingTool 不变。每次落笔从工具栏共用的槽位取值，整笔沿用该快照。
                strokeInput = StrokeInput(before: canvasView.drawing, pen: pen, style: controller.activeStrokeStyle,
                                          straightMarker: pen.inkType == .marker && controller.settings.highlighterStraightLine)
            } else {
                awaitsNativeCommit = false
                strokeInput = nil
            }
            controller.canvas = canvasView
            controller.bump()
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            isUsingTool = false
            page?.hideCursor()
            scheduleStrokeReplacement()

            // A cancelled native stroke may end without a drawing change. Let late pressure
            // updates commit first, and expire the pending input if no change arrives.
            guard awaitsNativeCommit else { return }
            let nativeInput = nativeInputNumber
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { [weak self] in
                guard let self, nativeInputNumber == nativeInput, !isUsingTool, awaitsNativeCommit else { return }
                awaitsNativeCommit = false
                strokeInput = nil
            }
        }

        private func scheduleStrokeReplacement() {
            guard !isUsingTool, !awaitsNativeCommit, strokeInput != nil else { return }
            let contact = contactNumber
            let revision = drawingRevision
            DispatchQueue.main.async { [weak self] in
                guard let self, let page, page.appliedInitialDrawing,
                      !isUsingTool, !awaitsNativeCommit, !touchObserver.isTrackingTouch, lastErasePoint == nil,
                      contactNumber == contact, drawingRevision == revision,
                      let input = strokeInput else { return }
                strokeInput = nil
                let canvas = page.canvas
                guard !hasActiveDrawingGesture,
                      let currentTool = canvas.tool as? PKInkingTool, currentTool == input.pen,
                      let undo = canvas.undoManager, !undo.isUndoing, !undo.isRedoing else { return }
                replaceFinishedStroke(input, in: page, undo: undo)
            }
        }

        private func replaceFinishedStroke(_ input: StrokeInput, in page: PageDrawingView, undo: UndoManager) {
            let holdEnabled = touchObserver.holdStraightenEnabled
            guard (holdEnabled && (pendingHoldLine != nil || heldBeforeLift)) ||
                    input.straightMarker || input.style != .solid else { return }
            var drawing = page.canvas.drawing
            var strokes = drawing.strokes
            let originalStrokes = input.before.strokes
            guard let stroke = strokes.popLast(), strokes.count == originalStrokes.count,
                  zip(strokes, originalStrokes).allSatisfy({ current, original in
                      if #available(iOS 27.0, *) { return current.id == original.id }
                      return current.randomSeed == original.randomSeed &&
                          current.path.creationDate == original.path.creationDate
                  }) else { return }

            if holdEnabled, let line = pendingHoldLine,
               let straight = StraightInkStroke.fitted(stroke, start: line.start, end: line.end) {
                strokes += DashedInkStroke.sliced(processRebuiltStroke(straight), style: input.style, width: input.pen.width)
                drawing.strokes = strokes
                page.applyAdjustment(drawing, actionName: "停留拉直")
            } else if holdEnabled, heldBeforeLift, let onRecognizedShape,
                      let shape = ShapeFitter.fit(stroke, lineWidth: input.pen.width) {
                // The stroke removal and the new page element form a single reversible edit.
                undo.beginUndoGrouping()
                drawing.strokes = strokes
                page.applyAdjustment(drawing, actionName: "识别图形")
                onRecognizedShape(shape)
                undo.endUndoGrouping()
            } else if input.straightMarker, let line = HighlighterLine.fitted(stroke) {
                strokes.append(processRebuiltStroke(line))
                drawing.strokes = strokes
                page.applyAdjustment(drawing, actionName: "绘制荧光直线")
            } else if input.style != .solid {
                let segments = DashedInkStroke.sliced(processRebuiltStroke(stroke), style: input.style, width: input.pen.width)
                guard segments.count > 1 else { return }
                strokes += segments
                drawing.strokes = strokes
                page.applyAdjustment(drawing, actionName: input.style.title)
            }
        }

        private func processRebuiltStroke(_ stroke: PKStroke) -> PKStroke {
            let state = controller.toolState
            guard state.kind.inkType == stroke.ink.inkType else { return stroke }
            return StrokePostProcessor.processed(stroke, kind: state.kind,
                                                 parameters: state.penParameters(for: state.kind)) ?? stroke
        }

        @objc func handleErase(_ gesture: UILongPressGestureRecognizer) {
            guard let page, page.appliedInitialDrawing, let eraser else { return }
            let point = gesture.location(in: page)
            switch gesture.state {
            case .began:
                guard gesture.isEnabled else { return }
                contactNumber &+= 1
                awaitsNativeCommit = false
                strokeInput = nil
                controller.canvas = page.canvas
                hoverIsActive = false
                lastErasePoint = point
                eraseDrag = PageEraser.Drag(page.canvas.drawing)
                fallthrough
            case .changed, .ended:
                guard let lastErasePoint else { return }
                if gesture.state == .ended || !page.bounds.contains(point) {
                    page.hideCursor()
                } else {
                    page.showCursor(at: point, width: eraser.width)
                }
                if gesture.state == .began || lastErasePoint != point,
                   let updated = eraseDrag?.apply(eraser, from: lastErasePoint, to: point) {
                    if eraseStartDrawing == nil { eraseStartDrawing = page.canvas.drawing }
                    renderErasePreview(updated, in: page)
                }
                self.lastErasePoint = point
                if gesture.state == .ended {
                    finishErase(in: page, commit: true)
                    if controller.settings.eraserAutoDeselect {
                        controller.toolState.restoreAfterAutoErase()
                    }
                }
            case .cancelled, .failed:
                finishErase(in: page, commit: false)
            default:
                page.hideCursor()
            }
        }

        private func renderErasePreview(_ drawing: PKDrawing, in page: PageDrawingView) {
            updatingErasePreview = true
            page.canvas.drawing = drawing
            updatingErasePreview = false
        }

        private func finishErase(in page: PageDrawingView, commit: Bool) {
            lastErasePoint = nil
            eraseDrag = nil
            page.hideCursor()
            guard let before = eraseStartDrawing else { return }
            eraseStartDrawing = nil
            guard commit else {
                renderErasePreview(before, in: page)
                return
            }
            let undo = page.canvas.undoManager
            undo?.beginUndoGrouping()
            undo?.registerUndo(withTarget: page) { page in
                page.applyAdjustment(before, actionName: "擦除笔迹")
            }
            undo?.setActionName("擦除笔迹")
            undo?.endUndoGrouping()
            page.drawingDidChange()
            onDrawingChanged(page.canvas.drawing)
            controller.bump()
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            guard let page, page.appliedInitialDrawing, !page.isApplyingInitialDrawing else { return }
            drawingRevision &+= 1
            guard !updatingErasePreview, lastErasePoint == nil else { return }
            awaitsNativeCommit = false
            page.drawingDidChange()
            onDrawingChanged(canvasView.drawing)
            controller.bump()
            scheduleStrokeReplacement()
        }

        func configureTextEditing(_ textAtPoint: ((CGPoint) -> TextElement?)?, onEdit: ((TextElement) -> Void)?) {
            self.textAtPoint = textAtPoint
            onEditText = onEdit
            let enabled = textAtPoint != nil && onEdit != nil
            if textDoubleTap.isEnabled != enabled { textDoubleTap.isEnabled = enabled }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === pastePress {
                return onPasteSelection != nil && PageSelectionClipboard.hasSelection
            }
            guard gestureRecognizer === textDoubleTap, let page else { return false }
            return textAtPoint?(touch.location(in: page)) != nil
        }

        @objc private func presentPasteMenu(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let page, onPasteSelection != nil,
                  PageSelectionClipboard.hasSelection else { return }
            // A hold to paste is not a handwriting pause. Discard the stroke-recognition baseline
            // before the drawing delegate sees the pasted ink.
            contactNumber &+= 1
            strokeInput = nil
            heldBeforeLift = false
            let config = UIEditMenuConfiguration(identifier: nil, sourcePoint: gesture.location(in: page))
            pasteMenu.presentEditMenu(with: config)
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            guard onPasteSelection != nil, PageSelectionClipboard.hasSelection else { return nil }
            let location = configuration.sourcePoint
            let action = UIAction(title: "粘贴", image: UIImage(systemName: "doc.on.clipboard"),
                                  identifier: UIAction.Identifier("editor.lasso.paste")) { [weak self] _ in
                self?.onPasteSelection?(location)
            }
            return UIMenu(children: [action])
        }

        @objc private func editText(_ gesture: UITapGestureRecognizer) {
            guard let page, let box = textAtPoint?(gesture.location(in: page)) else { return }
            onEditText?(box)
        }

        func configureObservation(_ onShape: ((ShapeElement) -> Void)?, onLassoTrace: (([CGPoint]) -> Void)?,
                                  tool: any PKTool, fingerDrawingEnabled: Bool) {
            onRecognizedShape = onShape
            touchObserver.onLassoTrace = onLassoTrace
            let inking = tool as? PKInkingTool
            let kind = controller.toolState.kind
            let parameters = controller.toolState.penParameters(for: kind)
            let holdAllowedByParameters: Bool
            switch kind {
            case .pencil: holdAllowedByParameters = parameters.drawAndHoldEnabled
            case .marker: holdAllowedByParameters = parameters.straightLineEnabled
            default: holdAllowedByParameters = true
            }
            touchObserver.holdStraightenEnabled = inking != nil && onLassoTrace == nil && holdAllowedByParameters
            touchObserver.reduceLagEnabled = parameters.reduceLag
            if let inking {
                touchObserver.previewInkColor = inking.color
                touchObserver.previewLineWidth = inking.width
            }
            let types = (fingerDrawingEnabled ? [UITouch.TouchType.pencil, .direct] : [.pencil])
                .map { NSNumber(value: $0.rawValue) }
            if eraseGesture.allowedTouchTypes != types { eraseGesture.allowedTouchTypes = types }
            if touchObserver.allowedTouchTypes != types { touchObserver.allowedTouchTypes = types }
            let observesTouches = page?.appliedInitialDrawing == true && (inking != nil || onLassoTrace != nil)
            if touchObserver.isEnabled != observesTouches { touchObserver.isEnabled = observesTouches }
            if inking == nil {
                strokeInput = nil
                heldBeforeLift = false
                pendingHoldLine = nil
            }
        }
    }
}
