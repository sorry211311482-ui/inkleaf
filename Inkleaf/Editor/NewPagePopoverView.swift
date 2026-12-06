import SwiftUI

/// GoodNotes 式「添加页面」气泡卡片：位置三段切换、真实纸张缩略图与 PDF 导入入口。
struct NewPagePopoverView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var template: PaperTemplate = .lined
    @State private var position: NewPagePosition = .afterCurrent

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
        .frame(width: 360)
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

    private var templateCards: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("纸张")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                ForEach(PaperTemplate.allCases) { option in
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { template = option }
                    } label: {
                        VStack(spacing: 6) {
                            PaperTemplateThumbnail(template: option)
                                .frame(width: 54, height: 72)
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

/// 按缩略图尺寸绘制纸张纹理，使横线、网格和点阵在小卡片上依然可分辨。
private struct PaperTemplateThumbnail: View {
    let template: PaperTemplate

    var body: some View {
        Canvas { context, size in
            guard template != .blank else { return }
            let spacing: CGFloat = 7
            let rows = stride(from: spacing, to: size.height, by: spacing)
            let columns = stride(from: spacing, to: size.width, by: spacing)
            let summaryTop = size.height - 2 * spacing
            var marks = Path()
            if template == .dotted {
                for y in rows {
                    for x in columns {
                        marks.addEllipse(in: CGRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3))
                    }
                }
                context.fill(marks, with: .color(.black.opacity(0.36)))
                return
            }
            for y in rows where template != .cornell || y < summaryTop {
                marks.move(to: CGPoint(x: 0, y: y))
                marks.addLine(to: CGPoint(x: size.width, y: y))
            }
            if template == .grid {
                for x in columns {
                    marks.move(to: CGPoint(x: x, y: 0))
                    marks.addLine(to: CGPoint(x: x, y: size.height))
                }
            }
            context.stroke(marks, with: .color(.black.opacity(0.22)), lineWidth: 0.65)
            if template == .cornell {
                var sections = Path()
                sections.move(to: CGPoint(x: size.width / 3, y: 0))
                sections.addLine(to: CGPoint(x: size.width / 3, y: summaryTop))
                sections.move(to: CGPoint(x: 0, y: summaryTop))
                sections.addLine(to: CGPoint(x: size.width, y: summaryTop))
                context.stroke(sections, with: .color(.black.opacity(0.42)), lineWidth: 0.9)
            }
        }
        .background(.white)
        .accessibilityHidden(true)
    }
}
