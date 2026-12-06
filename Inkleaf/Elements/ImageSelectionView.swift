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
                ForEach(ImageCorner.allCases, id: \.self) { corner in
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

    /// 对齐 GoodNotes：拖拽任意角点时严格围绕图片固定中心点等比缩放，不拉伸变形、不偏移中心，且不超出页面边界。
    static func centerScaled(_ image: ImageElement, corner: ImageCorner,
                             translation: CGSize, pageSize: CGSize) -> ImageElement {
        let moving = corner.position(in: image)
        let offset = CGPoint(x: moving.x - image.center.x, y: moving.y - image.center.y)
        let initialRadius = hypot(offset.x, offset.y)
        guard initialRadius > 0 else { return image }

        let currentOffset = CGPoint(x: offset.x + translation.width, y: offset.y + translation.height)
        let rawScale = hypot(currentOffset.x, currentOffset.y) / initialRadius
        let shortestSide = max(1, min(image.frame.width, image.frame.height))
        let minimum = min(1, 48 / shortestSide)
        let maxWidthScale = pageSize.width / max(1, image.frame.width)
        let maxHeightScale = pageSize.height / max(1, image.frame.height)
        let maximum = max(1, min(maxWidthScale, maxHeightScale))
        let scale = min(max(rawScale, minimum), maximum)

        let center = image.center
        let width = image.frame.width * scale
        let height = image.frame.height * scale

        var updated = image
        updated.frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        return updated
    }

    private func resized(_ drag: DragGesture.Value, corner: ImageCorner) -> ImageElement {
        Self.centerScaled(image, corner: corner, translation: drag.translation, pageSize: pageSize)
    }

    private func rotated(_ drag: DragGesture.Value) -> ImageElement {
        let center = image.center
        let start = atan2(drag.startLocation.y - center.y, drag.startLocation.x - center.x)
        let end = atan2(drag.location.y - center.y, drag.location.x - center.x)
        var updated = image
        updated.rotation = (image.angle + end - start).truncatingRemainder(dividingBy: 2 * .pi)
        return updated
    }

}
