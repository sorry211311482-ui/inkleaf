import SwiftUI

private struct OpenNotebookInEditorKey: EnvironmentKey {
    static let defaultValue: (Notebook) -> Void = { _ in }
}

extension EnvironmentValues {
    var openNotebookInEditor: (Notebook) -> Void {
        get { self[OpenNotebookInEditorKey.self] }
        set { self[OpenNotebookInEditorKey.self] = newValue }
    }
}

/// 根视图：承载书架导航与编辑器多标签。
struct RootView: View {
    @State private var library = LibraryModel(
        resetOnLaunch: ProcessInfo.processInfo.arguments.contains("-resetLibrary"),
        seedPerformancePages: PerformanceProbe.seededPageCount,
        seedPerformancePDFPages: PerformanceProbe.seededPDFPageCount
    )
    @State private var settings = AppSettings.shared
    @State private var openTabs = OpenNotebookTabs()
    @State private var path = NavigationPath()

    private func navigateToEditor(_ notebook: Notebook) {
        openTabs.open(notebook)
        path.append(EditorRoute(notebook: notebook))
    }

    var body: some View {
        NavigationStack(path: $path) {
            LibraryView()
                .navigationDestination(for: EditorRoute.self) { route in
                    EditorHostView(route: route) {
                        path = NavigationPath()
                    }
                    .onDisappear {
                        library.refreshFromDisk()
                    }
                }
        }
        .environment(library)
        .environment(openTabs)
        .environment(\.openNotebookInEditor, navigateToEditor)
        .preferredColorScheme(settings.appearance.colorScheme)
        .onChange(of: library.notebooks) { _, notebooks in
            openTabs.sync(with: notebooks)
        }
        .onOpenURL { url in
            // 从“文件”或其他应用“共享”/“打开方式”传入的 PDF：导入后直接打开。
            guard url.isFileURL else { return }
            if let notebook = library.importPDF(from: url) {
                openTabs.open(notebook)
                path.append(EditorRoute(notebook: notebook))
            }
        }
        .overlay(alignment: .bottom) {
            if let error = library.lastError {
                Text(error)
                    .font(.footnote)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.red.opacity(0.15), in: Capsule())
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("library.error")
            }
        }
    }
}

#Preview {
    RootView()
}
