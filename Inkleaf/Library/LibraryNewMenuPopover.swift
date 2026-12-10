import SwiftUI

/// GoodNotes 6 现代简洁风格「+ 新建」气泡菜单。
///
/// 上半区为 2×2 高频快捷创建网格（新建笔记本 / QuickNote / 无限白板 / 学习闪卡组），
/// 下半区为清爽单行工具与导入列表（新建文件夹 / 扫描文稿 / 图像建本 / 从网页导入 / 导入文件）。
struct LibraryNewMenuPopover: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var onCreateNotebook: () -> Void
    var onQuickNote: (() -> Void)? = nil
    var onCreateWhiteboard: (() -> Void)? = nil
    var onCreateStudySet: (() -> Void)? = nil
    var onCreateFolder: () -> Void
    var onScanDocument: (() -> Void)? = nil
    var onPhotoNotebook: (() -> Void)? = nil
    var onImportWebpage: (() -> Void)? = nil
    var onImport: () -> Void

    private struct QuickTileItem: Identifiable {
        let id: String
        let title: String
        let icon: String
        let action: () -> Void
    }

    private struct ListActionItem: Identifiable {
        let id: String
        let title: String
        let icon: String
        let action: () -> Void
    }

    private var accentTint: Color {
        colorScheme == .dark
            ? Color(red: 0.42, green: 0.69, blue: 1.0)
            : Color(red: 0.14, green: 0.45, blue: 0.95)
    }

    private var hairlineColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.08)
    }

    private var tileSurface: Color {
        colorScheme == .dark ? Color.white.opacity(0.065) : Color.black.opacity(0.038)
    }

    private var quickTiles: [QuickTileItem] {
        var items: [QuickTileItem] = [
            QuickTileItem(
                id: "library.newMenu.notebook",
                title: "新建笔记本",
                icon: "book.closed",
                action: onCreateNotebook
            )
        ]
        if let onQuickNote {
            items.append(
                QuickTileItem(
                    id: "library.newMenu.quickNote",
                    title: "QuickNote",
                    icon: "bolt",
                    action: onQuickNote
                )
            )
        }
        if let onCreateWhiteboard {
            items.append(
                QuickTileItem(
                    id: "library.newMenu.whiteboard",
                    title: "无限白板",
                    icon: "infinity",
                    action: onCreateWhiteboard
                )
            )
        }
        if let onCreateStudySet {
            items.append(
                QuickTileItem(
                    id: "library.newMenu.studySet",
                    title: "学习闪卡组",
                    icon: "rectangle.stack",
                    action: onCreateStudySet
                )
            )
        }
        return items
    }

    private var listActions: [ListActionItem] {
        var items: [ListActionItem] = [
            ListActionItem(
                id: "library.newMenu.folder",
                title: "新建文件夹",
                icon: "folder.badge.plus",
                action: onCreateFolder
            )
        ]
        if let onScanDocument {
            items.append(
                ListActionItem(
                    id: "library.newMenu.scan",
                    title: "扫描文稿",
                    icon: "doc.viewfinder",
                    action: onScanDocument
                )
            )
        }
        if let onPhotoNotebook {
            items.append(
                ListActionItem(
                    id: "library.newMenu.photoNotebook",
                    title: "图像建本",
                    icon: "photo.on.rectangle.angled",
                    action: onPhotoNotebook
                )
            )
        }
        if let onImportWebpage {
            items.append(
                ListActionItem(
                    id: "library.newMenu.importWebpage",
                    title: "从网页导入",
                    icon: "globe",
                    action: onImportWebpage
                )
            )
        }
        items.append(
            ListActionItem(
                id: "library.newMenu.import",
                title: "导入文件",
                icon: "square.and.arrow.down",
                action: onImport
            )
        )
        return items
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // 上半区：2×2 现代快捷创建网格
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ],
                spacing: 10
            ) {
                ForEach(quickTiles) { item in
                    quickTile(item)
                }
            }

            Rectangle()
                .fill(hairlineColor)
                .frame(height: 0.5)
                .padding(.horizontal, 2)

            // 下半区：清爽单行分组列表
            VStack(spacing: 2) {
                ForEach(listActions) { item in
                    listRow(item)
                }
            }
        }
        .padding(14)
        .frame(width: 308)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(hairlineColor, lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.28 : 0.10), radius: 18, x: 0, y: 8)
        .presentationCompactAdaptation(.popover)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.newMenu.popover")
    }

    // MARK: - 子视图

    private func trigger(_ action: @escaping () -> Void) {
        dismiss()
        // 等 popover 完全收起后再打开 sheet / fileImporter / 推入编辑器。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            action()
        }
    }

    private func quickTile(_ item: QuickTileItem) -> some View {
        Button {
            trigger(item.action)
        } label: {
            VStack(spacing: 8) {
                Image(systemName: item.icon)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(accentTint)
                    .frame(height: 24)

                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.88)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 76)
            .background(tileSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(hairlineColor.opacity(0.85), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(NewMenuSoftPressStyle(cornerRadius: 13))
        .accessibilityIdentifier(item.id)
    }

    private func listRow(_ item: ListActionItem) -> some View {
        Button {
            trigger(item.action)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.icon)
                    .font(.system(size: 15.5, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, alignment: .center)

                Text(item.title)
                    .font(.system(size: 14.5, weight: .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 40)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(NewMenuSoftPressStyle(cornerRadius: 10, showsHighlightFill: true))
        .accessibilityIdentifier(item.id)
    }
}

private struct NewMenuSoftPressStyle: ButtonStyle {
    var cornerRadius: CGFloat
    var showsHighlightFill: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if showsHighlightFill && configuration.isPressed {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                }
            }
            .scaleEffect(configuration.isPressed ? 0.985 : 1.0)
            .opacity(configuration.isPressed && !showsHighlightFill ? 0.82 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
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
        onImportWebpage: {},
        onImport: {}
    )
    .padding()
}
