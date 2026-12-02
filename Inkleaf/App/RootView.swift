import SwiftUI

/// 根视图。目前只是脚手架占位，书架等功能按 feature_list.json 逐条实现。
struct RootView: View {
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Image(systemName: "pencil.and.scribble")
                    .font(.system(size: 56))
                    .foregroundStyle(.tint)
                Text("Inkleaf")
                    .font(.largeTitle.bold())
                Text("项目骨架已就绪")
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("root.placeholder")
            .navigationTitle("书架")
        }
    }
}

#Preview {
    RootView()
}
