import Observation
import SwiftUI

/// 编辑器顶部多笔记本标签状态。跨书架打开路径共享。
@Observable
final class OpenNotebookTabs {
    private(set) var openNotebooks: [Notebook] = []
    private(set) var activeNotebookID: UUID?
    /// 各标签独立的轻量阅读位置（仅存页 ID、缩放与页内归一化锚点，不常驻视图/画布）。
    private(set) var readingPositions: [UUID: NotebookReadingPosition] = [:]
    /// 各标签独立的 PDF 跳转返回历史栈。
    private(set) var jumpHistories: [UUID: PDFJumpHistory] = [:]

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
        readingPositions.removeValue(forKey: id)
        jumpHistories.removeValue(forKey: id)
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
        let openIDs = Set(openNotebooks.map(\.id))
        readingPositions = readingPositions.filter { openIDs.contains($0.key) }
        jumpHistories = jumpHistories.filter { openIDs.contains($0.key) }
        if let activeNotebookID, !openNotebooks.contains(where: { $0.id == activeNotebookID }) {
            self.activeNotebookID = openNotebooks.first?.id
        }
    }

    // MARK: - 阅读位置恢复

    func readingPosition(for notebookID: UUID) -> NotebookReadingPosition? {
        readingPositions[notebookID]
    }

    func saveReadingPosition(_ position: NotebookReadingPosition, for notebookID: UUID) {
        readingPositions[notebookID] = position
    }

    func clearReadingPosition(for notebookID: UUID) {
        readingPositions.removeValue(forKey: notebookID)
    }

    // MARK: - PDF 跳转返回历史

    func canJumpBack(for notebookID: UUID, validPageIDs: Set<UUID>) -> Bool {
        jumpHistories[notebookID]?.canGoBack(validPageIDs: validPageIDs) ?? false
    }

    func jumpBackCount(for notebookID: UUID, validPageIDs: Set<UUID>) -> Int {
        jumpHistories[notebookID]?.validCount(validPageIDs: validPageIDs) ?? 0
    }

    func pushJumpOrigin(_ position: NotebookReadingPosition, for notebookID: UUID) {
        var history = jumpHistories[notebookID] ?? PDFJumpHistory()
        history.push(position)
        jumpHistories[notebookID] = history
    }

    @discardableResult
    func popJumpOrigin(for notebookID: UUID, validPageIDs: Set<UUID>) -> NotebookReadingPosition? {
        guard var history = jumpHistories[notebookID] else { return nil }
        let popped = history.popValid(validPageIDs: validPageIDs)
        if history.isEmpty {
            jumpHistories.removeValue(forKey: notebookID)
        } else {
            jumpHistories[notebookID] = history
        }
        return popped
    }

    func pruneJumpHistory(for notebookID: UUID, validPageIDs: Set<UUID>) {
        guard var history = jumpHistories[notebookID] else { return }
        history.prune(validPageIDs: validPageIDs)
        if history.isEmpty {
            jumpHistories.removeValue(forKey: notebookID)
        } else {
            jumpHistories[notebookID] = history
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

    var hasExplicitTarget: Bool {
        initialPageID != nil || initialSearchQuery != nil
    }

    /// 仅在首次按该路由进入且尚未切离目标标签时，按显式目标页/搜索词进入；
    /// 随后的普通标签切换恢复各标签各自的阅读位置。
    func shouldApplyExplicitTarget(for notebookID: UUID, hasSwitchedTab: Bool) -> Bool {
        !hasSwitchedTab && notebookID == notebook.id && hasExplicitTarget
    }
}

/// 标签式编辑器宿主：只保留一个 EditorView，切换标签时以 notebook.id 重建，
/// 旧编辑器先保存文档与轻量阅读位置，新编辑器在布局可用后恢复自己的进度。
struct EditorHostView: View {
    let route: EditorRoute
    var onBackToLibrary: () -> Void

    @Environment(OpenNotebookTabs.self) private var tabs
    @State private var didRegister = false
    @State private var hasSwitchedTab = false

    var body: some View {
        Group {
            if let notebook = tabs.activeNotebook,
               didRegister || notebook.id == route.notebook.id {
                let applyRouteTarget = route.shouldApplyExplicitTarget(
                    for: notebook.id,
                    hasSwitchedTab: hasSwitchedTab
                )
                EditorView(
                    notebook: notebook,
                    initialPageID: applyRouteTarget ? route.initialPageID : nil,
                    initialSearchQuery: applyRouteTarget ? route.initialSearchQuery : nil,
                    initialReadingPosition: applyRouteTarget ? nil : tabs.readingPosition(for: notebook.id),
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
        .onChange(of: tabs.activeNotebookID) { _, activeID in
            if didRegister, let activeID, activeID != route.notebook.id {
                hasSwitchedTab = true
            }
        }
        .onChange(of: tabs.openNotebooks) { _, notebooks in
            if notebooks.isEmpty { onBackToLibrary() }
        }
    }
}
