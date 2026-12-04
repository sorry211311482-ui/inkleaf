import Foundation
import ImageIO
import UniformTypeIdentifiers

enum DroppedImageData {
    static func load(from providers: [NSItemProvider], completion: @escaping (Data?) -> Void) -> Bool {
        for provider in providers {
            if let type = provider.registeredContentTypes.first(where: { $0.conforms(to: .image) }) {
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in completion(data) }
                return true
            }
        }

        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
            let decodedURL = (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil, isAbsolute: true) }
            guard let url = (item as? URL) ?? decodedURL, url.isFileURL else {
                completion(nil)
                return
            }
            let startedAccess = url.startAccessingSecurityScopedResource()
            defer {
                if startedAccess { url.stopAccessingSecurityScopedResource() }
            }
            guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                  CGImageSourceGetCount(source) > 0 else {
                completion(nil)
                return
            }
            completion(try? Data(contentsOf: url))
        }
        return true
    }
}
