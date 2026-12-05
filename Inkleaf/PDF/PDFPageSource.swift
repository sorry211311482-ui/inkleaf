import Foundation

/// PDF 页面来源：记录原 PDF 资源与页码，以及该页在原文档中的显示尺寸。
///
/// PDF 原件存放在笔记本的 `assets/<assetID>.pdf`，页面本身只保存引用，
/// 因此导入不会修改或复制每一页的位图，200 页以上也只需要一份 PDF 数据。
struct PDFPageSource: Codable, Hashable {
    /// `assets/<assetID>.pdf` 中的资源 ID。
    var assetID: UUID
    /// PDF 中的页码，从 0 开始。
    var pageIndex: Int
    /// 页面显示宽度（PDF 点，已考虑页面旋转）。
    var pageWidth: CGFloat
    /// 页面显示高度（PDF 点，已考虑页面旋转）。
    var pageHeight: CGFloat

    init(assetID: UUID, pageIndex: Int, pageWidth: CGFloat, pageHeight: CGFloat) {
        self.assetID = assetID
        self.pageIndex = pageIndex
        self.pageWidth = pageWidth
        self.pageHeight = pageHeight
    }

    /// 页面按原文档比例的宽度 / 高度。
    var aspectRatio: CGFloat {
        guard pageHeight > 0 else { return 1 }
        return pageWidth / pageHeight
    }
}
