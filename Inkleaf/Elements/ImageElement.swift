import ImageIO
import SwiftUI

struct ImageElement: Codable, Hashable, Identifiable {
    static let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)

    var id = UUID()
    let assetID: UUID
    var frame: CGRect
    var rotation: CGFloat?
    var crop: CGRect?

    var angle: CGFloat { rotation ?? 0 }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
    var visibleCrop: CGRect {
        guard let bounded = crop?.intersection(Self.fullCrop), !bounded.isEmpty else { return Self.fullCrop }
        return bounded
    }
    var uncroppedSize: CGSize {
        CGSize(width: frame.width / visibleCrop.width, height: frame.height / visibleCrop.height)
    }

    func point(x: CGFloat, y: CGFloat) -> CGPoint {
        let offset = CGPoint(x: x, y: y).applying(CGAffineTransform(rotationAngle: angle))
        return CGPoint(x: center.x + offset.x, y: center.y + offset.y)
    }

    func cropped(to selection: CGRect) -> ImageElement {
        guard selection != visibleCrop else { return self }
        let original = uncroppedSize
        let center = point(x: (selection.midX - visibleCrop.midX) * original.width,
                           y: (selection.midY - visibleCrop.midY) * original.height)
        let width = selection.width * original.width
        let height = selection.height * original.height
        var updated = self
        updated.crop = selection == Self.fullCrop ? nil : selection
        updated.frame = CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        return updated
    }

    static func preview(from source: CGImageSource, maximumSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSize
        ] as CFDictionary)
    }
}

enum ImageCorner: String, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    var isLeft: Bool { self == .topLeft || self == .bottomLeft }
    var isTop: Bool { self == .topLeft || self == .topRight }

    func point(in rect: CGRect) -> CGPoint {
        CGPoint(x: isLeft ? rect.minX : rect.maxX, y: isTop ? rect.minY : rect.maxY)
    }

    func position(in image: ImageElement) -> CGPoint {
        let corner = point(in: image.frame)
        return image.point(x: corner.x - image.center.x, y: corner.y - image.center.y)
    }
}

struct PageImageView: View {
    let image: ImageElement
    let assetURL: URL

    var body: some View {
        let crop = image.visibleCrop
        let size = image.uncroppedSize
        ImageAssetView(assetURL: assetURL)
            .frame(width: size.width, height: size.height)
            .offset(x: -crop.minX * size.width, y: -crop.minY * size.height)
            .frame(width: image.frame.width, height: image.frame.height, alignment: .topLeading)
            .clipped()
            .rotationEffect(.radians(image.angle))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("图片")
            .accessibilityIdentifier("page.image.\(image.id.uuidString)")
            .position(image.center)
    }
}

struct ImageAssetView: View {
    let assetURL: URL
    @State private var preview: CGImage?

    var body: some View {
        Group {
            if let preview {
                Image(decorative: preview, scale: 1)
                    .resizable()
            } else {
                Color.clear
            }
        }
        .task(id: assetURL) {
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(assetURL as CFURL, nil) else { return nil }
                return ImageElement.preview(from: source, maximumSize: 3072)
            }.value
            if !Task.isCancelled { preview = image }
        }
    }
}
