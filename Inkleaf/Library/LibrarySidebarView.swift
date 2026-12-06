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
/// 视觉上是一张四周留白、18 pt 圆角的悬浮卡片，不再紧贴窗口边缘。
struct LibrarySidebarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: LibrarySidebarSection
    var onOpenSettings: () -> Void

    private var selectedTint: Color {
        colorScheme == .dark ? Color(red: 0.55, green: 0.78, blue: 0.70) : .accentColor
    }

    var body: some View {
        card
            .padding(.leading, 12)
            .padding(.trailing, 4)
            .padding(.vertical, 12)
            .frame(width: 210)
            .frame(maxHeight: .infinity, alignment: .top)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("library.sidebar")
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("书架")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 8)

            ForEach(LibrarySidebarSection.allCases) { section in
                sidebarButton(section)
            }

            Spacer(minLength: 16)

            Divider()
                .padding(.horizontal, 14)

            Button(action: onOpenSettings) {
                Label("设置", systemImage: "gearshape")
                    .font(.subheadline.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
            .accessibilityIdentifier("library.sidebar.settings")
        }
        .padding(.bottom, 4)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(cardBackground)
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
            .foregroundStyle(isSelected ? selectedTint : Color.primary.opacity(0.78))
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background {
                Capsule(style: .continuous)
                    .fill(isSelected ? selectedTint.opacity(0.16) : Color.clear)
            }
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .accessibilityIdentifier(section.accessibilityIdentifier)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(
                Color(uiColor: UIColor { traits in
                    traits.userInterfaceStyle == .dark
                        ? UIColor(red: 0.110, green: 0.118, blue: 0.133, alpha: 1)
                        : UIColor(red: 0.957, green: 0.961, blue: 0.969, alpha: 1)
                })
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.05), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(0.07), radius: 10, x: 0, y: 3)
    }
}

#Preview {
    LibrarySidebarView(selection: .constant(.documents), onOpenSettings: {})
        .frame(height: 500)
}
