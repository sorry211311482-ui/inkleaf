import SwiftUI

/// GoodNotes 风格蓝色「+ 新建」气泡菜单。
///
/// 三个入口沿用原有新建笔记本、新建文件夹与导入逻辑；每个条目先收起气泡，
/// 再由 `LibraryView` 打开对应的弹窗 / 文件选择器，避免 iPad 上多层
/// presentation 同时出现。
struct LibraryNewMenuPopover: View {
    @Environment(\.dismiss) private var dismiss

    var onCreateNotebook: () -> Void
    var onCreateFolder: () -> Void
    var onImport: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新建")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)

            VStack(spacing: 0) {
                row(
                    title: "新建笔记本",
                    subtitle: "从空白纸张开始手写",
                    icon: "book.closed.fill",
                    tint: Color(red: 0.20, green: 0.43, blue: 0.95),
                    identifier: "library.newMenu.notebook",
                    action: onCreateNotebook
                )

                rowDivider

                row(
                    title: "新建文件夹",
                    subtitle: "整理书架中的笔记本",
                    icon: "folder.badge.plus",
                    tint: .orange,
                    identifier: "library.newMenu.folder",
                    action: onCreateFolder
                )

                rowDivider

                row(
                    title: "导入 PDF / Inkleaf 文件",
                    subtitle: "从「文件」中添加现有资料",
                    icon: "square.and.arrow.down",
                    tint: .teal,
                    identifier: "library.newMenu.import",
                    action: onImport
                )
            }
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            }
        }
        .padding(14)
        .frame(width: 300)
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

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 54)
    }

    private func row(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            dismiss()
            // 等 popover 完全收起后再打开 sheet / fileImporter。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                action()
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

#Preview {
    LibraryNewMenuPopover(
        onCreateNotebook: {},
        onCreateFolder: {},
        onImport: {}
    )
    .padding()
}
