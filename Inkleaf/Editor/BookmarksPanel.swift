import SwiftUI

/// 书签列表：按添加顺序列出带书签的页面，点击跳转。
struct BookmarksPanel: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    let onSelect: (UUID) -> Void

    private var pages: [Page] { model.bookmarkedPages() }

    var body: some View {
        NavigationStack {
            Group {
                if pages.isEmpty {
                    ContentUnavailableView {
                        Label("还没有书签", systemImage: "bookmark")
                    } description: {
                        Text("在页面工具栏点书签按钮，就能把当前页加入这里。")
                    }
                    .accessibilityIdentifier("bookmarks.empty")
                } else {
                    List {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                            Button {
                                onSelect(page.id)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "bookmark.fill")
                                        .foregroundStyle(.orange)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("第 \(pageNumber(page.id)) 页")
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text(page.template.title)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("bookmarks.entry.\(index + 1)")
                            .accessibilityLabel("书签：第 \(pageNumber(page.id)) 页，\(page.template.title)")
                        }
                    }
                }
            }
            .navigationTitle("书签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func pageNumber(_ pageID: UUID) -> Int {
        (model.index(of: pageID) ?? 0) + 1
    }
}
