import SwiftUI

/// 页面缩略图面板：跳转、拖动排序、复制和删除页面。
struct PagesPanel: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    let onSelect: (UUID) -> Void

    @State private var pendingDelete: Page?
    @State private var dropTarget: UUID?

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
        let isDropTarget = dropTarget == page.id
        return VStack(spacing: 6) {
            Button {
                onSelect(page.id)
                dismiss()
            } label: {
                ZStack {
                    if page.isCoverPage {
                        let customImg = page.customCoverAssetID.flatMap {
                            UIImage(contentsOfFile: model.imageURL(assetID: $0).path)
                        }
                        CoverView(cover: page.coverStyle ?? .forest, customImage: customImg, showsBookPagesEdge: false)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(page.paperFormat.color.surface)
                        PaperBackground(template: page.template, color: page.paperFormat.color, paperSize: page.paperFormat.size)
                    }
                }
                .aspectRatio(page.paperFormat.size.aspectRatio, contentMode: .fit)
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(isCurrent || isDropTarget ? Color.accentColor : Color.secondary.opacity(0.25),
                                      lineWidth: isDropTarget ? 5 : isCurrent ? 3 : 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("第 \(index + 1) 页")
            .accessibilityValue(isCurrent ? "当前页，\(page.template.title)" : page.template.title)
            .accessibilityIdentifier("pages.page.\(index + 1)")
            .accessibilityHint("长按并拖动可调整页面顺序；长按可复制、删除或移动")
            .contextMenu {
                Button {
                    model.duplicatePage(page.id)
                } label: {
                    Label("复制", systemImage: "doc.on.doc")
                }
                .accessibilityIdentifier("pages.menu.duplicate.\(index + 1)")

                Button {
                    model.movePage(from: page.id, toIndex: 0)
                } label: {
                    Label("移到最前", systemImage: "arrow.up.to.line")
                }
                .disabled(index == 0)
                .accessibilityIdentifier("pages.menu.first.\(index + 1)")

                Button {
                    model.movePage(from: page.id, toIndex: model.pages.count - 1)
                } label: {
                    Label("移到最后", systemImage: "arrow.down.to.line")
                }
                .disabled(index == model.pages.count - 1)
                .accessibilityIdentifier("pages.menu.last.\(index + 1)")

                Button(role: .destructive) {
                    pendingDelete = page
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .disabled(model.pages.count <= 1)
                .accessibilityIdentifier("pages.menu.delete.\(index + 1)")
            }
            .draggable(page.id.uuidString)
            .dropDestination(for: String.self) { items, _ in
                guard items.count == 1, let value = items.first, let source = UUID(uuidString: value),
                      source != page.id, model.index(of: source) != nil,
                      let target = model.index(of: page.id) else { return false }
                withAnimation { model.movePage(from: source, toIndex: target) }
                return true
            } isTargeted: { targeted in
                if targeted { dropTarget = page.id }
                else if dropTarget == page.id { dropTarget = nil }
            }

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
