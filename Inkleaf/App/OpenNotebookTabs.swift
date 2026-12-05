import Observation
import SwiftUI

/// 编辑器顶部多笔记本标签状态。跨书架打开路径共享。
@Observable
final class OpenNotebookTabs {
    private(set) var openNotebooks: [Notebook] = []
    private(set) var activeNotebookID: UUID?

    var activeNotebook: Notebook? {
        guard let activeNotebookID else { return nil }
        return openNotebooks.first { $0.id == activeNotebookID }
    }

    /// 打开笔记本；已打开时只切换为活跃标签，不重复添加。
    func open(_ notebook: Notebook) {
        if let index = openNotebooks.firstIndex(where: { $0.id == notebook.id }) {
            openNotebooks[index] = notebook
        } else {
            openNotebooks.append(notebook)
        }
        activeNotebookID = notebook.id
    }

    func select(_ id: UUID) {
        guard openNotebooks.contains(where: { $0.id == id }) else { return }
        activeNotebookID = id
    }

    /// 关闭标签；关闭当前标签时自动切到右侧相邻标签，没有则退到左侧。
    func close(_ id: UUID) {
        guard let index = openNotebooks.firstIndex(where: { $0.id == id }) else { return }
        openNotebooks.remove(at: index)
        guard activeNotebookID == id else { return }
        if openNotebooks.indices.contains(index) {
            activeNotebookID = openNotebooks[index].id
        } else {
            activeNotebookID = openNotebooks.last?.id
        }
    }

    /// 与书架同步：更新重命名/页面数，并移除已删除笔记本。
    func sync(with notebooks: [Notebook]) {
        let byID = Dictionary(uniqueKeysWithValues: notebooks.map { ($0.id, $0) })
        openNotebooks = openNotebooks.compactMap { byID[$0.id] }
        if let activeNotebookID, !openNotebooks.contains(where: { $0.id == activeNotebookID }) {
            self.activeNotebookID = openNotebooks.first?.id
        }
    }
}

/// 从书架打开编辑器的导航值，携带搜索/内容命中时的初始页与查询。
struct EditorRoute: Hashable {
    var notebook: Notebook
    var initialPageID: UUID?
    var initialSearchQuery: String?

    init(notebook: Notebook, initialPageID: UUID? = nil, initialSearchQuery: String? = nil) {
        self.notebook = notebook
        self.initialPageID = initialPageID
        self.initialSearchQuery = initialSearchQuery
    }
}

/// 标签式编辑器宿主：只保留一个 EditorView，切换标签时以 notebook.id 重建，
/// 旧编辑器 onDisappear 先保存，新编辑器自动恢复 lastOpenedPageID。
struct EditorHostView: View {
    let route: EditorRoute
    var onBackToLibrary: () -> Void

    @Environment(OpenNotebookTabs.self) private var tabs
    @State private var didRegister = false

    var body: some View {
        Group {
            if let notebook = tabs.activeNotebook,
               didRegister || notebook.id == route.notebook.id {
                EditorView(
                    notebook: notebook,
                    initialPageID: notebook.id == route.notebook.id ? route.initialPageID : nil,
                    initialSearchQuery: notebook.id == route.notebook.id ? route.initialSearchQuery : nil,
                    onBackToLibrary: onBackToLibrary
                )
                .id(notebook.id)
            } else {
                Color.clear
            }
        }
        .onAppear {
            guard !didRegister else { return }
            didRegister = true
            tabs.open(route.notebook)
        }
        .onChange(of: tabs.openNotebooks) { _, notebooks in
            if notebooks.isEmpty { onBackToLibrary() }
        }
    }
}
