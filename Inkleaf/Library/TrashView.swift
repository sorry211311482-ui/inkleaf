import SwiftUI

/// 「最近删除」页面：恢复或永久删除笔记本。
struct TrashView: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.colorScheme) private var colorScheme
    /// 嵌入书架左侧分类栏右侧时，不再重复声明导航标题。
    var embedded: Bool = false
    /// 侧边栏折叠态下展示顶部展开按钮的回调。
    var onExpandSidebar: (() -> Void)? = nil
    /// 折叠态下在最近删除页顶栏切换回其它分类的回调。
    var onSelectSection: ((LibrarySidebarSection) -> Void)? = nil
    /// 折叠态下在最近删除页顶栏打开设置的回调。
    var onOpenSettings: (() -> Void)? = nil
    @State private var pendingPermanentDelete: TrashedNotebook?
    @State private var showingEmptyConfirm = false

    var body: some View {
        Group {
            if embedded {
                VStack(spacing: 0) {
                    if onExpandSidebar != nil {
                        embeddedCollapsedHeader
                    }
                    trashContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                trashContent
                    .navigationTitle("最近删除")
                    .navigationBarTitleDisplayMode(.inline)
            }
        }
        .toolbar {
            if !library.trash.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("清空", role: .destructive) {
                        showingEmptyConfirm = true
                    }
                    .accessibilityIdentifier("trash.emptyAll")
                }
            }
        }
        .alert("清空最近删除？", isPresented: $showingEmptyConfirm) {
            Button("取消", role: .cancel) {}
            Button("全部永久删除", role: .destructive) { library.emptyTrash() }
        } message: {
            Text("此操作不可撤销。")
        }
        .alert(
            "永久删除“\(pendingPermanentDelete?.notebook.name ?? "")”？",
            isPresented: Binding(
                get: { pendingPermanentDelete != nil },
                set: { if !$0 { pendingPermanentDelete = nil } }
            )
        ) {
            Button("取消", role: .cancel) { pendingPermanentDelete = nil }
            Button("永久删除", role: .destructive) {
                if let item = pendingPermanentDelete {
                    library.permanentlyDelete(id: item.id)
                }
                pendingPermanentDelete = nil
            }
        } message: {
            Text("此操作不可撤销。")
        }
    }

    private var embeddedCollapsedHeader: some View {
        HStack(spacing: 12) {
            if let onExpandSidebar {
                Button(action: onExpandSidebar) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.78))
                        .frame(width: 32, height: 32)
                        .background(
                            Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
                            in: Circle()
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("展开侧边栏")
                .accessibilityIdentifier("library.sidebar.toggle")
            }

            Text("最近删除")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 0)

            if onSelectSection != nil || onOpenSettings != nil {
                Menu {
                    if let onSelectSection {
                        Button("文稿", systemImage: "folder") { onSelectSection(.documents) }
                        Button("收藏夹", systemImage: "star") { onSelectSection(.favorites) }
                    }
                    if let onOpenSettings {
                        Divider()
                        Button("设置", systemImage: "gearshape", action: onOpenSettings)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.82))
                        .frame(width: 34, height: 34)
                        .background(Color.primary.opacity(0.055), in: Circle())
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                        .contentShape(Circle())
                }
                .accessibilityLabel("分类与设置")
                .accessibilityIdentifier("trash.collapsed.menu")
                .tint(Color.primary)
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var trashContent: some View {
        Group {
            if library.trash.isEmpty {
                ContentUnavailableView(
                    "最近删除为空",
                    systemImage: "trash",
                    description: Text("删除的笔记本会在这里保留 \(LibraryModel.trashRetentionDays) 天。")
                )
                .accessibilityIdentifier("trash.empty")
            } else {
                List {
                    Section {
                        ForEach(library.trash) { item in
                            row(item)
                        }
                    } footer: {
                        Text("删除的笔记本最多保留 \(LibraryModel.trashRetentionDays) 天，到期后自动清除。")
                    }
                }
            }
        }
    }

    private func row(_ item: TrashedNotebook) -> some View {
        HStack(spacing: 14) {
            CoverView(cover: item.notebook.cover)
                .frame(width: 44, height: 58)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.notebook.name)
                    .font(.headline)
                Text("删除于 \(LibraryDateFormatter.string(from: item.deletedAt))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("恢复") {
                library.restore(id: item.id)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("trash.restore.\(item.notebook.name)")

            Button(role: .destructive) {
                pendingPermanentDelete = item
            } label: {
                Image(systemName: "xmark.bin")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("trash.delete.\(item.notebook.name)")
        }
        .padding(.vertical, 4)
    }
}
