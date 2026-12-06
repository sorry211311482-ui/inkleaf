import SwiftUI

/// Nonmodal tool settings keep neighboring toolbar controls and the canvas available.
struct ToolSlotPopoverView: View {
    enum Content {
        case width(Binding<CGFloat>, ClosedRange<CGFloat>, Color)
        case color(Binding<Color>)
    }

    let title: String
    let detail: String?
    let content: Content
    var choosePen: ((PenKind) -> Void)? = nil
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("完成", action: dismiss)
            }
            if let choosePen {
                HStack {
                    ForEach(PenKind.allCases) { pen in
                        Button {
                            choosePen(pen)
                        } label: {
                            Image(systemName: pen.systemImage)
                                .frame(width: 38, height: 32)
                        }
                        .accessibilityLabel(pen.title)
                    }
                }
            }
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            switch content {
            case let .width(width, range, color):
                HStack {
                    Capsule().fill(color).frame(height: width.wrappedValue)
                        .frame(maxWidth: .infinity, minHeight: range.upperBound)
                    Text("\(width.wrappedValue, specifier: "%g") pt").monospacedDigit()
                }
                Slider(value: width, in: range, step: 0.5)
                    .accessibilityLabel("笔粗")
                    .accessibilityIdentifier("tool.slot.widthSlider")
            case let .color(color):
                HStack {
                    ForEach(AppSettings.markerPalette, id: \.0) { entry in
                        Button {
                            color.wrappedValue = entry.1
                        } label: {
                            Circle().fill(entry.1).frame(width: 30, height: 30)
                        }
                        .accessibilityLabel(entry.0)
                    }
                }
                ColorPalette(selected: color.wrappedValue) { color.wrappedValue = $0 }
            }
        }
        .padding(14)
        .frame(width: 328)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.18), radius: 7, y: 3)
    }
}
