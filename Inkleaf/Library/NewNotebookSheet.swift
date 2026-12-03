import SwiftUI

/// 新建笔记本：填写名称、选择封面与纸张。
struct NewNotebookSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var cover: CoverStyle = .forest
    @State private var paper: PaperTemplate = .lined
    @State private var paperFormat = PaperFormat()

    let onCreate: (String, CoverStyle, PaperTemplate, PaperFormat) -> Void

    init(onCreate: @escaping (String, CoverStyle, PaperTemplate, PaperFormat) -> Void) {
        self.onCreate = onCreate
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("名称") {
                    TextField("笔记本名称", text: $name)
                        .accessibilityIdentifier("newNotebook.name")
                }

                Section("封面") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 12) {
                        ForEach(CoverStyle.allCases) { style in
                            coverOption(style)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("纸张") {
                    Picker("尺寸", selection: $paperFormat.size) {
                        ForEach(PaperSize.allCases) { size in
                            Text(size.title).tag(size)
                        }
                    }
                    .accessibilityIdentifier("newNotebook.paperSize")

                    Picker("颜色", selection: $paperFormat.color) {
                        ForEach(PaperColor.allCases) { color in
                            Text(color.title).tag(color)
                        }
                    }
                    .accessibilityIdentifier("newNotebook.paperColor")

                    ForEach(PaperTemplate.allCases) { template in
                        paperOption(template)
                    }
                }
            }
            .navigationTitle("新建笔记本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") {
                        onCreate(name, cover, paper, paperFormat)
                        dismiss()
                    }
                    .accessibilityIdentifier("newNotebook.create")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func coverOption(_ style: CoverStyle) -> some View {
        Button {
            cover = style
        } label: {
            VStack(spacing: 6) {
                CoverView(cover: style)
                    .frame(height: 96)
                    .overlay {
                        if cover == style {
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(.tint, lineWidth: 3)
                        }
                    }
                Text(style.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newNotebook.cover.\(style.rawValue)")
        .accessibilityValue(cover == style ? "已选择" : "")
    }

    private func paperOption(_ template: PaperTemplate) -> some View {
        Button {
            paper = template
        } label: {
            Label(template.title, systemImage: template.systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newNotebook.paper.\(template.rawValue)")
        .accessibilityValue(paper == template ? "已选择" : "")
    }
}
