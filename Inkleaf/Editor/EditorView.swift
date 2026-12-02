import SwiftUI

/// 编辑器占位页。纸张渲染与书写功能见 feature_list.json 的「编辑器」「书写」部分。
struct EditorView: View {
    let notebook: Notebook

    var body: some View {
        ZStack {
            Color(uiColor: .secondarySystemBackground).ignoresSafeArea()

            VStack(spacing: 12) {
                CoverView(cover: notebook.cover)
                    .frame(width: 120, height: 160)
                Text(notebook.name)
                    .font(.title2.bold())
                Text("纸张：\(notebook.paper.title)")
                    .foregroundStyle(.secondary)
                Text("编辑器将在下一批功能中实现")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .navigationTitle(notebook.name)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("editor.placeholder")
    }
}

#Preview {
    NavigationStack {
        EditorView(notebook: Notebook(name: "示例笔记本"))
    }
}
