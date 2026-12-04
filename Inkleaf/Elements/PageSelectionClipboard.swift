import PencilKit
import UIKit

struct PageSelectionClipboard: Codable {
    private static let type = "com.example.inkleaf.page-selection"

    let bounds: CGRect
    let elements: [PageElement]
    let drawing: Data
    let assets: [UUID: Data]

    static var hasSelection: Bool {
        UIPasteboard.general.contains(pasteboardTypes: [type])
    }

    static func copy(_ selection: PageLassoSelection, imageURL: (UUID) -> URL) throws {
        var assets: [UUID: Data] = [:]
        for element in selection.elements {
            if case .image(let image) = element, assets[image.assetID] == nil {
                assets[image.assetID] = try Data(contentsOf: imageURL(image.assetID))
            }
        }
        let allStrokes = selection.drawing.strokes
        let copiedInk = PKDrawing(strokes: selection.strokes.map { allStrokes[$0] })
        let payload = Self(bounds: selection.bounds, elements: selection.elements,
                           drawing: copiedInk.dataRepresentation(), assets: assets)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        UIPasteboard.general.setItems([[type: try encoder.encode(payload)]], options: [.localOnly: true])
    }

    static func read() throws -> Self? {
        guard let data = UIPasteboard.general.data(forPasteboardType: type) else { return nil }
        return try PropertyListDecoder().decode(Self.self, from: data)
    }
}
