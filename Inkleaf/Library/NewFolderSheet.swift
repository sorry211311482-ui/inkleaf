import SwiftUI

extension FolderColor {
    var swiftUIColor: Color {
        switch self {
        case .sky: return Color(red: 0.24, green: 0.56, blue: 0.96)
        case .indigo: return Color(red: 0.34, green: 0.38, blue: 0.88)
        case .teal: return Color(red: 0.14, green: 0.62, blue: 0.64)
        case .emerald: return Color(red: 0.20, green: 0.68, blue: 0.45)
        case .amber: return Color(red: 0.94, green: 0.60, blue: 0.16)
        case .coral: return Color(red: 0.92, green: 0.38, blue: 0.34)
        case .rose: return Color(red: 0.88, green: 0.36, blue: 0.58)
        case .purple: return Color(red: 0.58, green: 0.35, blue: 0.86)
        case .brown: return Color(red: 0.56, green: 0.42, blue: 0.30)
        case .slate: return Color(red: 0.42, green: 0.47, blue: 0.54)
        }
    }
}

/// 渲染在书架上的 GoodNotes 风格彩色学科文件夹图标。
struct FolderGlyphView: View {
    let color: FolderColor
    let icon: FolderIcon
    var size: CGFloat = 52

    var body: some View {
        ZStack {
            Image(systemName: "folder.fill")
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(color.swiftUIColor.gradient)
                .shadow(color: color.swiftUIColor.opacity(0.24), radius: 4, y: 2)

            if let symbol = icon.systemImage {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.34, weight: .bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .offset(y: size * 0.07)
            }
        }
        .accessibilityHidden(true)
    }
}

/// GoodNotes 风格新建/编辑文件夹面板：实时大号预览、10 种学科配色与 12 款图标。
struct NewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss

    let titleText: String
    let confirmTitle: String
    @State private var name: String
    @State private var color: FolderColor
    @State private var icon: FolderIcon

    let onConfirm: (String, FolderColor, FolderIcon) -> Void

    init(
        existing: Folder? = nil,
        onConfirm: @escaping (String, FolderColor, FolderIcon) -> Void
    ) {
        self.titleText = existing == nil ? "新建文件夹" : "编辑文件夹"
        self.confirmTitle = existing == nil ? "创建" : "保存"
        _name = State(initialValue: existing?.name ?? "")
        _color = State(initialValue: existing?.color ?? .sky)
        _icon = State(initialValue: existing?.icon ?? .mathSum)
        self.onConfirm = onConfirm
    }

    private var canSubmit: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    VStack(spacing: 10) {
                        FolderGlyphView(color: color, icon: icon, size: 74)
                            .padding(.top, 8)
                        Text(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名文件夹" : name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Text("名称")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("输入学科或分类名称（如：泛函分析、论文精读）", text: $name)
                            .font(.body)
                            .padding(12)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityIdentifier("newFolderSheet.name")
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("颜色")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 42), spacing: 12)], spacing: 12) {
                            ForEach(FolderColor.allCases) { item in
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { color = item }
                                } label: {
                                    Circle()
                                        .fill(item.swiftUIColor.gradient)
                                        .frame(width: 34, height: 34)
                                        .overlay {
                                            if color == item {
                                                Image(systemName: "checkmark")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundStyle(.white)
                                            }
                                        }
                                        .overlay {
                                            if color == item {
                                                Circle()
                                                    .strokeBorder(item.swiftUIColor, lineWidth: 2.5)
                                                    .padding(-4)
                                            }
                                        }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(item.title)
                                .accessibilityIdentifier("newFolderSheet.color.\(item.rawValue)")
                            }
                        }
                        .padding(14)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("学科与分类图标")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 10)], spacing: 10) {
                            ForEach(FolderIcon.allCases) { item in
                                let selected = icon == item
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) { icon = item }
                                } label: {
                                    VStack(spacing: 6) {
                                        Image(systemName: item.systemImage ?? "folder")
                                            .font(.system(size: 18, weight: .semibold))
                                            .foregroundStyle(selected ? color.swiftUIColor : .primary)
                                            .frame(height: 24)
                                        Text(item.title)
                                            .font(.caption2.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? color.swiftUIColor : .secondary)
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        selected ? color.swiftUIColor.opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    )
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(selected ? color.swiftUIColor : Color.primary.opacity(0.06), lineWidth: selected ? 1.8 : 0.8)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("newFolderSheet.icon.\(item.rawValue)")
                            }
                        }
                    }
                }
                .padding(18)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle(titleText)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmTitle) {
                        onConfirm(name, color, icon)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSubmit)
                    .accessibilityIdentifier("newFolderSheet.confirm")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
