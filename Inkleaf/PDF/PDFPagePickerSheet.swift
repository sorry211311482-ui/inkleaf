import PDFKit
import SwiftUI

/// 从 PDF 中挑选要插入的页面。
///
/// 默认全选，用户可以逐页勾选 / 取消，也可以一键全选或取消全选。
struct PDFPagePickerSheet: View {
    let url: URL
    let onConfirm: ([Int]) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var document: PDFDocument?
    @State private var selectedIndices: Set<Int> = []
    @State private var loadFailed = false
    @State private var isAccessingSecurityScopedResource = false

    private let columns = [
        GridItem(.adaptive(minimum: 148, maximum: 190), spacing: 16)
    ]

    private var fileName: String {
        let name = url.deletingPathExtension().lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "PDF 文档" : name
    }

    private var sortedSelection: [Int] {
        selectedIndices.sorted()
    }

    var body: some View {
        NavigationStack {
            Group {
                if let document {
                    content(for: document)
                } else if loadFailed {
                    ContentUnavailableView {
                        Label("无法打开 PDF", systemImage: "doc.questionmark")
                    } description: {
                        Text("文件可能已损坏、没有页面，或无法读取。")
                    } actions: {
                        Button("关闭") { dismiss() }
                            .accessibilityIdentifier("pdfPicker.close")
                    }
                } else {
                    ProgressView("正在读取 PDF…")
                }
            }
            .navigationTitle(fileName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .accessibilityIdentifier("pdfPicker.cancel")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("全选") { selectAll() }
                        .disabled(document == nil || selectedIndices.count == (document?.pageCount ?? 0))
                        .accessibilityIdentifier("pdfPicker.selectAll")
                    Button("取消全选") { selectedIndices.removeAll() }
                        .disabled(selectedIndices.isEmpty)
                        .accessibilityIdentifier("pdfPicker.deselectAll")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear(perform: loadDocument)
        .onDisappear(perform: stopAccessingSecurityScope)
    }

    @ViewBuilder
    private func content(for document: PDFDocument) -> some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(0..<document.pageCount, id: \.self) { index in
                    pageCell(index: index, document: document)
                }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 16) {
                Text("已选择 \(selectedIndices.count) / \(document.pageCount) 页")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("pdfPicker.selectionCount")
                Spacer(minLength: 0)
                Button {
                    let indices = sortedSelection
                    onConfirm(indices)
                    dismiss()
                } label: {
                    Text("插入 \(selectedIndices.count) 页")
                        .fontWeight(.semibold)
                        .frame(minWidth: 120)
                }
                .buttonStyle(.borderedProminent)
                .disabled(selectedIndices.isEmpty)
                .accessibilityIdentifier("pdfPicker.confirm")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private func pageCell(index: Int, document: PDFDocument) -> some View {
        let isSelected = selectedIndices.contains(index)
        return Button {
            toggle(index)
        } label: {
            VStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    PDFThumbnailView(
                        url: url,
                        pageIndex: index,
                        size: CGSize(width: 148, height: 196)
                    )
                    .frame(width: 148, height: 196)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(isSelected ? Color.accentColor : Color.secondary.opacity(0.35),
                                          lineWidth: isSelected ? 3 : 1)
                    }
                    .shadow(color: .black.opacity(0.08), radius: 3, y: 1)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, isSelected ? Color.accentColor : Color.black.opacity(0.35))
                        .padding(6)
                }

                Text("第 \(index + 1) 页")
                    .font(.caption)
                    .foregroundStyle(.primary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pdfPicker.page.\(index + 1)")
        .accessibilityLabel("第 \(index + 1) 页")
        .accessibilityValue(isSelected ? "已选择" : "未选择")
    }

    private func loadDocument() {
        guard document == nil, !loadFailed else { return }
        if url.isFileURL {
            isAccessingSecurityScopedResource = url.startAccessingSecurityScopedResource()
        }
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else {
            loadFailed = true
            stopAccessingSecurityScope()
            return
        }
        document = pdf
        selectedIndices = Set(0..<pdf.pageCount)
    }

    private func stopAccessingSecurityScope() {
        if isAccessingSecurityScopedResource {
            url.stopAccessingSecurityScopedResource()
            isAccessingSecurityScopedResource = false
        }
    }

    private func selectAll() {
        guard let document else { return }
        selectedIndices = Set(0..<document.pageCount)
    }

    private func toggle(_ index: Int) {
        if selectedIndices.contains(index) {
            selectedIndices.remove(index)
        } else {
            selectedIndices.insert(index)
        }
    }
}
