import PDFKit
import SwiftUI
import UIKit

// MARK: - #157 sourceURL Wiring Hook

/// UI 测试兜底钩子：真实运行优先读取 `NotebookDocument.sourceURL` / `Notebook.sourceURL`。
@MainActor
enum WebImportSourceURLHook {
    /// UI 测试启动参数：`-ui-test-source-url <url>`，仅在测试参数注入时作为兜底覆盖。
    static func testSourceURLOverride() -> URL? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-ui-test-source-url"),
              args.indices.contains(index + 1)
        else {
            return nil
        }
        return URL(string: args[index + 1])
    }
}

// MARK: - #156/#157 Coordinator Wiring Hook

/// 协调器工厂：正常运行时默认返回真实的 `WebImportCoordinator()`；
/// 仅当处于离线 UI 测试启动参数模式时返回 `StubWebImportCoordinator()`。
@MainActor
enum WebImportCoordinatorFactory {
    static let stubLaunchArgument = "-ui-test-web-import-stub"

    static func makeDefault() -> any WebImportCoordinating {
        if ProcessInfo.processInfo.arguments.contains(stubLaunchArgument) {
            return StubWebImportCoordinator()
        }
        return WebImportCoordinator()
    }
}

/// 轻量离线/测试用网页导入协调器，仅在 `-ui-test-web-import-stub` 模式下启用。
@MainActor
final class StubWebImportCoordinator: WebImportCoordinating {
    private var isCancelled = false

    func cancelCurrentTask() {
        isCancelled = true
    }

    func extractArticle(from rawURL: String) async throws -> WebExtractedArticle {
        isCancelled = false
        let normalizedURL = try normalizeURL(rawURL)

        // 轻量异步让出，让 UI 正确渲染加载态并支持取消。
        try await Task.sleep(for: .milliseconds(80))
        if isCancelled || Task.isCancelled {
            throw WebImportError.cancelled
        }

        let host = normalizedURL.host() ?? "example.com"
        let slug = normalizedURL.pathComponents
            .filter { $0 != "/" && !$0.isEmpty }
            .last?
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")

        let articleTitle: String
        if let slug, !slug.isEmpty {
            articleTitle = "\(slug.capitalized) · 网页阅读笔记"
        } else {
            articleTitle = "\(host) 精选技术文章"
        }

        let headings: [WebExtractedHeading] = [
            WebExtractedHeading(anchorID: "h1-overview", level: 1, text: articleTitle),
            WebExtractedHeading(anchorID: "h2-key-points", level: 2, text: "核心要点与结构概览"),
            WebExtractedHeading(anchorID: "h3-layout", level: 3, text: "版式与手写批注适配"),
            WebExtractedHeading(anchorID: "h2-references", level: 2, text: "延伸阅读与参考来源")
        ]

        let sanitizedHTML = """
        <article>
          <h1 id="h1-overview">\(articleTitle)</h1>
          <p>来源：\(normalizedURL.absoluteString)</p>
          <h2 id="h2-key-points">核心要点与结构概览</h2>
          <p>本文由 Inkleaf 网页导入引擎清洗正文并重排为高清晰度矢量 PDF，保留可选中文本层与三级目录大纲，方便使用 Apple Pencil 随时批注与检索。</p>
          <h3 id="h3-layout">版式与手写批注适配</h3>
          <p>支持在分页 A4 与连续长卷之间自由切换，并可按需调节紧凑、标准、宽裕留白与纯白、护眼米黄、暗色纸张底色。</p>
          <h2 id="h2-references">延伸阅读与参考来源</h2>
          <p>原始页面地址已关联至文档元数据，可在编辑器右上角「更多」菜单中随时一键打开原网页。</p>
        </article>
        """

        return WebExtractedArticle(
            sourceURL: normalizedURL,
            finalURL: normalizedURL,
            title: articleTitle,
            siteName: host,
            byline: "Inkleaf 矢量排版引擎",
            sanitizedHTML: sanitizedHTML,
            headings: headings
        )
    }

    func renderPreviewPDF(
        from article: WebExtractedArticle,
        options: WebImportOptions
    ) async throws -> WebImportPDFArtifact {
        isCancelled = false
        let effectiveTitle = {
            let custom = options.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return custom.isEmpty ? article.title : custom
        }()

        let pageWidth: CGFloat = 595.28
        let margin = options.marginPreset.points
        let bgColor = UIColor(hexString: options.paperTheme.backgroundHex) ?? .white
        let textColor = UIColor(hexString: options.paperTheme.textHex) ?? .label
        let secondaryColor = UIColor(hexString: options.paperTheme.secondaryTextHex) ?? .secondaryLabel
        let codeBgColor = UIColor(hexString: options.paperTheme.codeBackgroundHex) ?? .secondarySystemBackground
        let borderColor = UIColor(hexString: options.paperTheme.borderHex) ?? .separator
        let linkColor = UIColor(hexString: options.paperTheme.linkHex) ?? .systemBlue

        let pageSize: CGSize = switch options.layoutMode {
        case .paginatedA4:
            CGSize(width: pageWidth, height: 841.89)
        case .continuousRoll:
            CGSize(width: pageWidth, height: 1320)
        }

        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds)
        let contentWidth = pageWidth - margin * 2

        let pdfData = renderer.pdfData { context in
            // 第一页（连续长卷则包含完整正文）
            context.beginPage()
            bgColor.setFill()
            UIRectFill(bounds)

            var y = margin

            // 顶部来源胶囊行
            let sourceAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 10.5, weight: .medium),
                .foregroundColor: linkColor
            ]
            let sourceLine = "\(article.siteName ?? article.finalURL.host() ?? "web")  ·  \(options.layoutMode.title) · \(options.marginPreset.title)留白"
            sourceLine.draw(
                in: CGRect(x: margin, y: y, width: contentWidth, height: 18),
                withAttributes: sourceAttrs
            )
            y += 24

            // H1 文章标题
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 22, weight: .bold),
                .foregroundColor: textColor
            ]
            let titleRect = (effectiveTitle as NSString).boundingRect(
                with: CGSize(width: contentWidth, height: 120),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: titleAttrs,
                context: nil
            )
            effectiveTitle.draw(
                in: CGRect(x: margin, y: y, width: contentWidth, height: ceil(titleRect.height) + 4),
                withAttributes: titleAttrs
            )
            y += ceil(titleRect.height) + 12

            // 分割线
            borderColor.setFill()
            UIRectFill(CGRect(x: margin, y: y, width: contentWidth, height: 1))
            y += 18

            // H2 + 正文
            let h2Attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 16, weight: .semibold),
                .foregroundColor: textColor
            ]
            let h3Attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 13.5, weight: .semibold),
                .foregroundColor: textColor
            ]
            let bodyParagraph = NSMutableParagraphStyle()
            bodyParagraph.lineSpacing = 5.5
            let bodyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 12.5, weight: .regular),
                .foregroundColor: textColor,
                .paragraphStyle: bodyParagraph
            ]

            "1. 核心要点与结构概览".draw(
                in: CGRect(x: margin, y: y, width: contentWidth, height: 24),
                withAttributes: h2Attrs
            )
            y += 28

            let introBody = "本文已由 Inkleaf 网页导入引擎清洗广告与冗余导航，并重排为高清晰度矢量 PDF。所有正文保留原生可选中文本层，支持全文检索、高亮划词与 Apple Pencil 自由手写批注。"
            let introHeight = drawWrapped(introBody, x: margin, y: y, width: contentWidth, attributes: bodyAttrs)
            y += introHeight + 18

            // 示例引用/代码块
            let codeBoxRect = CGRect(x: margin, y: y, width: contentWidth, height: 74)
            let codePath = UIBezierPath(roundedRect: codeBoxRect, cornerRadius: 8)
            codeBgColor.setFill()
            codePath.fill()
            borderColor.setStroke()
            codePath.lineWidth = 1
            codePath.stroke()

            let codeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 11, weight: .regular),
                .foregroundColor: textColor
            ]
            let codeSample = "// Source: \(article.finalURL.absoluteString)\nlet layout = WebImportOptions(mode: .\(options.layoutMode.rawValue), margin: .\(options.marginPreset.rawValue))"
            codeSample.draw(
                in: codeBoxRect.insetBy(dx: 12, dy: 12),
                withAttributes: codeAttrs
            )
            y += codeBoxRect.height + 22

            "1.1 版式与手写批注适配".draw(
                in: CGRect(x: margin, y: y, width: contentWidth, height: 22),
                withAttributes: h3Attrs
            )
            y += 26

            let layoutBody = "当前纸张主题为「\(options.paperTheme.title)」，四周留白 \(Int(margin))pt。宽裕留白为页边空白手写批注与公式推演提供充足空间。"
            let layoutHeight = drawWrapped(layoutBody, x: margin, y: y, width: contentWidth, attributes: bodyAttrs)
            y += layoutHeight + 24

            if options.layoutMode == .paginatedA4 {
                // 页脚
                let footerAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 10),
                    .foregroundColor: secondaryColor
                ]
                "第 1 页 · 共 2 页".draw(
                    in: CGRect(x: margin, y: pageSize.height - margin + 6, width: contentWidth, height: 16),
                    withAttributes: footerAttrs
                )

                // 第二页
                context.beginPage()
                bgColor.setFill()
                UIRectFill(bounds)
                y = margin
            }

            "2. 延伸阅读与参考来源".draw(
                in: CGRect(x: margin, y: y, width: contentWidth, height: 24),
                withAttributes: h2Attrs
            )
            y += 28

            let refBody = "原始网页链接：\(article.finalURL.absoluteString)\n\n导入完成后，你可以在编辑器右上角「更多」菜单中点击「打开原网页」，随时回到原始站点查看最新更新或交互式内容。"
            _ = drawWrapped(refBody, x: margin, y: y, width: contentWidth, attributes: bodyAttrs)

            if options.layoutMode == .paginatedA4 {
                let footerAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 10),
                    .foregroundColor: secondaryColor
                ]
                "第 2 页 · 共 2 页".draw(
                    in: CGRect(x: margin, y: pageSize.height - margin + 6, width: contentWidth, height: 16),
                    withAttributes: footerAttrs
                )
            }
        }

        guard let pdfDoc = PDFDocument(data: pdfData), pdfDoc.pageCount > 0 else {
            throw WebImportError.pdfRenderFailed("生成的预览 PDF 为空")
        }

        // 写入 H1–H3 PDFOutline 目录大纲
        let rootOutline = PDFOutline()
        var lastH1: PDFOutline?
        var lastH2: PDFOutline?

        for (index, heading) in article.headings.enumerated() {
            let item = PDFOutline()
            item.label = heading.text
            let targetPageIndex = (options.layoutMode == .paginatedA4 && index == article.headings.count - 1 && pdfDoc.pageCount > 1)
                ? 1
                : 0
            if let page = pdfDoc.page(at: targetPageIndex) {
                let yOffset = max(80, page.bounds(for: .mediaBox).height - margin - CGFloat(index * 110))
                item.destination = PDFDestination(page: page, at: CGPoint(x: margin, y: yOffset))
            }

            switch heading.level {
            case 1:
                rootOutline.insertChild(item, at: rootOutline.numberOfChildren)
                lastH1 = item
                lastH2 = nil
            case 2:
                let parent = lastH1 ?? rootOutline
                parent.insertChild(item, at: parent.numberOfChildren)
                lastH2 = item
            default:
                let parent = lastH2 ?? lastH1 ?? rootOutline
                parent.insertChild(item, at: parent.numberOfChildren)
            }
        }
        pdfDoc.outlineRoot = rootOutline

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("inkleaf-web-import-preview", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let tempURL = tempDir.appendingPathComponent("web-preview-\(UUID().uuidString).pdf")
        guard pdfDoc.write(to: tempURL) else {
            throw WebImportError.pdfRenderFailed("无法写入临时预览 PDF 文件")
        }

        return WebImportPDFArtifact(
            pdfFileURL: tempURL,
            pageCount: pdfDoc.pageCount,
            outlineCount: article.headings.count,
            title: effectiveTitle,
            sourceURL: article.finalURL,
            options: options
        )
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
            throw WebImportError.pdfRenderFailed("将网页 PDF 导入书库失败")
        }
        return notebook
    }

    private func drawWrapped(
        _ text: String,
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        attributes: [NSAttributedString.Key: Any]
    ) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: 420),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes,
            context: nil
        )
        let height = ceil(rect.height) + 4
        text.draw(in: CGRect(x: x, y: y, width: width, height: height), withAttributes: attributes)
        return height
    }

    private func normalizeURL(_ raw: String) throws -> URL {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else {
            throw WebImportError.invalidURL
        }

        let candidateString: String
        if trimmed.contains("://") {
            candidateString = trimmed
        } else if trimmed.contains(".") {
            candidateString = "https://\(trimmed)"
        } else {
            throw WebImportError.invalidURL
        }

        guard var components = URLComponents(string: candidateString),
              let scheme = components.scheme?.lowercased()
        else {
            throw WebImportError.invalidURL
        }

        guard scheme == "http" || scheme == "https" else {
            throw WebImportError.unsupportedScheme(scheme)
        }

        guard let host = components.host, !host.isEmpty, host.contains(".") else {
            throw WebImportError.invalidURL
        }

        if let queryItems = components.queryItems {
            let filtered = queryItems.filter { item in
                let key = item.name.lowercased()
                return !key.hasPrefix("utm_") && key != "fbclid" && key != "gclid"
            }
            components.queryItems = filtered.isEmpty ? nil : filtered
        }

        guard let finalURL = components.url else {
            throw WebImportError.invalidURL
        }
        return finalURL
    }
}

// MARK: - 网页导入预览与版式配置弹窗

/// 书库「从网页导入」弹窗：左侧 URL 输入、标题与版式配置，右侧实时矢量 PDF 预览。
struct WebImportSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryModel.self) private var library

    var initialURL: String? = nil
    var autoReadClipboard: Bool = false
    var folderID: UUID? = nil
    // MARK: - #156/#157 Coordinator Wiring Hook
    var coordinator: any WebImportCoordinating = WebImportCoordinatorFactory.makeDefault()
    var onImported: (Notebook) -> Void

    @State private var urlInput = ""
    @State private var titleDraft = ""
    @State private var options = WebImportOptions.default
    @State private var extractedArticle: WebExtractedArticle? = nil
    @State private var previewArtifact: WebImportPDFArtifact? = nil

    @State private var isExtracting = false
    @State private var isRenderingPreview = false
    @State private var isImporting = false
    @State private var errorMessage: String? = nil

    @State private var fetchTask: Task<Void, Never>? = nil
    @State private var rerenderTask: Task<Void, Never>? = nil
    @State private var hasHandledInitialAutoLoad = false

    private let accentBlue = Color(red: 0.20, green: 0.43, blue: 0.95)

    private var canFetch: Bool {
        !urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isExtracting && !isImporting
    }

    private var canConfirmImport: Bool {
        previewArtifact != nil && !isExtracting && !isRenderingPreview && !isImporting
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let isWideLayout = proxy.size.width >= 640
                VStack(spacing: 0) {
                    if isWideLayout {
                        HStack(spacing: 0) {
                            ScrollView {
                                configurationColumn
                                    .padding(20)
                            }
                            .frame(width: min(350, max(296, proxy.size.width * 0.42)))
                            .background(Color(uiColor: .systemGroupedBackground))

                            Divider()

                            previewPane
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Color(uiColor: .secondarySystemGroupedBackground))
                        }
                    } else {
                        ScrollView {
                            VStack(spacing: 16) {
                                configurationColumn
                                previewPane
                                    .frame(height: 400)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08))
                                    }
                            }
                            .padding(16)
                        }
                        .background(Color(uiColor: .systemGroupedBackground))
                    }

                    Divider()
                    footerBar
                }
            }
            .navigationTitle("从网页导入")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        cancelAllTasks()
                        dismiss()
                    }
                    .accessibilityIdentifier("webImport.cancelButton")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("webImport.sheet")
        .modifier(WebImportSheetSizingModifier())
        .task {
            guard !hasHandledInitialAutoLoad else { return }
            hasHandledInitialAutoLoad = true
            if let initialURL, !initialURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                urlInput = initialURL
                triggerFetch()
            } else if autoReadClipboard, let clipboardURL = ClipboardURLDetector.readClipboardURLForImport() {
                urlInput = clipboardURL
                triggerFetch()
            }
        }
        .onChange(of: options.layoutMode) { _, _ in schedulePreviewRerender() }
        .onChange(of: options.marginPreset) { _, _ in schedulePreviewRerender() }
        .onChange(of: options.paperTheme) { _, _ in schedulePreviewRerender() }
        .onChange(of: titleDraft) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            options.customTitle = trimmed.isEmpty ? nil : trimmed
            schedulePreviewRerender()
        }
        .onDisappear {
            cancelAllTasks()
        }
    }

    // MARK: - 左侧配置栏

    private var configurationColumn: some View {
        VStack(alignment: .leading, spacing: 18) {
            urlSection

            if extractedArticle != nil {
                titleSection
            }

            layoutConfigSection
        }
    }

    private var urlSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("网页链接", systemImage: "link")

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    TextField("输入或粘贴网页链接 (https://...)", text: $urlInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .onSubmit { triggerFetch() }
                        .font(.subheadline)
                        .accessibilityIdentifier("webImport.urlField")

                    if !urlInput.isEmpty {
                        Button {
                            urlInput = ""
                            errorMessage = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空链接")
                        .accessibilityIdentifier("webImport.clearURLButton")
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10))
                }

                Button {
                    triggerFetch()
                } label: {
                    Group {
                        if isExtracting {
                            ProgressView()
                                .tint(.white)
                                .scaleEffect(0.85)
                        } else {
                            Text("解析")
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 42)
                    .background(
                        canFetch ? AnyShapeStyle(accentBlue.gradient) : AnyShapeStyle(Color.secondary.opacity(0.35)),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .disabled(!canFetch)
                .accessibilityIdentifier("webImport.fetchButton")
            }

            if let errorMessage {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                        .padding(.top, 1)

                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("webImport.errorMessage")

                    Spacer(minLength: 4)

                    Button("重试") {
                        triggerFetch()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentBlue)
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("webImport.retryButton")
                }
                .padding(11)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28))
                }
            }
        }
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("文章标题", systemImage: "textformat")

            TextField("文章标题", text: $titleDraft)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(height: 42)
                .background(
                    Color(uiColor: .secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10))
                }
                .accessibilityIdentifier("webImport.titleField")
        }
    }

    private var layoutConfigSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader("版式与纸张配置", systemImage: "slider.horizontal.3")

            VStack(alignment: .leading, spacing: 14) {
                // 版式模式
                VStack(alignment: .leading, spacing: 6) {
                    Text("版式模式")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Picker("版式模式", selection: $options.layoutMode) {
                        Text("分页 (A4)").tag(WebImportLayoutMode.paginatedA4)
                        Text("连续长卷").tag(WebImportLayoutMode.continuousRoll)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("webImport.layoutMode")

                    Text(options.layoutMode.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Divider()

                // 留白档位
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("留白档位")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(options.marginPreset.points)) pt")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }

                    Picker("留白档位", selection: $options.marginPreset) {
                        ForEach(WebImportMarginPreset.allCases) { preset in
                            Text(preset.title).tag(preset)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("webImport.marginPreset")
                }

                Divider()

                // 纸张底色
                VStack(alignment: .leading, spacing: 8) {
                    Text("纸张底色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        ForEach(WebImportPaperTheme.allCases) { theme in
                            paperThemeCard(theme)
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("webImport.paperTheme")
                }
            }
            .padding(14)
            .background(
                Color(uiColor: .secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            }
        }
    }

    private func paperThemeCard(_ theme: WebImportPaperTheme) -> some View {
        let isSelected = options.paperTheme == theme
        let swatchColor = Color(uiColor: UIColor(hexString: theme.backgroundHex) ?? .white)
        let textPreviewColor = Color(uiColor: UIColor(hexString: theme.textHex) ?? .label)

        return Button {
            withAnimation(.easeOut(duration: 0.16)) {
                options.paperTheme = theme
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(swatchColor)
                        .frame(height: 44)
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isSelected ? accentBlue : Color.primary.opacity(0.16),
                                    lineWidth: isSelected ? 2.2 : 1
                                )
                        }

                    Text("Aa")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(textPreviewColor)
                }

                Text(theme.title)
                    .font(.caption2.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? accentBlue : .primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.title)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityValue(isSelected ? "已选择" : "")
        .accessibilityIdentifier("webImport.paperTheme.\(theme.rawValue)")
    }

    private func sectionHeader(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    // MARK: - 右侧矢量 PDF 预览区

    private var previewPane: some View {
        VStack(spacing: 0) {
            if let artifact = previewArtifact {
                previewStatusBar(artifact: artifact)
                Divider()
            }

            ZStack {
                if let artifact = previewArtifact {
                    WebImportPDFPreviewView(
                        url: artifact.pdfFileURL,
                        layoutMode: options.layoutMode
                    )
                    .accessibilityIdentifier("webImport.pdfPreview")

                    if isRenderingPreview {
                        VStack {
                            HStack {
                                Spacer()
                                HStack(spacing: 6) {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                    Text("更新预览…")
                                        .font(.caption.weight(.medium))
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                                .padding(12)
                            }
                            Spacer()
                        }
                    }
                } else if isExtracting {
                    VStack(spacing: 12) {
                        ProgressView()
                            .scaleEffect(1.1)
                        Text("正在解析网页正文并排版…")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("实时矢量 PDF 预览")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("输入网页链接并点击「解析」，即可在此预览排版效果并调整分页、留白与纸张底色。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 280)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func previewStatusBar(artifact: WebImportPDFArtifact) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                statusBadge(
                    icon: "doc.plaintext",
                    text: "\(artifact.pageCount) 页",
                    identifier: "webImport.badge.pageCount"
                )
                statusBadge(
                    icon: "list.bullet.indent",
                    text: "\(artifact.outlineCount) 条目录",
                    identifier: "webImport.badge.outlineCount"
                )
                if let host = artifact.sourceURL.host(), !host.isEmpty {
                    statusBadge(
                        icon: "globe",
                        text: host,
                        identifier: "webImport.badge.host"
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("webImport.previewStatus")
    }

    private func statusBadge(icon: String, text: String, identifier: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accentBlue)
                .accessibilityHidden(true)
            Text(text)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 底部主操作栏

    private var footerBar: some View {
        HStack(spacing: 12) {
            if let artifact = previewArtifact {
                VStack(alignment: .leading, spacing: 2) {
                    Text(artifact.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(options.layoutMode.title) · \(options.marginPreset.title)留白 · \(options.paperTheme.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text("解析完成后即可导入书库并开始批注")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Button {
                confirmImport()
            } label: {
                HStack(spacing: 8) {
                    if isImporting {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                    } else {
                        Image(systemName: "square.and.arrow.down.on.square")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text("导入为笔记")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .background(
                    canConfirmImport ? AnyShapeStyle(accentBlue.gradient) : AnyShapeStyle(Color.secondary.opacity(0.35)),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(!canConfirmImport)
            .accessibilityIdentifier("webImport.confirmImportButton")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(uiColor: .systemBackground))
    }

    // MARK: - 交互逻辑

    private func triggerFetch() {
        let raw = urlInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }

        cancelAllTasks()
        errorMessage = nil
        isExtracting = true

        fetchTask = Task {
            do {
                let article = try await coordinator.extractArticle(from: raw)
                try Task.checkCancellation()

                extractedArticle = article
                titleDraft = article.title
                options.customTitle = article.title

                isRenderingPreview = true
                let artifact = try await coordinator.renderPreviewPDF(from: article, options: options)
                try Task.checkCancellation()

                previewArtifact = artifact
                isExtracting = false
                isRenderingPreview = false
            } catch is CancellationError {
                isExtracting = false
                isRenderingPreview = false
            } catch let error as WebImportError where error == .cancelled {
                isExtracting = false
                isRenderingPreview = false
            } catch {
                errorMessage = error.localizedDescription
                isExtracting = false
                isRenderingPreview = false
            }
        }
    }

    private func schedulePreviewRerender() {
        guard let article = extractedArticle, !isExtracting else { return }
        rerenderTask?.cancel()
        let snapshotOptions = options

        rerenderTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(180))
                try Task.checkCancellation()
                isRenderingPreview = true
                let artifact = try await coordinator.renderPreviewPDF(from: article, options: snapshotOptions)
                try Task.checkCancellation()
                previewArtifact = artifact
                errorMessage = nil
                isRenderingPreview = false
            } catch is CancellationError {
                isRenderingPreview = false
            } catch {
                errorMessage = error.localizedDescription
                isRenderingPreview = false
            }
        }
    }

    private func confirmImport() {
        guard let artifact = previewArtifact, !isImporting else { return }
        isImporting = true
        errorMessage = nil

        do {
            let notebook = try coordinator.commitImport(artifact, into: library, folderID: folderID)
            isImporting = false
            dismiss()
            DispatchQueue.main.async {
                onImported(notebook)
            }
        } catch {
            errorMessage = error.localizedDescription
            isImporting = false
        }
    }

    private func cancelAllTasks() {
        fetchTask?.cancel()
        fetchTask = nil
        rerenderTask?.cancel()
        rerenderTask = nil
        coordinator.cancelCurrentTask()
    }
}

// MARK: - PDFKit 实时预览封装

private struct WebImportPDFPreviewView: UIViewRepresentable {
    let url: URL
    let layoutMode: WebImportLayoutMode

    func makeUIView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.backgroundColor = .secondarySystemGroupedBackground
        pdfView.pageShadowsEnabled = true
        return pdfView
    }

    func updateUIView(_ pdfView: PDFView, context: Context) {
        pdfView.displaysPageBreaks = (layoutMode == .paginatedA4)
        if context.coordinator.loadedURL != url {
            context.coordinator.loadedURL = url
            pdfView.document = PDFDocument(url: url)
            pdfView.autoScales = true
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator {
        var loadedURL: URL?
    }
}

// MARK: - iPad 宽屏分栏弹窗尺寸适配

private struct WebImportSheetSizingModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.presentationSizing(.page)
        } else {
            content
        }
    }
}

// MARK: - Hex 颜色辅助

private extension UIColor {
    convenience init?(hexString: String) {
        let cleaned = hexString
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b, alpha: 1.0)
    }
}

#Preview {
    WebImportSheetView(initialURL: "https://example.com/swiftui-guide", onImported: { _ in })
        .environment(LibraryModel())
}
