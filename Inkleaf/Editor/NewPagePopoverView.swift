import SwiftUI

/// GoodNotes 式「添加页面」气泡卡片：位置三段切换、真实纸张缩略图与 PDF 导入入口。
struct NewPagePopoverView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var template: PaperTemplate = .lined
    @State private var position: NewPagePosition = .afterCurrent
    @State private var selectedCategory: PaperTemplateCategory? = nil

    let onConfirm: (PaperTemplate, NewPagePosition) -> Void
    let onImportPDF: (NewPagePosition) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            positionPicker
            templateCards
            addButton
            importButton
        }
        .padding(18)
        .frame(width: 392)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .overlay {
            RoundedRectangle(cornerRadius: 24)
                .strokeBorder(Color.primary.opacity(0.08))
        }
        .presentationCompactAdaptation(.popover)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("添加页面")
                .font(.headline.weight(.bold))
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .background(Color.primary.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
            .accessibilityIdentifier("newPage.close")
        }
    }

    private var positionPicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("位置")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ForEach(NewPagePosition.allCases) { option in
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { position = option }
                    } label: {
                        Text(option.title)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(
                                position == option
                                    ? Color.accentColor.opacity(0.18)
                                    : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 10)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(position == option
                                                  ? Color.accentColor.opacity(0.55)
                                                  : Color.primary.opacity(0.06))
                            }
                            .contentShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(position == option ? Color.accentColor : Color.primary)
                    .accessibilityIdentifier("newPage.position.\(option.rawValue)")
                    .accessibilityAddTraits(position == option ? .isSelected : [])
                }
            }
        }
    }

    private var filteredTemplates: [PaperTemplate] {
        guard let selectedCategory else {
            return [.blank, .lined, .grid, .dotted, .cornell]
        }
        if selectedCategory == .essentials {
            return [.blank, .lined, .ruledWide, .grid, .dotted]
        }
        return PaperTemplate.allCases.filter { $0.category == selectedCategory }
    }

    private var templateCards: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text("纸张")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                categoryPill(title: "常用", category: nil, id: "common")
                ForEach(PaperTemplateCategory.allCases) { cat in
                    categoryPill(title: cat.title, category: cat, id: cat.rawValue)
                }
            }

            HStack(alignment: .top, spacing: 8) {
                ForEach(filteredTemplates) { option in
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { template = option }
                    } label: {
                        VStack(spacing: 6) {
                            PaperTemplateThumbnailView(template: option, color: .cream)
                                .frame(width: 56, height: 74)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 6)
                                        .strokeBorder(template == option
                                                      ? Color.accentColor
                                                      : Color.primary.opacity(0.16),
                                                      lineWidth: template == option ? 2 : 1)
                                }
                                .shadow(color: .black.opacity(0.10), radius: 2, y: 1)

                            Text(option.title)
                                .font(.caption2.weight(template == option ? .semibold : .regular))
                                .foregroundStyle(template == option ? Color.accentColor : Color.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.title)
                    .accessibilityIdentifier("newPage.template.\(option.rawValue)")
                    .accessibilityAddTraits(template == option ? .isSelected : [])
                }
            }
        }
    }

    private func categoryPill(title: String, category: PaperTemplateCategory?, id: String) -> some View {
        let isSelected = selectedCategory == category
        return Button {
            withAnimation(.easeOut(duration: 0.15)) {
                selectedCategory = category
                let items = filteredTemplates
                if !items.contains(template), let first = items.first {
                    template = first
                }
            }
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(
                    isSelected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newPage.category.\(id)")
    }

    private var addButton: some View {
        Button {
            onConfirm(template, position)
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                Text("添加")
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newPage.add")
    }

    private var importButton: some View {
        Button {
            onImportPDF(position)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 14, weight: .semibold))
                Text("从 PDF 导入页面…")
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newPage.importPDF")
    }
}
