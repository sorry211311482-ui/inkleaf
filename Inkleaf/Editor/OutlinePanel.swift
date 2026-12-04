import SwiftUI

/// 大纲面板：列出设置了标题的页面，点击跳转。
struct OutlinePanel: View {
    @Bindable var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    let onSelect: (UUID) -> Void

    private var entries: [Page] { model.outlineEntries() }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView {
                        Label("大纲还是空的", systemImage: "list.bullet.indent")
                    } description: {
                        Text("在当前页选择“添加到大纲”并输入标题，就能在这里跳转。")
                    }
                    .accessibilityIdentifier("outline.empty")
                } else {
                    List {
                        ForEach(Array(entries.enumerated()), id: \.element.id) { index, page in
                            Button {
                                onSelect(page.id)
                                dismiss()
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "text.book.closed")
                                        .foregroundStyle(.tint)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(page.title ?? "")
                                            .font(.headline)
                                            .foregroundStyle(.primary)
                                        Text("第 \(pageNumber(page.id)) 页 · \(page.template.title)")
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
                            .accessibilityIdentifier("outline.entry.\(index + 1)")
                            .accessibilityLabel("\(page.title ?? "")，第 \(pageNumber(page.id)) 页")
                        }
                    }
                }
            }
            .navigationTitle("大纲")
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

/// 输入页面大纲标题。
struct OutlineTitleSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    let onSave: (String?) -> Void

    init(title: String, onSave: @escaping (String?) -> Void) {
        _title = State(initialValue: title)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题", text: $title)
                        .accessibilityIdentifier("outline.titleField")
                } header: {
                    Text("大纲标题")
                } footer: {
                    Text("留空并保存会把这一页移出大纲。")
                }
            }
            .navigationTitle("添加到大纲")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(title)
                        dismiss()
                    }
                    .accessibilityIdentifier("outline.save")
                }
            }
        }
        .presentationDetents([.medium])
    }
}

