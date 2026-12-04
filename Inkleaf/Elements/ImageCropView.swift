import SwiftUI

struct ImageCropView: View {
    let image: ImageElement
    let assetURL: URL
    let onSave: (ImageElement) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var crop: CGRect
    @GestureState private var preview: CGRect?

    init(image: ImageElement, assetURL: URL, onSave: @escaping (ImageElement) -> Void) {
        self.image = image
        self.assetURL = assetURL
        self.onSave = onSave
        _crop = State(initialValue: image.visibleCrop)
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let original = image.uncroppedSize
                let factor = min(geometry.size.width / original.width, geometry.size.height / original.height)
                let size = CGSize(width: original.width * factor, height: original.height * factor)
                cropEditor(size: size)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(24)
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("裁剪图片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确认") {
                        onSave(image.cropped(to: crop))
                        dismiss()
                    }
                    .accessibilityIdentifier("editor.image.crop.confirm")
                }
            }
        }
    }

    private func cropEditor(size: CGSize) -> some View {
        let region = (preview ?? crop).applying(CGAffineTransform(scaleX: size.width, y: size.height))
        return ZStack(alignment: .topLeading) {
            ImageAssetView(assetURL: assetURL)
                .accessibilityIdentifier("editor.image.crop.preview")

            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(region)
            }
            .fill(.black.opacity(0.52), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            Rectangle()
                .strokeBorder(.white, lineWidth: 2)
                .frame(width: region.width, height: region.height)
                .contentShape(Rectangle())
                .accessibilityLabel("裁剪区域")
                .accessibilityIdentifier("editor.image.crop.region")
                .gesture(adjust(size: size))
                .position(x: region.midX, y: region.midY)

            ForEach(ImageCorner.allCases, id: \.self) { corner in
                Circle()
                    .fill(.white)
                    .frame(width: 12, height: 12)
                    .shadow(radius: 1)
                    .frame(width: min(36, region.width / 2), height: min(36, region.height / 2))
                    .contentShape(Rectangle())
                    .accessibilityLabel("调整裁剪角点")
                    .accessibilityIdentifier("editor.image.crop.\(corner.rawValue)")
                    .gesture(adjust(size: size, corner: corner))
                    .position(corner.point(in: region))
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "imageCrop")
    }

    private func adjust(size: CGSize, corner: ImageCorner? = nil) -> some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("imageCrop"))
            .updating($preview) { drag, value, _ in
                value = adjusted(drag.translation, size: size, corner: corner)
            }
            .onEnded { drag in
                crop = adjusted(drag.translation, size: size, corner: corner)
            }
    }

    private func adjusted(_ translation: CGSize, size: CGSize, corner: ImageCorner?) -> CGRect {
        guard size.width > 0, size.height > 0 else { return crop }
        let dx = translation.width / size.width
        let dy = translation.height / size.height
        guard let corner else {
            return CGRect(x: min(max(0, crop.minX + dx), 1 - crop.width),
                          y: min(max(0, crop.minY + dy), 1 - crop.height),
                          width: crop.width, height: crop.height)
        }

        let minimumWidth = min(crop.width, 32 / size.width, 0.25)
        let minimumHeight = min(crop.height, 32 / size.height, 0.25)
        let left = corner.isLeft ? min(max(0, crop.minX + dx), crop.maxX - minimumWidth) : crop.minX
        let top = corner.isTop ? min(max(0, crop.minY + dy), crop.maxY - minimumHeight) : crop.minY
        let right = corner.isLeft ? crop.maxX : max(min(1, crop.maxX + dx), crop.minX + minimumWidth)
        let bottom = corner.isTop ? crop.maxY : max(min(1, crop.maxY + dy), crop.minY + minimumHeight)
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
