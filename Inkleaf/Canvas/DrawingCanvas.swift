import SwiftUI
import Observation
import PencilKit

// MARK: - 工具状态

/// 书写时可用的画笔种类。
enum PenKind: String, CaseIterable, Codable, Identifiable {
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

    var id: String { rawValue }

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

    func inkColor(on paperColor: PaperColor) -> Color {
        guard paperColor == .dark, let rgb = RecentInkColor(color: color),
              rgb.red == 0, rgb.green == 0, rgb.blue == 0 else { return color }
        return .white
    }

    static let defaults: [PenKind: PenSettings] = [
        .pen: PenSettings(color: .black, width: 3),
        .ballpoint: PenSettings(color: .black, width: 2),
        .pencil: PenSettings(color: .init(white: 0.25), width: 4),
        .brush: PenSettings(color: .black, width: 6),
        .marker: PenSettings(color: AppSettings.markerPalette[0].1, width: 18)
    ]

    static func presetWidths(for kind: PenKind) -> [CGFloat] {
        switch kind {
        case .brush: return [3, 6, 12]
        case .pen: return [1.5, 3, 6]
        case .ballpoint: return [1, 2, 4]
        case .pencil: return [2, 4, 8]
        case .marker: return [10, 18, 28]
        }
    }
}

struct FavoritePen: Codable, Identifiable {
    let id: UUID
    let kind: PenKind
    let width: CGFloat
    private let red: Float
    private let green: Float
    private let blue: Float
    private let opacity: Float

    init(kind: PenKind, width: CGFloat, color: Color.Resolved) {
        id = UUID()
        self.kind = kind
        self.width = width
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
    enum Mode {
        case ink, eraser, lasso, transform, shape, text, image, pdfText
    }

    private(set) var kind: PenKind = .pen
    private(set) var mode: Mode = .ink
    private(set) var isAutoShape = true
    private(set) var shapeKind: ShapeKind = .line
    var eraserWidth = EraserSize.medium.width
    var eraserMode: EraserMode = .partial
    var eraseHighlighterOnly = false

    private var modeBeforeEraser: Mode = .ink
    private var previousPen: PenKind = .pen
    private var settings: [PenKind: PenSettings] = PenSettings.defaults

    /// 最近一次选中的书写笔族笔具（钢笔 / 圆珠笔 / 画笔），跨重启保留。
    private(set) var lastSelectedWritingPen: PenKind = .pen

    /// 每支笔的高级参数（笔尖锐度、压力、稳定性等），按笔种独立持久化。
    private var parameters: [PenKind: PenParameters] = PenParameters.defaults

    @ObservationIgnored private let defaults: UserDefaults
    private static var didResetForLaunch = false
    private static let penSettingsKey = "tools.penSettings"
    private static let penParametersKey = "tools.penParameters"
    private static let lastWritingPenKey = "tools.lastSelectedWritingPen"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults === UserDefaults.standard,
           !Self.didResetForLaunch,
           CommandLine.arguments.contains("-resetSettings") {
            Self.didResetForLaunch = true
            defaults.removeObject(forKey: Self.penSettingsKey)
            defaults.removeObject(forKey: Self.penParametersKey)
            defaults.removeObject(forKey: Self.lastWritingPenKey)
        }
        loadSettings()
        loadParameters()
        let writingRaw = defaults.string(forKey: Self.lastWritingPenKey) ?? ""
        lastSelectedWritingPen = PenKind(rawValue: writingRaw)
            .flatMap { PenKind.writingFamilyCases.contains($0) ? $0 : nil } ?? .pen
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

    func update(color: Color, for kind: PenKind) {
        var current = settings(for: kind)
        current.color = color
        settings[kind] = current
        persistSettings()
    }

    func update(width: CGFloat, for kind: PenKind) {
        var current = settings(for: kind)
        current.width = width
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
        case .lasso, .transform, .shape, .text, .image, .pdfText:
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
                width: w
            )
        }
    }

    private func persistSettings() {
        var raw: [String: [String: Double]] = [:]
        for (kind, pen) in settings {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            guard UIColor(pen.color).getRed(&r, green: &g, blue: &b, alpha: &a) else { continue }
            raw[kind.rawValue] = [
                "r": Double(r), "g": Double(g), "b": Double(b),
                "a": Double(a), "w": Double(pen.width)
            ]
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

    func select(_ pen: PenKind) {
        if kind != pen {
            previousPen = kind
            kind = pen
        }
        if pen.isWritingFamily {
            lastSelectedWritingPen = pen
            defaults.set(pen.rawValue, forKey: Self.lastWritingPenKey)
        }
        mode = .ink
    }

    func select(_ favorite: FavoritePen) {
        settings[favorite.kind] = PenSettings(color: favorite.color, width: favorite.width)
        select(favorite.kind)
    }

    func selectAutoShape() {
        isAutoShape = true
        mode = .shape
    }

    func selectShape(_ kind: ShapeKind) {
        isAutoShape = false
        shapeKind = kind
        mode = .shape
    }

    func select(_ nextMode: Mode) {
        if nextMode == .eraser && mode != .eraser {
            modeBeforeEraser = mode
        }
        mode = nextMode
    }

    func restoreAfterAutoErase() {
        if mode == .eraser { select(modeBeforeEraser) }
    }

    func toggleEraser() {
        select(mode == .eraser ? modeBeforeEraser : .eraser)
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
        let area = footprint(from: start, to: end)
        let areaBounds = area.boundingBoxOfPath
        var changed = false
        var strokes: [PKStroke] = []
        for stroke in drawing.strokes {
            guard areaBounds.intersects(stroke.renderBounds),
                  mode != .highlighterOnly || stroke.ink.inkType == .marker else {
                strokes.append(stroke)
                continue
            }
            let replacement: [PKStroke]?
            if #available(iOS 27.0, *) {
                replacement = eraseWithPencilKit(stroke, from: start, to: end, in: area)
            } else {
                replacement = eraseWithMask(stroke, in: area)
            }
            if let replacement {
                changed = true
                strokes.append(contentsOf: replacement)
            } else {
                strokes.append(stroke)
            }
        }
        guard changed else { return nil }
        var updated = drawing
        updated.strokes = strokes
        return updated
    }

    private func footprint(from start: CGPoint, to end: CGPoint) -> CGPath {
        if start == end {
            return CGPath(ellipseIn: CGRect(x: start.x - width / 2, y: start.y - width / 2,
                                           width: width, height: width), transform: nil)
        }
        let line = CGMutablePath()
        line.move(to: start)
        line.addLine(to: end)
        return line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    @available(iOS 27.0, *)
    private func eraseWithPencilKit(_ stroke: PKStroke, from start: CGPoint, to end: CGPoint,
                                    in area: CGPath) -> [PKStroke]? {
        // Give PencilKit a path that covers the area, then clip it to the exact cursor footprint.
        let points = [start, end].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) * 0.01,
                          size: CGSize(width: width * 2, height: width * 2),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date())
        let original = PKDrawing(strokes: [stroke])
        let remaining = original.erasingPath(path, mask: UIBezierPath(cgPath: area)).strokes
        // The new drawing itself has a different identity even if it contains the same ink.
        if remaining.count == 1, let unchanged = remaining.first,
           unchanged.id == stroke.id, unchanged.mask?.cgPath == stroke.mask?.cgPath {
            return nil
        }
        return mode == .partial ? remaining : []
    }

    // On iPadOS 17–26, clip the same footprint out of PencilKit's pre-transform stroke mask.
    func eraseWithMask(_ stroke: PKStroke, in area: CGPath) -> [PKStroke]? {
        let region = stroke.renderBounds.intersection(area.boundingBoxOfPath).integral
        guard !region.isEmpty else { return nil }
        // A stroke's renderBounds can encompass a lot of blank paper. Check the actual ink
        // in the small candidate region before deleting a whole stroke or adding a mask.
        let image = PKDrawing(strokes: [stroke]).literalImage(from: region, scale: 1)
        let rgba = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ink = image.cgImage,
              let context = CGContext(data: nil, width: ink.width, height: ink.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: rgba),
              let buffer = context.data else { return nil }
        var toBitmap = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -region.minX, ty: region.maxY)
        guard let bitmapArea = area.copy(using: &toBitmap) else { return nil }
        context.addPath(bitmapArea)
        context.clip()
        context.draw(ink, in: CGRect(origin: .zero, size: region.size))
        let pixels = buffer.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * context.height)
        let hitsInk = (0..<context.height).contains { row in
            let rowStart = row * context.bytesPerRow
            return (0..<context.width).contains { pixels[rowStart + $0 * 4 + 3] > 0 }
        }
        guard hitsInk else { return nil }
        guard mode == .partial else { return [] }

        var inverse = stroke.transform.inverted()
        let renderBounds = CGPath(rect: stroke.renderBounds, transform: nil)
        guard let cut = area.copy(using: &inverse),
              let mask = stroke.mask?.cgPath ?? renderBounds.copy(using: &inverse) else { return nil }
        return mask.subtracting(cut).componentsSeparated().compactMap { component in
            let result = PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform,
                                  mask: UIBezierPath(cgPath: component), randomSeed: stroke.randomSeed)
            return result.renderBounds.isEmpty ? nil : result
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
    /// Apple Pencil 双击回调（第二代及 Apple Pencil Pro）。
    /// 放在 onDrawingChanged 之前，保证尾随闭包绑定到 onDrawingChanged。
    var onPencilTap: (() -> Void)? = nil
    /// Apple Pencil Pro 捏压回调（参数为笔尖在窗口坐标中的位置，可能为 nil）。
    var onPencilSqueeze: ((CGPoint?) -> Void)? = nil
    var onRecognizedShape: ((ShapeElement) -> Void)? = nil
    var onLassoTrace: (([CGPoint]) -> Void)? = nil
    var textAtPoint: ((CGPoint) -> TextElement?)? = nil
    var onEditText: ((TextElement) -> Void)? = nil
    var onPasteSelection: ((CGPoint) -> Void)? = nil
    /// 高亮专用橡皮：只擦除荧光笔笔迹。
    var highlightEraserActive: Bool = false
    var eraserWidth = EraserSize.medium.width
    /// 当前画笔线型（纯色 / 虚线 / 点线）。
    var activeStrokeStyle: InkStrokeStyle = .solid
    /// 当前笔种的高级参数快照：确保滑块或开关变更时触发 updateUIView 同步 touchObserver。
    var penParameters: PenParameters = PenParameters()
    let onDrawingChanged: (PKDrawing) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller, onPencilChanged: onPencilTap, onDrawingChanged: onDrawingChanged)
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
        view.drawing = initialDrawing
        page.appliedInitialDrawing = drawingLoaded
        view.delegate = context.coordinator
        context.coordinator.page = page
        view.addGestureRecognizer(context.coordinator.touchObserver)
        view.addGestureRecognizer(context.coordinator.textDoubleTap)
        view.drawingGestureRecognizer.require(toFail: context.coordinator.textDoubleTap)
        view.addGestureRecognizer(context.coordinator.pastePress)
        page.addInteraction(context.coordinator.pasteMenu)
        view.drawingGestureRecognizer.require(toFail: context.coordinator.pastePress)
        page.addGestureRecognizer(context.coordinator.eraseGesture)
        context.coordinator.onPencilSqueeze = onPencilSqueeze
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
        context.coordinator.activeStrokeStyle = activeStrokeStyle
        context.coordinator.configureObservation(onRecognizedShape, onLassoTrace: onLassoTrace,
                                                 tool: tool, fingerDrawingEnabled: fingerDrawingEnabled)
        page.viewport = viewport
        viewport.register(page)
        page.setAdjustmentEnabled(adjustsSelection, controller: controller)
        page.setViewportZoom(viewportZoom)

        if #available(iOS 12.1, *) {
            let interaction = UIPencilInteraction()
            interaction.delegate = context.coordinator
            page.addInteraction(interaction)
            context.coordinator.pencilInteraction = interaction
        }
        view.disableInteractiveZoom()
        return page
    }

    func updateUIView(_ page: PageDrawingView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onDrawingChanged = onDrawingChanged
        let view = page.canvas
        if drawingLoaded, !page.appliedInitialDrawing {
            view.drawing = initialDrawing
            page.appliedInitialDrawing = true
        }
        coordinator.configureTool(tool, highlightEraserActive: highlightEraserActive,
                                  eraserWidth: eraserWidth, usesCustomLasso: onLassoTrace != nil)
        page.setAdjustmentEnabled(adjustsSelection, controller: controller)
        page.setViewportZoom(viewportZoom)
        let policy: PKCanvasViewDrawingPolicy = fingerDrawingEnabled ? .anyInput : .pencilOnly
        if view.drawingPolicy != policy {
            view.drawingPolicy = policy
        }
        coordinator.onPencilChanged = onPencilTap
        coordinator.onPencilSqueeze = onPencilSqueeze
        coordinator.onPasteSelection = onPasteSelection
        coordinator.configureTextEditing(textAtPoint, onEdit: onEditText)
        coordinator.activeStrokeStyle = activeStrokeStyle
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
        var appliedInitialDrawing = false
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
            addSubview(canvas)
            eraserCursor.accessibilityIdentifier = "canvas.eraserCursor"
            addSubview(eraserCursor)
        }

        required init?(coder: NSCoder) { nil }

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
            if !enabled {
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

    final class Coordinator: NSObject, PKCanvasViewDelegate, UIPencilInteractionDelegate, UIGestureRecognizerDelegate,
                             UIEditMenuInteractionDelegate {
        var onPencilChanged: (() -> Void)?
        var onDrawingChanged: (PKDrawing) -> Void
        weak var pencilInteraction: UIPencilInteraction?
        weak var page: PageDrawingView?
        var onPasteSelection: ((CGPoint) -> Void)?
        var onPencilSqueeze: ((CGPoint?) -> Void)?
        private var eraser: PageEraser?
        private var lastErasePoint: CGPoint?
        private var hoverIsActive = false
        private var isUsingTool = false
        private var markerBaseline: PKDrawing?
        private var markerLifted = false
        private var eraseStartDrawing: PKDrawing?
        private let controller: CanvasController
        private var onRecognizedShape: ((ShapeElement) -> Void)?
        private var recognitionBaseline: PKDrawing?
        private var strokeStartBaseline: PKDrawing?
        /// 笔触后处理基线：落笔前整页 drawing，用于安全替换刚落下的单条笔触。
        private var strokePostProcessBaseline: PKDrawing?
        private var strokePostProcessSuppressed = false
        private var contactNumber = 0
        private var heldBeforeLift = false
        private var pendingHoldLine: (start: CGPoint, end: CGPoint)?
        private var strokeToolEnded = false
        var activeStrokeStyle: InkStrokeStyle = .solid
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
                recognitionBaseline = page?.canvas.drawing
                heldBeforeLift = false
                pendingHoldLine = nil
            }
            observer.onLift = { [weak self] straightLine, held in
                guard let self else { return }
                pendingHoldLine = straightLine
                heldBeforeLift = held
                if held || straightLine != nil {
                    recognizeIfReady()
                } else {
                    recognitionBaseline = nil
                }
            }
            return observer
        }()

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

        @available(iOS 17.5, *)
        func pencilInteraction(
            _ interaction: UIPencilInteraction,
            didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
        ) {
            guard squeeze.phase == .ended else { return }
            // hoverPose.location 位于画布视图坐标系；转换为窗口坐标，供编辑器把
            // 快捷工具盘安全地放在笔尖附近。
            let location = squeeze.hoverPose.flatMap { pose -> CGPoint? in
                guard let page else { return nil }
                return page.convert(pose.location, to: nil)
            }
            onPencilSqueeze?(location)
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
                finishErase(in: page)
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
            if eraseGesture.isEnabled != customErase { eraseGesture.isEnabled = customErase }
            let usesNativeGesture = !customErase && !usesCustomLasso
            if canvas.drawingGestureRecognizer.isEnabled != usesNativeGesture {
                canvas.drawingGestureRecognizer.isEnabled = usesNativeGesture
            }
        }

        @objc func handleHover(_ gesture: UIHoverGestureRecognizer) {
            guard let page, lastErasePoint == nil else { return }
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
            isUsingTool = true
            page?.hideCursor()
            let inking = canvasView.tool as? PKInkingTool
            markerBaseline = inking?.inkType == .marker && AppSettings.shared.highlighterStraightLine
                ? canvasView.drawing : nil
            strokeStartBaseline = inking != nil && activeStrokeStyle != .solid ? canvasView.drawing : nil
            strokePostProcessSuppressed = inking == nil || activeStrokeStyle != .solid
            strokePostProcessBaseline = strokePostProcessSuppressed ? nil : canvasView.drawing
            markerLifted = false
            strokeToolEnded = false
            controller.canvas = canvasView
            controller.bump()
        }

        func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
            isUsingTool = false
            page?.hideCursor()
            markerLifted = markerBaseline != nil
            // 停留拉直、封闭图形识别或荧光笔直线会替换整条笔触，需跳过通用后处理。
            let suppressPostProcess = heldBeforeLift || pendingHoldLine != nil || markerBaseline != nil
            strokeToolEnded = true
            fitFinishedMarker(in: canvasView)
            recognizeIfReady()
            applyPatternIfNeeded(in: canvasView)
            if suppressPostProcess || strokePostProcessSuppressed {
                strokePostProcessBaseline = nil
            } else {
                applyStrokePostProcessing(in: canvasView)
            }
        }

        /// 按当前笔种与 `PenParameters` 对刚落下的单条笔触执行后处理（稳定性 / 压感 / 收锋 / 降延迟）。
        private func applyStrokePostProcessing(in canvas: PKCanvasView) {
            guard let before = strokePostProcessBaseline else { return }
            defer { strokePostProcessBaseline = nil }
            guard let toolState = controller.toolState,
                  let pen = canvas.tool as? PKInkingTool else { return }
            let kind = toolState.kind
            guard pen.inkType == kind.inkType else { return }
            let parameters = toolState.penParameters(for: kind)
            let strokes = canvas.drawing.strokes
            guard strokes.count == before.strokes.count + 1,
                  let last = strokes.last,
                  let processed = StrokePostProcessor.processed(last, kind: kind, parameters: parameters)
            else { return }

            let contact = contactNumber
            // 延迟到 PencilKit 提交自身撤销操作之后再替换，保证一步撤销。
            DispatchQueue.main.async { [weak self, weak canvas] in
                guard let self, let canvas, contactNumber == contact,
                      sameStrokes(canvas.drawing.strokes, strokes),
                      let undo = canvas.undoManager, undo.canUndo,
                      !undo.isUndoing, !undo.isRedoing else { return }
                undo.undo()
                guard sameStrokes(canvas.drawing.strokes, before.strokes) else {
                    if undo.canRedo { undo.redo() }
                    return
                }
                var updated = before
                updated.strokes.append(processed)
                page?.applyAdjustment(updated, actionName: "笔触后处理")
            }
        }

        private func fitFinishedMarker(in canvas: PKCanvasView) {
            guard markerLifted, let before = markerBaseline else { return }
            let strokes = canvas.drawing.strokes
            guard strokes.count == before.strokes.count + 1, let last = strokes.last else { return }
            markerBaseline = nil
            guard let line = HighlighterLine.fitted(last) else { return }
            // Defer until PencilKit commits its own undo operation.
            DispatchQueue.main.async { [weak self, weak canvas] in
                guard let self, let canvas, sameStrokes(canvas.drawing.strokes, strokes) else { return }
                var updated = canvas.drawing
                updated.strokes[strokes.count - 1] = line
                guard let undo = canvas.undoManager, undo.canUndo,
                      !undo.isUndoing, !undo.isRedoing else { return }
                undo.undo()
                guard sameStrokes(canvas.drawing.strokes, before.strokes) else {
                    if undo.canRedo { undo.redo() }
                    return
                }
                page?.applyAdjustment(updated, actionName: "绘制荧光直线")
            }
        }

        @objc func handleErase(_ gesture: UILongPressGestureRecognizer) {
            guard let page, let eraser, gesture.isEnabled else { return }
            let point = gesture.location(in: page)
            switch gesture.state {
            case .began:
                controller.canvas = page.canvas
                hoverIsActive = false
                lastErasePoint = point
                fallthrough
            case .changed, .ended:
                guard let lastErasePoint else { return }
                if gesture.state == .ended || !page.bounds.contains(point) {
                    page.hideCursor()
                } else {
                    page.showCursor(at: point, width: eraser.width)
                }
                if let updated = eraser.apply(to: page.canvas.drawing, from: lastErasePoint, to: point) {
                    if eraseStartDrawing == nil { eraseStartDrawing = page.canvas.drawing }
                    page.canvas.drawing = updated
                }
                self.lastErasePoint = point
                if gesture.state == .ended {
                    finishErase(in: page)
                    if AppSettings.shared.eraserAutoDeselect {
                        controller.toolState?.restoreAfterAutoErase()
                    }
                }
            case .cancelled, .failed:
                finishErase(in: page)
            default:
                page.hideCursor()
            }
        }

        private func finishErase(in page: PageDrawingView) {
            lastErasePoint = nil
            page.hideCursor()
            if let before = eraseStartDrawing {
                let undo = page.canvas.undoManager
                undo?.registerUndo(withTarget: page) { page in
                    page.applyAdjustment(before, actionName: "擦除笔迹")
                }
                undo?.setActionName("擦除笔迹")
                controller.bump()
            }
            eraseStartDrawing = nil
        }

        func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
            fitFinishedMarker(in: canvasView)
            page?.drawingDidChange()
            onDrawingChanged(canvasView.drawing)
            controller.bump()
            recognizeIfReady()
            applyPatternIfNeeded(in: canvasView)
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
            recognitionBaseline = nil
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
            let kind = controller.toolState?.kind
            let parameters = controller.toolState.map { $0.penParameters(for: $0.kind) }
            let holdAllowedByParameters: Bool
            switch kind {
            case .pencil?: holdAllowedByParameters = parameters?.drawAndHoldEnabled ?? true
            case .marker?: holdAllowedByParameters = parameters?.straightLineEnabled ?? true
            default: holdAllowedByParameters = true
            }
            touchObserver.holdStraightenEnabled = inking != nil && onLassoTrace == nil && holdAllowedByParameters
            touchObserver.reduceLagEnabled = parameters?.reduceLag ?? false
            if let inking {
                touchObserver.previewInkColor = inking.color
                touchObserver.previewLineWidth = inking.width
            }
            let types = (fingerDrawingEnabled ? [UITouch.TouchType.pencil, .direct] : [.pencil])
                .map { NSNumber(value: $0.rawValue) }
            if eraseGesture.allowedTouchTypes != types { eraseGesture.allowedTouchTypes = types }
            if touchObserver.allowedTouchTypes != types { touchObserver.allowedTouchTypes = types }
            let observesTouches = inking != nil || onShape != nil || onLassoTrace != nil
            if touchObserver.isEnabled != observesTouches { touchObserver.isEnabled = observesTouches }
            if inking == nil && onShape == nil {
                recognitionBaseline = nil
                heldBeforeLift = false
                pendingHoldLine = nil
            }
        }

        private func applyPatternIfNeeded(in canvas: PKCanvasView) {
            guard strokeToolEnded, activeStrokeStyle != .solid,
                  pendingHoldLine == nil, !heldBeforeLift,
                  let before = strokeStartBaseline,
                  let pen = canvas.tool as? PKInkingTool else { return }
            let strokes = canvas.drawing.strokes
            guard strokes.count == before.strokes.count + 1,
                  sameStrokes(strokes.dropLast(), before.strokes),
                  let last = strokes.last else { return }
            strokeStartBaseline = nil
            strokeToolEnded = false
            let dashed = DashedInkStroke.sliced(last, style: activeStrokeStyle, width: pen.width)
            guard dashed.count > 1 else { return }
            DispatchQueue.main.async { [weak self, weak canvas] in
                guard let self, let canvas, sameStrokes(canvas.drawing.strokes, strokes),
                      let undo = canvas.undoManager, undo.canUndo,
                      !undo.isUndoing, !undo.isRedoing else { return }
                undo.undo()
                guard sameStrokes(canvas.drawing.strokes, before.strokes) else {
                    if undo.canRedo { undo.redo() }
                    return
                }
                var updated = before
                updated.strokes.append(contentsOf: dashed)
                page?.applyAdjustment(updated, actionName: activeStrokeStyle.title)
            }
        }

        private func recognizeIfReady() {
            guard (heldBeforeLift || pendingHoldLine != nil),
                  let before = recognitionBaseline,
                  let canvas = page?.canvas else { return }
            let drawing = canvas.drawing
            let strokes = drawing.strokes
            guard strokes.count == before.strokes.count + 1 else { return }
            let lineOverride = pendingHoldLine
            let wasHeld = heldBeforeLift
            recognitionBaseline = nil
            heldBeforeLift = false
            pendingHoldLine = nil
            strokeStartBaseline = nil

            guard sameStrokes(strokes.dropLast(), before.strokes),
                  let stroke = strokes.last,
                  let pen = canvas.tool as? PKInkingTool else { return }

            let contact = contactNumber
            // 优先：若落笔末端停顿触发了直线拉直，直接生成带原笔墨质感（及虚线/点线样式）的笔直 PKStroke，支持橡皮擦与一步撤销。
            if let lineOverride,
               let straightStroke = StraightInkStroke.fitted(stroke, start: lineOverride.start, end: lineOverride.end) {
                let replacement = DashedInkStroke.sliced(straightStroke, style: activeStrokeStyle, width: pen.width)
                DispatchQueue.main.async { [weak self, weak canvas] in
                    guard let self, let canvas, contactNumber == contact,
                          sameStrokes(canvas.drawing.strokes, strokes),
                          let undo = canvas.undoManager, undo.canUndo,
                          !undo.isUndoing, !undo.isRedoing, undo.groupingLevel <= 1 else { return }
                    undo.undo()
                    if sameStrokes(canvas.drawing.strokes, before.strokes) {
                        var updated = before
                        updated.strokes.append(contentsOf: replacement)
                        page?.applyAdjustment(updated, actionName: "停留拉直")
                    } else if undo.canRedo {
                        undo.redo()
                    }
                }
                return
            }

            // 其次：封闭图形（矩形 / 椭圆 / 三角形）停顿拟合。
            guard wasHeld, let shape = ShapeFitter.fit(stroke, lineWidth: pen.width) else { return }
            DispatchQueue.main.async { [weak self, weak canvas] in
                guard let self, let canvas, contactNumber == contact, sameStrokes(canvas.drawing.strokes, strokes),
                      let onRecognizedShape, let undo = canvas.undoManager, undo.canUndo,
                      !undo.isUndoing, !undo.isRedoing, undo.groupingLevel <= 1 else { return }
                undo.undo()
                if sameStrokes(canvas.drawing.strokes, before.strokes) {
                    onRecognizedShape(shape)
                } else if undo.canRedo {
                    undo.redo()
                }
            }
        }

        private func sameStrokes(_ left: some Collection<PKStroke>, _ right: some Collection<PKStroke>) -> Bool {
            left.count == right.count && zip(left, right).allSatisfy { first, second in
                first.randomSeed == second.randomSeed && first.path.creationDate == second.path.creationDate
                    && first.path.count == second.path.count && first.transform == second.transform
                    && first.ink.inkType == second.ink.inkType && first.ink.color == second.ink.color
            }
        }
    }
}
