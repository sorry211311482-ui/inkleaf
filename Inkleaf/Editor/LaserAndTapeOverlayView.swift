import SwiftUI

enum PageOverlayTool: String, Codable {
    case laser, tape
}

enum LaserStyle: String, CaseIterable {
    case trail, dot
    var title: String { self == .trail ? "轨迹激光" : "光点激光" }
    var icon: String { self == .trail ? "point.bottomleft.forward.to.arrow.triangle.scurvepath" : "dot.circle" }
}

enum LaserHue: String, CaseIterable {
    case red, orange, blue

    var color: Color {
        switch self {
        case .red: return Color(red: 1, green: 0.14, blue: 0.21)
        case .orange: return Color(red: 1, green: 0.50, blue: 0.08)
        case .blue: return Color(red: 0.13, green: 0.49, blue: 1)
        }
    }

    var title: String {
        switch self {
        case .red: return "红色"
        case .orange: return "橙色"
        case .blue: return "蓝色"
        }
    }
}

enum TapeHue: String, CaseIterable {
    case charcoal, blue, rose

    var color: Color {
        switch self {
        case .charcoal: return Color(red: 0.13, green: 0.16, blue: 0.23)
        case .blue: return Color(red: 0.22, green: 0.33, blue: 0.66)
        case .rose: return Color(red: 0.61, green: 0.25, blue: 0.39)
        }
    }

    var title: String {
        switch self {
        case .charcoal: return "炭灰"
        case .blue: return "蓝色"
        case .rose: return "玫瑰色"
        }
    }
}

/// Used for the text preset and the two page overlays. Existing modes keep their original bar.
struct PageToolCapsules<Options: View>: View {
    let controller: CanvasController
    @ViewBuilder var options: () -> Options
    private var layoutSettings = EditorLayoutSettings.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                if layoutSettings.undoRedoOnRight {
                    Color.clear.frame(width: 92, height: 1)
                    Spacer(minLength: 6)
                    optionsCapsule
                    Spacer(minLength: 6)
                    history
                } else {
                    history
                    Spacer(minLength: 6)
                    optionsCapsule
                    Spacer(minLength: 6)
                    Color.clear.frame(width: 92, height: 1)
                }
            }

            HStack(spacing: 8) {
                if layoutSettings.undoRedoOnRight {
                    ScrollView(.horizontal, showsIndicators: false) { optionsCapsule }
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    history
                } else {
                    history
                    ScrollView(.horizontal, showsIndicators: false) { optionsCapsule }
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    private var optionsCapsule: some View {
        options()
            .padding(.horizontal, 10)
            .modifier(OptionsCapsuleStyle())
            .fixedSize()
    }

    private var history: some View {
        HStack(spacing: 4) {
            Button(action: controller.undo) {
                Image(systemName: "arrow.uturn.backward").frame(width: 36, height: 36)
            }
            .disabled(!(controller.revision >= 0 && controller.canUndo))
            .accessibilityLabel("撤销")
            .accessibilityIdentifier("tool.undo")
            .keyboardShortcut("z", modifiers: .command)

            Button(action: controller.redo) {
                Image(systemName: "arrow.uturn.forward").frame(width: 36, height: 36)
            }
            .disabled(!(controller.revision >= 0 && controller.canRedo))
            .accessibilityLabel("重做")
            .accessibilityIdentifier("tool.redo")
            .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        .buttonStyle(.plain)
        .font(.system(size: 17, weight: .medium))
        .padding(.horizontal, 8)
        .modifier(OptionsCapsuleStyle())
    }

    private struct OptionsCapsuleStyle: ViewModifier {
        @Environment(\.colorScheme) private var colorScheme

        private var isDark: Bool { colorScheme == .dark }
        private var primaryInk: Color {
            isDark ? Color.white.opacity(0.90) : Color(red: 0.16, green: 0.18, blue: 0.23)
        }

        func body(content: Content) -> some View {
            content
                .frame(height: 40)
                .foregroundStyle(primaryInk)
                .tint(primaryInk)
                .background {
                    ZStack {
                        if isDark {
                            Capsule().fill(.ultraThinMaterial)
                            Capsule().fill(Color(red: 0.125, green: 0.133, blue: 0.149).opacity(0.82))
                        } else {
                            Capsule().fill(.regularMaterial)
                            Capsule().fill(Color.white.opacity(0.78))
                        }
                    }
                }
                .overlay {
                    if isDark {
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.18), Color.white.opacity(0.07)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.5
                            )
                    } else {
                        Capsule()
                            .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                    }
                }
                .shadow(color: .black.opacity(isDark ? 0.30 : 0.09), radius: 14, y: 5)
        }
    }
}

struct LaserToolOptions: View {
    @Binding var style: LaserStyle
    @Binding var hue: LaserHue
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { GoodNotesChromeMetrics.accent(for: colorScheme) }

    var body: some View {
        HStack(spacing: 8) {
            ForEach(LaserStyle.allCases, id: \.self) { option in
                let active = style == option
                Button { style = option } label: {
                    Label(option.title, systemImage: option.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(active ? (isDark ? .white : accent) : .primary.opacity(0.76))
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(active ? accent.opacity(isDark ? 0.24 : 0.14) : .clear,
                                    in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tool.laser.style.\(option.rawValue)")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Divider().frame(height: 20)
            ForEach(LaserHue.allCases, id: \.self) { option in
                ToolColorDot(color: option.color, title: option.title,
                             identifier: "tool.laser.color.\(option.rawValue)",
                             isSelected: hue == option) { hue = option }
            }
        }
    }
}

struct TapeToolOptions: View {
    @Binding var thickness: CGFloat
    @Binding var hue: TapeHue
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }
    private var accent: Color { GoodNotesChromeMetrics.accent(for: colorScheme) }

    var body: some View {
        HStack(spacing: 5) {
            ForEach([16, 26, 38], id: \.self) { points in
                let active = thickness == CGFloat(points)
                Button { thickness = CGFloat(points) } label: {
                    Text("\(points) pt")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(active ? (isDark ? .white : accent) : .primary.opacity(0.76))
                        .padding(.horizontal, 8)
                        .frame(height: 30)
                        .background(active ? accent.opacity(isDark ? 0.24 : 0.14) : .clear,
                                    in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("tool.tape.width.\(points)")
                .accessibilityAddTraits(active ? .isSelected : [])
            }
            Divider().frame(height: 20)
            ForEach(TapeHue.allCases, id: \.self) { option in
                ToolColorDot(color: option.color, title: option.title,
                             identifier: "tool.tape.color.\(option.rawValue)",
                             isSelected: hue == option) { hue = option }
            }
        }
    }
}

private struct ToolColorDot: View {
    let color: Color
    let title: String
    let identifier: String
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    private var ringColor: Color {
        colorScheme == .dark ? Color.white : Color(red: 0.16, green: 0.18, blue: 0.23)
    }

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color)
                .strokeBorder(ringColor.opacity(isSelected ? 0.92 : 0.28), lineWidth: isSelected ? 2 : 1)
                .frame(width: 19, height: 19)
                .frame(width: 27, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct LaserDrawingSurface: View {
    let style: LaserStyle
    let hue: LaserHue

    @State private var points: [CGPoint] = []
    @State private var opacity = 1.0
    @State private var fade: Task<Void, Never>?
    @GestureState private var dragging = false

    var body: some View {
        Color.clear
            .overlay {
                if !points.isEmpty {
                    Canvas { context, _ in draw(in: context) }
                        .opacity(opacity)
                        .allowsHitTesting(false)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("激光笔光迹")
                        .accessibilityIdentifier("editor.laser.trace")
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { value in
                    if fade != nil {
                        fade?.cancel()
                        fade = nil
                        points = []
                        opacity = 1
                    }
                    if style == .dot {
                        points = [value.location]
                    } else if points.last != value.location {
                        points.append(value.location)
                    }
                }
                .onEnded { _ in fadeTrace() })
            .onChange(of: dragging) { _, value in
                if !value, fade == nil, !points.isEmpty { fadeTrace() }
            }
            .onDisappear { fade?.cancel() }
    }

    private func fadeTrace() {
        fade?.cancel()
        fade = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.5)) { opacity = 0 }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            points = []
            opacity = 1
            fade = nil
        }
    }

    private func draw(in context: GraphicsContext) {
        guard let last = points.last else { return }
        let color = hue.color
        let isDot = style == .dot || points.count == 1
        let path = Path { path in
            if isDot {
                path.addEllipse(in: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6))
            } else {
                path.move(to: points[0])
                for (a, b) in zip(points, points.dropFirst()) {
                    path.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
                }
                path.addLine(to: last)
            }
        }
        context.drawLayer { glow in
            glow.addFilter(.shadow(color: .white.opacity(0.95), radius: 5))
            glow.addFilter(.shadow(color: color.opacity(0.95), radius: 7))
            if isDot { glow.fill(path, with: .color(color)) }
            else { glow.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round)) }
        }
        if isDot {
            context.fill(path, with: .radialGradient(Gradient(colors: [.white, color]),
                         center: last, startRadius: 0, endRadius: 3))
        } else {
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            context.stroke(path, with: .color(.white.opacity(0.72)), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
        }
    }
}

struct TapeDrawingSurface: View {
    let thickness: CGFloat
    let hue: TapeHue
    let onCreate: (TapeElement) -> Void

    @Environment(\.self) private var environment
    @GestureState private var drag: DragGesture.Value?

    var body: some View {
        GeometryReader { geometry in
            Color.clear
                .overlay(alignment: .topLeading) {
                    if let drag {
                        let preview = tape(for: drag, in: geometry.size)
                        TapeStripView(tape: preview)
                            .rotationEffect(preview.angle)
                            .position(preview.center)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 5)
                    .updating($drag) { value, state, _ in state = value }
                    .onEnded { value in
                        let tape = tape(for: value, in: geometry.size)
                        if tape.length >= 6 { onCreate(tape) }
                    })
        }
    }

    private func tape(for value: DragGesture.Value, in size: CGSize) -> TapeElement {
        TapeElement(start: value.startLocation,
                    end: CGPoint(x: min(max(0, value.location.x), size.width),
                                 y: min(max(0, value.location.y), size.height)),
                    thickness: thickness, color: ElementColor(hue.color.resolve(in: environment)))
    }
}

struct TapeStripView: View {
    let tape: TapeElement

    var body: some View {
        Capsule()
            .fill(tape.color.color.opacity(tape.isRevealed ? 0.18 : 0.96))
            .overlay {
                if tape.isRevealed {
                    Capsule().strokeBorder(tape.color.color.opacity(0.8),
                                           style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            .frame(width: tape.length + tape.thickness, height: tape.thickness)
    }
}
