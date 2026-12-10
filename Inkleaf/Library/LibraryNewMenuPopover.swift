import SwiftUI

/// GoodNotes 风格蓝色「+ 新建」多品类气泡菜单。
///
/// 覆盖三大分组：创作文稿（笔记本 / QuickNote 速记 / 无限白板 / 学习闪卡组）、
/// 整理分类（彩色图标文件夹）、拍摄与导入（扫描文稿 / 图像建本 / 导入 PDF 或 Inkleaf）。
struct LibraryNewMenuPopover: View {
    @Environment(\.dismiss) private var dismiss

    var onCreateNotebook: () -> Void
    var onQuickNote: (() -> Void)? = nil
    var onCreateWhiteboard: (() -> Void)? = nil
    var onCreateStudySet: (() -> Void)? = nil
    var onCreateFolder: () -> Void
    var onScanDocument: (() -> Void)? = nil
    var onPhotoNotebook: (() -> Void)? = nil
    var onImportWebpage: (() -> Void)? = nil
    var onImport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("新建")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)

            // 第一组：创作品类
            groupedCard {
                row(
                    title: "新建笔记本",
                    subtitle: "定制立体封面、纸张与横竖方向",
                    icon: "book.closed.fill",
                    tint: Color(red: 0.20, green: 0.43, blue: 0.95),
                    badge: nil,
                    identifier: "library.newMenu.notebook",
                    action: onCreateNotebook
                )

                if let onQuickNote {
                    rowDivider
                    row(
                        title: "QuickNote 速记",
                        subtitle: "免弹窗秒进草稿纸，提笔即写",
                        icon: "bolt.fill",
                        tint: Color(red: 0.96, green: 0.58, blue: 0.12),
                        badge: "秒开",
                        identifier: "library.newMenu.quickNote",
                        action: onQuickNote
                    )
                }

                if let onCreateWhiteboard {
                    rowDivider
                    row(
                        title: "无限白板",
                        subtitle: "无边大画布，适合长公式推导与导图",
                        icon: "infinity",
                        tint: Color(red: 0.46, green: 0.30, blue: 0.92),
                        badge: nil,
                        identifier: "library.newMenu.whiteboard",
                        action: onCreateWhiteboard
                    )
                }

                if let onCreateStudySet {
                    rowDivider
                    row(
                        title: "学习闪卡组",
                        subtitle: "手写问题与答案，一键遮盖自测背定理",
                        icon: "rectangle.stack.fill",
                        tint: Color(red: 0.90, green: 0.28, blue: 0.56),
                        badge: nil,
                        identifier: "library.newMenu.studySet",
                        action: onCreateStudySet
                    )
                }
            }

            // 第二组：文件夹分类
            groupedCard {
                row(
                    title: "新建文件夹",
                    subtitle: "自选学科配色与专属角标分类",
                    icon: "folder.badge.plus",
                    tint: Color(red: 0.14, green: 0.60, blue: 0.88),
                    badge: nil,
                    identifier: "library.newMenu.folder",
                    action: onCreateFolder
                )
            }

            // 第三组：扫描、相册与导入
            groupedCard {
                if let onScanDocument {
                    row(
                        title: "扫描文稿 / 拍照",
                        subtitle: "相机拍板书或讲义，自动裁边转笔记",
                        icon: "doc.viewfinder",
                        tint: Color(red: 0.12, green: 0.68, blue: 0.48),
                        badge: nil,
                        identifier: "library.newMenu.scan",
                        action: onScanDocument
                    )
                    rowDivider
                }

                if let onPhotoNotebook {
                    row(
                        title: "图像建本",
                        subtitle: "从相册多选题目截图或照片合成笔记",
                        icon: "photo.on.rectangle.angled",
                        tint: Color(red: 0.32, green: 0.52, blue: 0.92),
                        badge: nil,
                        identifier: "library.newMenu.photoNotebook",
                        action: onPhotoNotebook
                    )
                    rowDivider
                }

                if let onImportWebpage {
                    row(
                        title: "从网页导入",
                        subtitle: "粘贴链接排版为矢量 PDF 与目录笔记",
                        icon: "globe",
                        tint: Color(red: 0.16, green: 0.52, blue: 0.94),
                        badge: nil,
                        identifier: "library.newMenu.importWebpage",
                        action: onImportWebpage
                    )
                    rowDivider
                }

                row(
                    title: "导入 PDF / Inkleaf 文件",
                    subtitle: "从「文件」中添加现有教材或资料",
                    icon: "square.and.arrow.down",
                    tint: .teal,
                    badge: nil,
                    identifier: "library.newMenu.import",
                    action: onImport
                )
            }
        }
        .padding(13)
        .frame(width: 326)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .presentationCompactAdaptation(.popover)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.newMenu.popover")
    }

    // MARK: - 子视图

    private func groupedCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
        }
        .background(
            Color(uiColor: .secondarySystemGroupedBackground),
            in: RoundedRectangle(cornerRadius: 15, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        }
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 52)
    }

    private func row(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        badge: String?,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            dismiss()
            // 等 popover 完全收起后再打开 sheet / fileImporter / 推入编辑器。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
                action()
            }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 6) {
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let badge {
                            Text(badge)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(tint.opacity(0.16), in: Capsule())
                                .foregroundStyle(tint)
                        }
                    }
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    LibraryNewMenuPopover(
        onCreateNotebook: {},
        onQuickNote: {},
        onCreateWhiteboard: {},
        onCreateStudySet: {},
        onCreateFolder: {},
        onScanDocument: {},
        onPhotoNotebook: {},
        onImport: {}
    )
    .padding()
}
