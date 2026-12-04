import ImageIO
import SwiftUI

struct ImageElement: Codable, Hashable, Identifiable {
    var id = UUID()
    let assetID: UUID
    var frame: CGRect
    var rotation: CGFloat?

    var angle: CGFloat { rotation ?? 0 }
    var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }

    func point(x: CGFloat, y: CGFloat) -> CGPoint {
        let offset = CGPoint(x: x, y: y).applying(CGAffineTransform(rotationAngle: angle))
        return CGPoint(x: center.x + offset.x, y: center.y + offset.y)
    }

    static func preview(from source: CGImageSource, maximumSize: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSize
        ] as CFDictionary)
    }
}

struct PageImageView: View {
    let image: ImageElement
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
        .frame(width: image.frame.width, height: image.frame.height)
        .rotationEffect(.radians(image.angle))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("图片")
        .accessibilityIdentifier("page.image.\(image.id.uuidString)")
        .position(x: image.frame.midX, y: image.frame.midY)
        .task(id: assetURL) {
            let image = await Task.detached(priority: .userInitiated) { () -> CGImage? in
                guard let source = CGImageSourceCreateWithURL(assetURL as CFURL, nil) else { return nil }
                return ImageElement.preview(from: source, maximumSize: 3072)
            }.value
            if !Task.isCancelled { preview = image }
        }
    }
}
