import SwiftUI

struct ImageTransformPreview {
    let pageID: UUID
    let image: ImageElement
}

struct ImageSelectionView: View {
    let image: ImageElement
    let display: ImageElement
    let pageID: UUID
    let pageSize: CGSize
    let isSelected: Bool
    let preview: GestureState<ImageTransformPreview?>
    let onSelect: () -> Void
    let onChange: (ImageElement) -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            target
                .frame(width: display.frame.width, height: display.frame.height)
                .accessibilityLabel("选取图片")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("editor.image.\(image.id.uuidString)")
                .rotationEffect(.radians(display.angle))
                .position(display.center)

            if isSelected {
                ForEach(Corner.allCases, id: \.self) { corner in
                    Circle()
                        .fill(.tint)
                        .frame(width: 12, height: 12)
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                        .accessibilityLabel("缩放图片")
                        .accessibilityIdentifier("editor.image.resize.\(corner.rawValue)")
                        .gesture(transform { resized($0, corner: corner) })
                        .position(corner.position(in: display))
                }

                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.tint)
                    .frame(width: 28, height: 28)
                    .background(.background, in: Circle())
                    .overlay(Circle().strokeBorder(.tint))
                    .frame(width: 38, height: 38)
                    .contentShape(Rectangle())
                    .accessibilityLabel("旋转图片")
                    .accessibilityIdentifier("editor.image.rotate")
                    .gesture(transform(rotated))
                    .position(rotationHandle)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    @ViewBuilder private var target: some View {
        if isSelected {
            Rectangle()
                .strokeBorder(Color.accentColor, lineWidth: 2)
                .contentShape(Rectangle())
                .gesture(transform(moved))
                .simultaneousGesture(TapGesture().onEnded { onSelect() })
        } else {
            Button(action: onSelect) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func transform(_ apply: @escaping (DragGesture.Value) -> ImageElement) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named(pageID))
            .updating(preview) { value, state, _ in
                state = ImageTransformPreview(pageID: pageID, image: apply(value))
            }
            .onEnded { onChange(apply($0)) }
    }

    private func moved(_ drag: DragGesture.Value) -> ImageElement {
        var updated = image
        let bounds = CGRect(origin: .zero, size: image.frame.size).applying(CGAffineTransform(rotationAngle: image.angle))
        let marginX = min(bounds.width, pageSize.width) / 2
        let marginY = min(bounds.height, pageSize.height) / 2
        let x = min(max(marginX, image.center.x + drag.translation.width), pageSize.width - marginX)
        let y = min(max(marginY, image.center.y + drag.translation.height), pageSize.height - marginY)
        updated.frame.origin = CGPoint(x: x - image.frame.width / 2, y: y - image.frame.height / 2)
        return updated
    }

    private var rotationHandle: CGPoint {
        let point = display.point(x: 0, y: -display.frame.height / 2 - 28)
        let marginX = min(20, pageSize.width / 2)
        let marginY = min(20, pageSize.height / 2)
        return CGPoint(x: min(max(marginX, point.x), pageSize.width - marginX),
                       y: min(max(marginY, point.y), pageSize.height - marginY))
    }

    private func resized(_ drag: DragGesture.Value, corner: Corner) -> ImageElement {
        let moving = corner.position(in: image)
        let diagonal = CGPoint(x: 2 * (moving.x - image.center.x), y: 2 * (moving.y - image.center.y))
        let distanceSquared = diagonal.x * diagonal.x + diagonal.y * diagonal.y
        guard distanceSquared > 0 else { return image }

        let growth = (drag.translation.width * diagonal.x + drag.translation.height * diagonal.y) / distanceSquared
        let longestSide = max(image.frame.width, image.frame.height)
        let minimum = min(1, 44 / longestSide)
        let maximum = max(1, max(pageSize.width, pageSize.height) / longestSide)
        let scale = min(max(1 + growth, minimum), maximum)
        let center = CGPoint(x: image.center.x + (scale - 1) * diagonal.x / 2,
                             y: image.center.y + (scale - 1) * diagonal.y / 2)
        let width = image.frame.width * scale
        let height = image.frame.height * scale

        var updated = image
        updated.frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        return updated
    }

    private func rotated(_ drag: DragGesture.Value) -> ImageElement {
        let center = image.center
        let start = atan2(drag.startLocation.y - center.y, drag.startLocation.x - center.x)
        let end = atan2(drag.location.y - center.y, drag.location.x - center.x)
        var updated = image
        updated.rotation = (image.angle + end - start).truncatingRemainder(dividingBy: 2 * .pi)
        return updated
    }

    private enum Corner: String, CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight

        func position(in image: ImageElement) -> CGPoint {
            let left = self == .topLeft || self == .bottomLeft
            let top = self == .topLeft || self == .topRight
            return image.point(x: image.frame.width / (left ? -2 : 2),
                               y: image.frame.height / (top ? -2 : 2))
        }
    }
}
