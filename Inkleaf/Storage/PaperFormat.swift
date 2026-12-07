import Foundation
import CoreGraphics

enum PaperSize: String, Codable, CaseIterable, Identifiable {
    case a4
    case landscapeA4
    case b5
    case landscapeB5
    case letter
    case landscapeLetter
    case roll
    case whiteboard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4: return "A4"
        case .landscapeA4: return "横向 A4"
        case .b5: return "Goodnotes 标准 (B5)"
        case .landscapeB5: return "横向标准 (B5)"
        case .letter: return "Letter"
        case .landscapeLetter: return "横向 Letter"
        case .roll: return "无限长卷"
        case .whiteboard: return "无限白板"
        }
    }

    var shortTitle: String {
        switch self {
        case .a4, .landscapeA4: return "A4"
        case .b5, .landscapeB5: return "标准 B5"
        case .letter, .landscapeLetter: return "Letter"
        case .roll: return "长卷"
        case .whiteboard: return "白板"
        }
    }

    var isLandscape: Bool {
        switch self {
        case .landscapeA4, .landscapeB5, .landscapeLetter, .whiteboard:
            return true
        case .a4, .b5, .letter, .roll:
            return false
        }
    }

    /// 切换纵/横向时对应的配对尺寸。
    func withOrientation(landscape: Bool) -> PaperSize {
        switch self {
        case .a4, .landscapeA4:
            return landscape ? .landscapeA4 : .a4
        case .b5, .landscapeB5:
            return landscape ? .landscapeB5 : .b5
        case .letter, .landscapeLetter:
            return landscape ? .landscapeLetter : .letter
        case .roll, .whiteboard:
            return self
        }
    }

    var aspectRatio: CGFloat {
        switch self {
        case .a4, .roll: return 210.0 / 297.0
        case .landscapeA4: return 297.0 / 210.0
        case .b5: return 176.0 / 250.0
        case .landscapeB5: return 250.0 / 176.0
        case .letter: return 8.5 / 11.0
        case .landscapeLetter: return 11.0 / 8.5
        case .whiteboard: return 4.0 / 3.0
        }
    }

    /// 以 PDF 点（72 dpi）计的基准纸张宽度，用于按真实物理毫米比例计算横线与方格间距。
    var canonicalWidthPoints: CGFloat {
        switch self {
        case .a4, .roll: return 595.28
        case .landscapeA4: return 841.89
        case .b5: return 515.91
        case .landscapeB5: return 728.50
        case .letter: return 612.0
        case .landscapeLetter: return 792.0
        case .whiteboard: return 1200.0
        }
    }
}

enum PaperColor: String, Codable, CaseIterable, Identifiable {
    case cream
    case white
    case sage
    case softGray
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .white: return "白色"
        case .cream: return "护眼米黄"
        case .sage: return "豆沙绿"
        case .softGray: return "柔和浅灰"
        case .dark: return "暗夜黑"
        }
    }
}

struct PaperFormat: Codable, Hashable {
    var size: PaperSize = .a4
    var color: PaperColor = .white
}
