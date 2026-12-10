import Foundation

/// 网页导入端到端协调器：串联正文抽取、矢量 PDF 预览渲染与书库入库。
@MainActor
final class WebImportCoordinator: WebImportCoordinating {
    private let extractor: (any WebContentExtracting)?
    private let pdfGenerator: any WebPDFGenerating
    private var activeTask: Task<Void, Never>?

    init(
        extractor: (any WebContentExtracting)? = nil,
        pdfGenerator: any WebPDFGenerating = WebPDFGenerator.shared
    ) {
        self.extractor = extractor
        self.pdfGenerator = pdfGenerator
    }

    func fetchAndExtract(from rawURL: String) async throws -> WebExtractedArticle {
        try await extractArticle(from: rawURL)
    }

    func extractArticle(from rawURL: String) async throws -> WebExtractedArticle {
        guard let extractor else {
            throw WebImportError.emptyContent
        }
        return try await extractor.extractArticle(from: rawURL)
    }

    func renderPreviewPDF(
        from article: WebExtractedArticle,
        options: WebImportOptions
    ) async throws -> WebImportPDFArtifact {
        try Task.checkCancellation()
        return try await pdfGenerator.generatePDF(from: article, options: options)
    }

    func commitImport(
        _ artifact: WebImportPDFArtifact,
        into library: LibraryModel,
        folderID: UUID?
    ) throws -> Notebook {
        guard let notebook = library.importWebPDF(
            from: artifact.pdfFileURL,
            title: artifact.title,
            sourceURL: artifact.sourceURL,
            importedAt: Date(),
            paperColor: artifact.options.paperTheme.paperColor,
            folderID: folderID
        ) else {
            let reason = library.lastError?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let reason, !reason.isEmpty {
                throw WebImportError.pdfRenderFailed(reason)
            }
            throw WebImportError.pdfRenderFailed("网页 PDF 入库失败")
        }
        return notebook
    }

    func importToLibrary(
        artifact: WebImportPDFArtifact,
        library: LibraryModel,
        folderID: UUID?
    ) throws -> Notebook {
        try commitImport(artifact, into: library, folderID: folderID)
    }

    func cancelCurrentTask() {
        activeTask?.cancel()
        activeTask = nil
        extractor?.cancelCurrentExtraction()
    }
}
