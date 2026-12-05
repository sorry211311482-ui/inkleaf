import SwiftUI

/// GoodNotes 风格「分享和导出」气泡卡片。
///
/// 独立于 `EditorView` 与 `EditorMoreMenuView`，方便导出相关能力并行演进。
/// 每个导出项先收起气泡，再在下一轮主循环触发导出，避免 iPad 上
/// popover 与系统分享面板同时展示造成冲突。
struct EditorSharePopoverView: View {
    @Environment(\.dismiss) private var dismiss

    let notebookName: String
    let pageNumber: Int
    let pageCount: Int

    var onExportPDFCurrent: () -> Void
    var onExportImageCurrent: () -> Void
    var onExportPDFAll: () -> Void
    var onExportNative: () -> Void
    var onPrint: () -> Void

    private var subtitle: String {
        "\(notebookName) · 第 \(pageNumber) / \(pageCount) 页"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            group(title: "导出当前页") {
                shareRow(
                    title: "导出 PDF（当前页）",
                    subtitle: "仅导出第 \(pageNumber) 页为高清矢量 PDF",
                    icon: "doc.richtext",
                    tint: .red,
                    identifier: "editor.export.pdfCurrent",
                    action: onExportPDFCurrent
                )
                divider
                shareRow(
                    title: "导出图片（当前页）",
                    subtitle: "保存当前页为高清 PNG 图片",
                    icon: "photo",
                    tint: .blue,
                    identifier: "editor.export.imageCurrent",
                    action: onExportImageCurrent
                )
            }

            group(title: "全部导出") {
                shareRow(
                    title: "导出 PDF（全部页面）",
                    subtitle: "合并全部 \(pageCount) 页为单个 PDF 文档",
                    icon: "doc.on.doc",
                    tint: .orange,
                    identifier: "editor.export.pdfAll",
                    action: onExportPDFAll
                )
                divider
                shareRow(
                    title: "导出 Inkleaf 文件",
                    subtitle: "保留可编辑笔迹、元素与原 PDF 的备份包",
                    icon: "shippingbox",
                    tint: .teal,
                    identifier: "editor.export.native",
                    action: onExportNative
                )
            }

            group(title: "打印") {
                shareRow(
                    title: "打印",
                    subtitle: "通过隔空打印输出全部页面",
                    icon: "printer",
                    tint: .indigo,
                    identifier: "editor.export.print",
                    action: onPrint
                )
            }
        }
        .padding(16)
        .frame(width: 310)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .presentationCompactAdaptation(.popover)
    }

    // MARK: 页眉

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 11))

            VStack(alignment: .leading, spacing: 2) {
                Text("分享和导出")
                    .font(.headline)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("editor.share.header")
    }

    // MARK: 分组

    private func group<Content: View>(title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            VStack(spacing: 0, content: content)
                .background(Color(uiColor: .tertiarySystemFill).opacity(0.55),
                            in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(Color.primary.opacity(0.06))
                }
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private var divider: some View {
        Divider().padding(.leading, 54)
    }

    // MARK: 导出项

    private func shareRow(title: String, subtitle: String, icon: String, tint: Color,
                          identifier: String, action: @escaping () -> Void) -> some View {
        Button {
            perform(action)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.quaternary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    /// 先收起气泡，再触发导出，让系统分享面板从编辑器中干净地弹出。
    private func perform(_ action: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.async(execute: action)
    }
}
