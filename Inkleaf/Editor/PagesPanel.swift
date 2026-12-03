import SwiftUI

/// 页面缩略图面板：跳转、复制、删除页面。
struct PagesPanel: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    let onSelect: (UUID) -> Void

    @State private var pendingDelete: Page?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 16)], spacing: 18) {
                    ForEach(Array(model.pages.enumerated()), id: \.element.id) { index, page in
                        cell(page: page, index: index)
                    }
                }
                .padding(16)
            }
            .navigationTitle("页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .alert(
                "删除第 \(pendingDelete.flatMap { model.index(of: $0.id).map { $0 + 1 } } ?? 1) 页？",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                )
            ) {
                Button("取消", role: .cancel) { pendingDelete = nil }
                Button("删除", role: .destructive) {
                    if let page = pendingDelete { model.deletePage(page.id) }
                    pendingDelete = nil
                }
                .accessibilityIdentifier("page.delete.confirm")
            } message: {
                Text("这一页的手写内容会一起删除。")
            }
        }
    }

    private func cell(page: Page, index: Int) -> some View {
        let isCurrent = model.currentPageID == page.id
        return VStack(spacing: 6) {
            Button {
                onSelect(page.id)
                dismiss()
            } label: {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(page.paperFormat.color.surface)
                    PaperBackground(template: page.template, color: page.paperFormat.color)
                }
                .aspectRatio(page.paperFormat.size.aspectRatio, contentMode: .fit)
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isCurrent ? Color.accentColor : Color.secondary.opacity(0.25),
                                      lineWidth: isCurrent ? 3 : 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("pages.page.\(index + 1)")

            HStack(spacing: 8) {
                Text("第 \(index + 1) 页")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 0)

                Button {
                    model.duplicatePage(page.id)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption)
                }
                .accessibilityIdentifier("pages.duplicate.\(index + 1)")

                Button {
                    pendingDelete = page
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
                .disabled(model.pages.count <= 1)
                .accessibilityIdentifier("pages.delete.\(index + 1)")
            }
        }
    }
}
