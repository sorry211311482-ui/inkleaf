import SwiftUI

/// 全局设置：书写、橡皮擦、Pencil 双击行为、外观。
struct SettingsView: View {
    @Bindable var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showingAISettings = false

    var body: some View {
        NavigationStack {
            Form {
                Section("书写") {
                    Toggle("允许手指书写", isOn: $settings.fingerDrawingEnabled)
                        .accessibilityIdentifier("settings.fingerDrawing")
                }

                Section("橡皮擦") {
                    Picker("模式", selection: $settings.eraserMode) {
                        ForEach(EraserMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.eraserMode")

                    Picker("大小", selection: $settings.eraserSize) {
                        ForEach(EraserSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.eraserSize")

                    Toggle("只擦除荧光笔", isOn: $settings.eraseHighlighterOnly)
                        .accessibilityIdentifier("settings.eraseHighlighterOnly")
                }

                Section("Apple Pencil") {
                    Picker("双击动作", selection: $settings.pencilDoubleTap) {
                        ForEach(PencilDoubleTapAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .accessibilityIdentifier("settings.pencilDoubleTap")

                    Picker("捏压动作（Pencil Pro）", selection: $settings.pencilSqueeze) {
                        ForEach(PencilSqueezeAction.allCases) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    .accessibilityIdentifier("settings.pencilSqueeze")
                }

                Section("外观") {
                    Picker("外观", selection: $settings.appearance) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.appearance")
                }

                Section("阅读与翻页") {
                    Picker("滚动方向", selection: $settings.scrollDirection) {
                        ForEach(ScrollDirection.allCases) { direction in
                            Text(direction.title).tag(direction)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.scrollDirection")

                    Picker("横向页面适配", selection: $settings.pageFitMode) {
                        ForEach(PageFitMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.pageFitMode")
                }

                Section("AI 助手") {
                    Button {
                        showingAISettings = true
                    } label: {
                        Label("模型与 API Key 设置", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("settings.aiSettings")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
        }
        .sheet(isPresented: $showingAISettings) {
            AIModuleHooks.makeSettingsView()
        }
        .accessibilityIdentifier("settings.sheet")
    }
}

#Preview {
    SettingsView(settings: AppSettings.shared)
}
