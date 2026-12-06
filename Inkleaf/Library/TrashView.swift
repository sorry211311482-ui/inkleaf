import SwiftUI

/// 「最近删除」页面：恢复或永久删除笔记本。
struct TrashView: View {
    @Environment(LibraryModel.self) private var library
    /// 嵌入书架左侧分类栏右侧时，不再重复声明导航标题。
    var embedded: Bool = false
    @State private var pendingPermanentDelete: TrashedNotebook?
    @State private var showingEmptyConfirm = false

    var body: some View {
        Group {
            if embedded {
                trashContent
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
                Text("删除于 \(item.deletedAt.formatted(.dateTime.month().day().hour().minute()))")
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
