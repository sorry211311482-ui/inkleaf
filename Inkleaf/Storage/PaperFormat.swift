import Foundation

enum PaperSize: String, Codable, CaseIterable, Identifiable {
    case a4, letter, landscapeA4, roll

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: return "A4"
        case .letter: return "Letter"
        case .landscapeA4: return "横向 A4"
        case .roll: return "无限长卷"
        }
    }

    var aspectRatio: CGFloat {
        switch self {
        case .a4, .roll: return 210.0 / 297.0
        case .letter: return 8.5 / 11.0
        case .landscapeA4: return 297.0 / 210.0
        }
    }
}

enum PaperColor: String, Codable, CaseIterable, Identifiable {
    case white, cream, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .white: return "白色"
        case .cream: return "米黄"
        case .dark: return "深色"
        }
    }
}

struct PaperFormat: Codable, Hashable {
    var size: PaperSize = .a4
    var color: PaperColor = .white
}
