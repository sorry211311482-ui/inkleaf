import SwiftUI

/// Inkleaf 应用入口。
@main
struct InkleafApp: App {
    init() {
        AppSettings.prepareForLaunch(arguments: CommandLine.arguments)
        AIModuleBootstrap.install()
        // UI 测试夹具：-resetLibrary 启动时默认展开左侧书架分类栏，保证既有几何断言零回归。
        if CommandLine.arguments.contains("-resetLibrary") {
            UserDefaults.standard.set(false, forKey: "library.sidebarCollapsed")
        }
        // UI 测试钩子：故意写坏第一本笔记本的 notebook.json，用于验证 #96 的容错提示。
        if CommandLine.arguments.contains("-corruptFirstNotebookData") {
            Self.corruptFirstNotebookData()
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }

    private static func corruptFirstNotebookData() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let libraryURL = documents.appendingPathComponent("library.json")
        guard let data = try? Data(contentsOf: libraryURL),
              let snapshot = try? JSONDecoder.library.decode(LibrarySnapshot.self, from: data),
              let notebook = snapshot.notebooks.first
        else { return }
        let directory = NotebookStore(notebookID: notebook.id).directory
        let notebookURL = directory.appendingPathComponent("notebook.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? Data("{ 这不是有效的笔记本数据".utf8).write(to: notebookURL, options: .atomic)
    }
}
