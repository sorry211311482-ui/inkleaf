import SwiftUI

/// 根视图：承载书架导航。
struct RootView: View {
    @State private var library = LibraryModel(
        resetOnLaunch: ProcessInfo.processInfo.arguments.contains("-resetLibrary"),
        seedPerformancePages: PerformanceProbe.seededPageCount
    )
    @State private var settings = AppSettings.shared

    var body: some View {
        NavigationStack {
            LibraryView()
                .navigationDestination(for: Notebook.self) { notebook in
                    EditorView(notebook: notebook)
                        .onDisappear {
                            library.refreshFromDisk()
                        }
                }
        }
        .environment(library)
        .preferredColorScheme(settings.appearance.colorScheme)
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
