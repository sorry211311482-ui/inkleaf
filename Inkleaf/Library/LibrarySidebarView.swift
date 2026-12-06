import SwiftUI

/// 书架左侧一级分类。
enum LibrarySidebarSection: String, CaseIterable, Identifiable {
    case documents
    case favorites
    case trash

    var id: String { rawValue }

    var title: String {
        switch self {
        case .documents: return "文稿"
        case .favorites: return "收藏夹"
        case .trash: return "最近删除"
        }
    }

    var systemImage: String {
        switch self {
        case .documents: return "folder.fill"
        case .favorites: return "star"
        case .trash: return "trash"
        }
    }

    var accessibilityIdentifier: String {
        switch self {
        case .documents: return "library.sidebar.documents"
        case .favorites: return "library.sidebar.favorites"
        case .trash: return "library.sidebar.trash"
        }
    }
}

/// GoodNotes 风格左侧分类栏：宽屏 iPad 的书架根目录常驻显示。
///
/// 只负责一级分类切换与设置入口，具体内容仍由 `LibraryView` 渲染，
/// 因此不会与现有 NavigationStack、面包屑和文件夹跳转产生嵌套冲突。
struct LibrarySidebarView: View {
    @Binding var selection: LibrarySidebarSection
    var onOpenSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("书架")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 10)

            ForEach(LibrarySidebarSection.allCases) { section in
                sidebarButton(section)
            }

            Spacer(minLength: 16)

            Divider()
                .padding(.horizontal, 16)

            Button(action: onOpenSettings) {
                Label("设置", systemImage: "gearshape")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(RoundedRectangle(cornerRadius: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 14)
            .accessibilityIdentifier("library.settings")
        }
        .frame(width: 210)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(sidebarBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(width: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("library.sidebar")
    }

    // MARK: - 子视图

    private func sidebarButton(_ section: LibrarySidebarSection) -> some View {
        let isSelected = selection == section
        return Button {
            selection = section
        } label: {
            HStack(spacing: 11) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 22)
                Text(section.title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.accentColor : Color.primary.opacity(0.78))
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .accessibilityIdentifier(section.accessibilityIdentifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sidebarBackground: some View {
        LinearGradient(
            colors: [
                Color(uiColor: .secondarySystemBackground),
                Color(uiColor: .systemBackground)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

#Preview {
    LibrarySidebarView(selection: .constant(.documents), onOpenSettings: {})
        .frame(height: 500)
}
