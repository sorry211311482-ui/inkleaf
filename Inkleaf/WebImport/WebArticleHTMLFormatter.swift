import Foundation

/// 将抽取后的网页正文渲染为可打印的完整 HTML。
///
/// 输出面向离屏 `WKWebView` + `UIPrintPageRenderer` / `createPDF`：
/// - 语义结构保留（h1-h3、pre/code、table、figure/img、blockquote）；
/// - 代码块强制软换行，避免横向截断；
/// - 关键块设置 `break-inside: avoid`，避免分页被拦腰切断；
/// - 仅使用 data: / about: / http(s) 远程图片，不执行脚本。
enum WebArticleHTMLFormatter {
    static func makeDocument(from article: WebExtractedArticle, options: WebImportOptions) -> String {
        let theme = options.paperTheme
        let margin = options.marginPreset.points
        let title = escape(options.customTitle?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                           ?? article.title.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
                           ?? "网页导入")
        let source = escape(article.finalURL.host ?? article.sourceURL.host ?? article.sourceURL.absoluteString)
        let byline = article.byline?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let metaParts = ([source] + (byline.map { [escape($0)] } ?? [])).joined(separator: " · ")

        return """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <base href="\(escape(article.finalURL.absoluteString))">
        <style>
        :root {
          --bg: \(theme.backgroundHex);
          --text: \(theme.textHex);
          --secondary: \(theme.secondaryTextHex);
          --code-bg: \(theme.codeBackgroundHex);
          --border: \(theme.borderHex);
          --link: \(theme.linkHex);
          --margin: \(margin)pt;
        }
        @page { margin: 0; }
        html, body {
          margin: 0;
          padding: 0;
          background: var(--bg);
          color: var(--text);
          -webkit-print-color-adjust: exact;
          print-color-adjust: exact;
        }
        body {
          font-family: -apple-system, "PingFang SC", "Helvetica Neue", "Source Han Sans SC", "Noto Sans CJK SC", serif;
          font-size: 12.5pt;
          line-height: 1.72;
          word-break: normal;
          overflow-wrap: break-word;
        }
        .page {
          box-sizing: border-box;
          padding: var(--margin);
          width: 100%;
        }
        .article-header {
          margin: 0 0 20pt 0;
          padding: 0 0 14pt 0;
          border-bottom: 0.75pt solid var(--border);
        }
        .article-title {
          margin: 0 0 8pt 0;
          font-size: 24pt;
          line-height: 1.28;
          font-weight: 700;
          letter-spacing: 0.01em;
          color: var(--text);
        }
        .article-meta {
          margin: 0;
          font-size: 9.5pt;
          line-height: 1.5;
          color: var(--secondary);
        }
        .content > :first-child { margin-top: 0; }
        .content > :last-child { margin-bottom: 0; }
        h1, h2, h3, h4, h5, h6 {
          color: var(--text);
          line-height: 1.35;
          font-weight: 700;
          margin: 1.1em 0 0.45em;
          break-after: avoid;
          page-break-after: avoid;
        }
        h1 { font-size: 20pt; }
        h2 { font-size: 16.5pt; }
        h3 { font-size: 14pt; }
        p, ul, ol, blockquote, pre, table, figure, hr {
          margin: 0 0 0.9em 0;
        }
        ul, ol { padding-left: 1.4em; }
        li { margin: 0.2em 0; }
        a { color: var(--link); text-decoration: underline; text-decoration-thickness: 0.75pt; }
        blockquote {
          margin-left: 0;
          padding: 0.2em 0 0.2em 0.9em;
          border-left: 3pt solid var(--border);
          color: var(--secondary);
        }
        code {
          font-family: "SF Mono", Menlo, Monaco, Consolas, "Liberation Mono", monospace;
          font-size: 0.9em;
          background: var(--code-bg);
          padding: 0.08em 0.28em;
          border-radius: 3pt;
        }
        pre {
          background: var(--code-bg);
          border: 0.75pt solid var(--border);
          border-radius: 6pt;
          padding: 10pt 12pt;
          overflow: visible;
          white-space: pre-wrap;
          overflow-wrap: anywhere;
          word-break: break-word;
          tab-size: 2;
          -webkit-tab-size: 2;
        }
        pre code {
          display: block;
          background: transparent;
          padding: 0;
          border-radius: 0;
          white-space: inherit;
          overflow-wrap: inherit;
          word-break: inherit;
          font-size: 9.5pt;
          line-height: 1.6;
        }
        table {
          width: 100%;
          border-collapse: collapse;
          table-layout: fixed;
          font-size: 10.5pt;
        }
        th, td {
          border: 0.75pt solid var(--border);
          padding: 6pt 7pt;
          vertical-align: top;
          overflow-wrap: anywhere;
          word-break: break-word;
        }
        th { background: var(--code-bg); font-weight: 600; }
        img, svg, video {
          max-width: 100%;
          height: auto;
          display: block;
        }
        figure { margin: 0 0 1em 0; }
        figcaption {
          margin-top: 6pt;
          font-size: 9.5pt;
          color: var(--secondary);
          line-height: 1.5;
        }
        hr {
          border: 0;
          border-top: 0.75pt solid var(--border);
        }
        pre, table, blockquote, figure, img, tr, thead, tbody {
          break-inside: avoid;
          page-break-inside: avoid;
        }
        h1, h2, h3 { break-inside: avoid; }
        </style>
        </head>
        <body>
          <article class="page">
            <header class="article-header">
              <h1 class="article-title">\(title)</h1>
              <p class="article-meta">\(metaParts)</p>
            </header>
            <div class="content">
              \(article.sanitizedHTML)
            </div>
          </article>
        </body>
        </html>
        """
    }

    private static func escape(_ string: String) -> String {
        var out = ""
        out.reserveCapacity(string.count)
        for scalar in string.unicodeScalars {
            switch scalar {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&#39;")
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
