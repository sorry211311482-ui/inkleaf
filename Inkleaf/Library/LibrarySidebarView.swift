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
        case .documents: return "folder"
        case .favorites: return "star"
        case .trash: return "trash"
        }
    }

    var selectedSystemImage: String {
        switch self {
        case .documents: return "folder.fill"
        case .favorites: return "star.fill"
        case .trash: return "trash.fill"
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
    var onCollapse: (() -> Void)? = nil
    var onOpenSettings: () -> Void

    private var selectedTint: Color {
        colorScheme == .dark
            ? Color(red: 0.42, green: 0.69, blue: 1.0)
            : Color(red: 0.14, green: 0.45, blue: 0.95)
    }

    private var hairlineColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text("书架")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                if let onCollapse {
                    Button(action: onCollapse) {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.74))
                            .frame(width: 32, height: 32)
                            .background(
                                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055),
                                in: Circle()
                            )
                            .overlay {
                                Circle()
                                    .strokeBorder(hairlineColor, lineWidth: 0.5)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起侧边栏")
                    .accessibilityIdentifier("library.sidebar.toggle")
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .padding(.top, 16)
            .padding(.bottom, 10)

            ForEach(LibrarySidebarSection.allCases) { section in
                sidebarButton(section)
            }

            Spacer(minLength: 16)

            Rectangle()
                .fill(hairlineColor)
                .frame(height: 0.5)
                .padding(.horizontal, 14)

            Button(action: onOpenSettings) {
                HStack(spacing: 10) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15, weight: .regular))
                        .frame(width: 22)
                    Text("设置")
                        .font(.system(size: 14.5, weight: .regular))
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 38)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.top, 4)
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
            HStack(spacing: 10) {
                Image(systemName: isSelected ? section.selectedSystemImage : section.systemImage)
                    .font(.system(size: 15, weight: isSelected ? .medium : .regular))
                    .frame(width: 22)
                Text(section.title)
                    .font(.system(size: 14.5, weight: isSelected ? .medium : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? selectedTint : Color.primary.opacity(0.76))
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background {
                Capsule(style: .continuous)
                    .fill(isSelected ? selectedTint.opacity(colorScheme == .dark ? 0.15 : 0.10) : Color.clear)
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
            .fill(.ultraThinMaterial)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color(red: 0.115, green: 0.122, blue: 0.136).opacity(0.72)
                            : Color(red: 0.962, green: 0.966, blue: 0.975).opacity(0.72)
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(hairlineColor, lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.18 : 0.05), radius: 12, x: 0, y: 3)
    }
}

#Preview {
    LibrarySidebarView(selection: .constant(.documents), onOpenSettings: {})
        .frame(height: 500)
}
