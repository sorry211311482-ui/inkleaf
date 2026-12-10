import Foundation
import WebKit

/// Loads documentation in an offscreen web view and returns a standalone HTML fragment.
@MainActor
final class WebContentExtractor: WebContentExtracting {
    private let timeout: Duration
    private var currentExtraction: PageExtraction?
    var activeWebView: WKWebView? { currentExtraction?.webView }

    init(timeout: Duration = .seconds(20)) {
        self.timeout = timeout
    }

    func extractArticle(from rawURL: String) async throws -> WebExtractedArticle {
        let sourceURL = try WebURLCleaner.clean(rawURL)
        return try await extract(from: sourceURL) { $0.load(URLRequest(url: sourceURL)) }
    }

    /// Local fixture entry point. Relative resources resolve just as they do on a loaded page.
    func extractArticle(fromHTML html: String, baseURL: URL?, sourceURL: URL) async throws -> WebExtractedArticle {
        try await extract(from: sourceURL) { $0.loadHTMLString(html, baseURL: baseURL ?? sourceURL) }
    }

    func cancelCurrentExtraction() {
        currentExtraction?.cancel()
    }

    private func extract(
        from sourceURL: URL,
        load: (WKWebView) -> WKNavigation?
    ) async throws -> WebExtractedArticle {
        guard !Task.isCancelled else { throw WebImportError.cancelled }
        cancelCurrentExtraction()
        let extraction = PageExtraction(sourceURL: sourceURL)
        currentExtraction = extraction
        defer {
            if currentExtraction === extraction { currentExtraction = nil }
        }
        return try await extraction.run(timeout: timeout, load: load)
    }

    @MainActor
    private final class PageExtraction: NSObject, WKNavigationDelegate {
        private struct Page: Decodable {
            let pageURL: URL?
            let title: String
            let siteName: String?
            let byline: String?
            let html: String
            let headings: [WebExtractedHeading]
        }

        private let sourceURL: URL
        private var continuation: CheckedContinuation<WebExtractedArticle, Error>?
        private var deadline: Task<Void, Never>?
        private var navigation: WKNavigation?
        private(set) var webView: WKWebView?

        init(sourceURL: URL) {
            self.sourceURL = sourceURL
        }

        func run(
            timeout: Duration,
            load: (WKWebView) -> WKNavigation?
        ) async throws -> WebExtractedArticle {
            do {
                let article: WebExtractedArticle = try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<WebExtractedArticle, Error>) in
                        guard !Task.isCancelled else {
                            continuation.resume(throwing: WebImportError.cancelled)
                            return
                        }
                        self.continuation = continuation
                        let configuration = WKWebViewConfiguration()
                        configuration.websiteDataStore = .nonPersistent()
                        // A tablet-sized viewport gives responsive pages a layout without showing UI.
                        let view = WKWebView(
                            frame: CGRect(x: 0, y: 0, width: 1024, height: 768),
                            configuration: configuration
                        )
                        webView = view
                        view.navigationDelegate = self
                        deadline = Task { [weak self] in
                            do {
                                try await Task.sleep(for: timeout)
                                self?.finish(.failure(WebImportError.loadTimedOut))
                            } catch {
                                // Normal completion and cancellation both cancel the deadline.
                            }
                        }
                        navigation = load(view)
                        if navigation == nil {
                            finish(.failure(WebImportError.networkFailed("网页未能开始加载。")))
                        }
                    }
                } onCancel: { [weak self] in
                    Task { @MainActor in self?.cancel() }
                }
                if Task.isCancelled { throw WebImportError.cancelled }
                return article
            } catch {
                if Task.isCancelled { throw WebImportError.cancelled }
                throw error
            }
        }

        func cancel() {
            finish(.failure(WebImportError.cancelled))
        }

        private func finish(_ result: Result<WebExtractedArticle, Error>) {
            guard let continuation else { return }
            self.continuation = nil
            deadline?.cancel()
            deadline = nil
            navigation = nil
            webView?.navigationDelegate = nil
            webView?.stopLoading()
            webView = nil
            continuation.resume(with: result)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            self.navigation = navigation
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard self.navigation === navigation else { return }
            webView.callAsyncJavaScript(
                WebContentExtractor.extractScript,
                arguments: [:],
                in: nil,
                in: .defaultClient
            ) { [weak self, weak navigation] result in
                guard let self, let navigation, self.navigation === navigation else { return }
                do {
                    guard let json = try result.get() as? String else {
                        throw WebImportError.emptyContent
                    }
                    let page = try JSONDecoder().decode(Page.self, from: Data(json.utf8))
                    guard !page.html.isEmpty else { throw WebImportError.emptyContent }
                    let finalURL = page.pageURL.flatMap { url in
                        url.scheme == "http" || url.scheme == "https" ? url : nil
                    } ?? self.sourceURL
                    let article = WebExtractedArticle(
                        sourceURL: self.sourceURL,
                        finalURL: finalURL,
                        title: page.title.isEmpty ? (finalURL.host ?? finalURL.absoluteString) : page.title,
                        siteName: page.siteName,
                        byline: page.byline,
                        sanitizedHTML: page.html,
                        headings: page.headings
                    )
                    self.finish(.success(article))
                } catch let error as WebImportError {
                    self.finish(.failure(error))
                } catch {
                    self.finish(.failure(WebImportError.networkFailed(error.localizedDescription)))
                }
            }
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
        ) {
            if navigationResponse.isForMainFrame,
               let response = navigationResponse.response as? HTTPURLResponse,
               response.statusCode >= 400 {
                decisionHandler(.cancel)
                finish(.failure(WebImportError.networkFailed("HTTP \(response.statusCode)")))
                return
            }
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard self.navigation === navigation else { return }
            // WebKit also cancels the old navigation when the page starts a replacement load.
            guard (error as? URLError)?.code != .cancelled else { return }
            finish(.failure(WebImportError.networkFailed(error.localizedDescription)))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            self.webView(webView, didFail: navigation, withError: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            finish(.failure(WebImportError.networkFailed("网页进程已结束。")))
        }
    }

    private static let extractScript = #"""
        const normalize = (value) => value?.replace(/\s+/g, " ").trim() || "";
        const semanticRoot = "article, main, [role='main']";
        const fallbackRoot = "body, section, div";
        const headingSelector = "h1, h2, h3";
        const noise = [
            "nav", "aside", "footer", "script", "style", "noscript", "template",
            "iframe", "object", "embed", "svg", "form", "dialog", "button",
            "input", "select", "textarea", "canvas", "video", "audio",
            "[hidden]", "[inert]", "[aria-hidden='true']", "[role='banner']",
            "[role='navigation']", "[role='complementary']", "[role='contentinfo']",
            "[role='dialog']", "[role='alertdialog']", "[aria-modal='true']",
            ".sr-only", ".visually-hidden", ".screen-reader-only",
            ".sidebar", "#sidebar", ".sidebar-nav", ".sidebar-container",
            ".theme-doc-sidebar-container", ".theme-doc-toc-desktop", ".theme-doc-toc-mobile",
            ".toc", "#toc", ".table-of-contents", "#table-of-contents",
            ".breadcrumbs", ".breadcrumb", "#breadcrumbs", "[aria-label='breadcrumb' i]",
            ".cookie-banner", "#cookie-banner", ".cookie-consent", "#cookie-consent",
            "#onetrust-banner-sdk", ".ad", ".ads", ".ad-slot", ".ad-banner",
            ".advertisement", "[data-ad-slot]", "a.hash-link", "a.header-anchor",
            "a.anchor-link", "a[aria-label='Permalink' i]",
        ].join(",");
        const kept = new Set(("article section div header h1 h2 h3 h4 h5 h6 p br hr " +
            "ul ol li dl dt dd pre code kbd samp blockquote figure figcaption img " +
            "table caption colgroup col thead tbody tfoot tr th td " +
            "a strong b em i u s del ins mark small sup sub span details summary").split(" "));
        const numericAttributes = { ol: ["start"], td: ["colspan", "rowspan"], th: ["colspan", "rowspan"] };

        const absoluteWebURL = (value) => {
            if (!value?.trim()) return null;
            try {
                const url = new URL(value, document.baseURI);
                return ["http:", "https:"].includes(url.protocol) ? url.href : null;
            } catch {
                return null;
            }
        };

        function firstSrcsetURL(srcset) {
            let rest = srcset || "";
            while ((rest = rest.replace(/^[\s,]+/, ""))) {
                const token = rest.match(/^\S+/)[0];
                const url = absoluteWebURL(token.replace(/,+$/, ""));
                if (url) return url;
                // Commas can occur inside a URL. Skip descriptors through the next separator.
                rest = rest.slice(token.length);
                if (!token.endsWith(",")) rest = rest.replace(/^[^,]*,?/, "");
            }
            return null;
        }

        function imageURL(element) {
            const src = element.getAttribute("src");
            return absoluteWebURL(element.getAttribute("data-src")) ||
                absoluteWebURL(element.getAttribute("data-lazy-src")) ||
                firstSrcsetURL(element.getAttribute("data-srcset") || element.getAttribute("srcset")) ||
                absoluteWebURL(element.currentSrc) || absoluteWebURL(src) ||
                (/^data:image\/(?:png|jpeg|gif|webp|avif);base64,[a-z0-9+/=\s]+$/i.test(src) ? src : null);
        }

        function isNoise(element) {
            if (element.namespaceURI !== "http://www.w3.org/1999/xhtml" || element.matches(noise)) return true;
            if (element.localName === "header") {
                const siteNavigation = !element.closest(semanticRoot) && element.querySelector("nav, [role='navigation']");
                if (siteNavigation || !element.querySelector(headingSelector)) return true;
            }
            const style = getComputedStyle(element);
            return style.display === "none" || style.visibility === "hidden" ||
                style.visibility === "collapse" || style.opacity === "0" || style.contentVisibility === "hidden";
        }

        function snapshot() {
            const included = new WeakSet();
            const images = new WeakMap();
            const output = document.implementation.createHTMLDocument("");
            let bestSemantic = { score: 0 };
            let bestFallback = { score: 0 };

            // Score visible text and figures in one pass so nested layout containers are cheap to compare.
            function measure(node) {
                const metrics = { text: 0, links: 0, elements: 0, images: 0 };
                if (node.nodeType === Node.TEXT_NODE) {
                    metrics.text = normalize(node.data).length;
                    return metrics;
                }
                if (node.nodeType !== Node.ELEMENT_NODE || isNoise(node)) return metrics;
                if (node.localName === "details" && !node.open) {
                    const summary = node.querySelector(":scope > summary");
                    if (summary) return measure(summary);
                    return metrics;
                }
                included.add(node);
                metrics.elements = 1;
                if (node.localName === "img") {
                    const url = imageURL(node);
                    if (url) {
                        images.set(node, url);
                        metrics.images = 1;
                    }
                }
                for (const child of node.childNodes) {
                    const nested = measure(child);
                    metrics.text += nested.text;
                    metrics.links += nested.links;
                    metrics.elements += nested.elements;
                    metrics.images += nested.images;
                }
                if (node.localName === "a") metrics.links = metrics.text;
                const readable = metrics.text - 0.8 * metrics.links;
                if (node.matches(semanticRoot)) {
                    const score = (readable + 32 * metrics.images) * (node.localName === "article" ? 1.12 : 1);
                    if (score > bestSemantic.score) bestSemantic = { node, score };
                }
                if (node.matches(fallbackRoot)) {
                    const density = readable / (readable + 16 * metrics.elements);
                    const score = readable * density + 32 * metrics.images;
                    if (score > bestFallback.score) bestFallback = { node, score };
                }
                return metrics;
            }

            function copy(node, parent) {
                if (node.nodeType === Node.TEXT_NODE) {
                    parent.append(output.createTextNode(node.data));
                    return;
                }
                if (node.nodeType !== Node.ELEMENT_NODE) return;
                if (node.localName === "details" && !node.open) {
                    const summary = node.querySelector(":scope > summary");
                    if (summary) copy(summary, parent);
                    return;
                }
                if (!included.has(node)) return;
                const tag = node.localName;
                if (!kept.has(tag)) {
                    for (const child of node.childNodes) copy(child, parent);
                    return;
                }
                if (tag === "img" && !images.has(node)) return;
                const element = output.createElement(tag);
                if (tag === "img") {
                    element.setAttribute("src", images.get(node));
                    element.setAttribute("alt", node.getAttribute("alt") || "");
                }
                if (tag === "a") {
                    const href = absoluteWebURL(node.getAttribute("href"));
                    if (href) element.setAttribute("href", href);
                }
                if (tag === "pre" || tag === "code") {
                    const language = [...node.classList].filter((name) => /^(?:language|lang)-[\w+.#-]+$/.test(name));
                    if (language.length) element.className = language.join(" ");
                }
                if (tag === "details") element.open = true;
                for (const attribute of numericAttributes[tag] || []) {
                    const value = node.getAttribute(attribute);
                    if (/^-?\d+$/.test(value)) element.setAttribute(attribute, value);
                }
                parent.append(element);
                for (const child of node.childNodes) copy(child, element);
            }

            const fragment = output.body;
            if (document.body) measure(document.body);
            const root = bestSemantic.node || bestFallback.node;
            if (root) {
                for (const child of root.childNodes) copy(child, fragment);
            }
            // Use the cleaned tree for headings so scripts, hidden labels and permalink icons never enter the outline.
            const headings = [...fragment.querySelectorAll(headingSelector)].flatMap((heading) => {
                const text = normalize(heading.textContent);
                if (!text) return [];
                return [{ heading, text, level: Number(heading.localName[1]) }];
            }).map(({ heading, text, level }, index) => {
                const anchorID = "ink-h-" + (index + 1);
                heading.setAttribute("data-inkleaf-heading", anchorID);
                return { anchorID, text, level };
            });
            const meta = (selector) => normalize(document.querySelector(selector)?.content) || null;
            return {
                pageURL: location.href,
                title: headings.find((heading) => heading.level === 1)?.text ||
                    meta("meta[property='og:title']") || normalize(document.title) || headings[0]?.text || "",
                siteName: meta("meta[property='og:site_name']"),
                byline: meta("meta[name='author']"),
                html: normalize(fragment.textContent) || fragment.querySelector("img") ? fragment.innerHTML.trim() : "",
                headings,
            };
        }

        // Hydration often continues after didFinish. Watch for changes to the extracted content,
        // so unrelated mutations such as a changing footer do not reset the quiet window.
        let dirty = false;
        const observer = new MutationObserver(() => { dirty = true; });
        observer.observe(document.documentElement, {
            subtree: true, childList: true, characterData: true, attributes: true,
        });
        try {
            const start = performance.now();
            let page = snapshot();
            let serialized = JSON.stringify(page);
            let lastChange = performance.now();
            let lastSample = lastChange;
            while (true) {
                await new Promise((resolve) => setTimeout(resolve, 100));
                // CSS transitions and lazy image selection can change without a DOM mutation.
                if (dirty || page.pageURL !== location.href || performance.now() - lastSample >= 500) {
                    dirty = false;
                    const next = snapshot();
                    const nextSerialized = JSON.stringify(next);
                    lastSample = performance.now();
                    if (serialized !== nextSerialized) {
                        page = next;
                        serialized = nextSerialized;
                        lastChange = lastSample;
                    }
                }
                const now = performance.now();
                const gracePeriod = page.html ? 750 : 1500;
                if (now - start >= gracePeriod && now - lastChange >= 400) return serialized;
            }
        } finally {
            observer.disconnect();
        }
        """#
}
