import WebKit
import XCTest
@testable import Inkleaf

final class WebContentExtractorTests: XCTestCase {
    private let sourceURL = URL(string: "https://docs.example.test/guide/start")!

    func testCleansSharedClaudeDocumentationURL() throws {
        let rawURL = "code.claude.com/docs/en/how-claude-code-works?utm_source=chatgpt.com"
        XCTAssertEqual(try WebURLCleaner.clean(rawURL).absoluteString,
                       "https://code.claude.com/docs/en/how-claude-code-works")
    }

    func testRemovesCommonTrackingParameters() throws {
        let rawURL = "https://example.com/?fbclid=1&gclid=2&yclid=3&mc_cid=4&mc_eid=5"
            + "&ref=6&spm=7&_hsenc=8&_hsmi=9&igshid=10&si=11&feature=12&msclkid=13&view=full"
        XCTAssertEqual(try WebURLCleaner.clean(rawURL).absoluteString, "https://example.com/?view=full")
    }

    func testRemovesAllUTMPrefixesIncludingEncodedAndUppercaseNames() throws {
        let rawURL = "https://example.com/?UTM_Future=1&%75tm_CAMPAIGN=2&utm_=3&custom_utm_source=4&referral=5"
        XCTAssertEqual(try WebURLCleaner.clean(rawURL).absoluteString,
                       "https://example.com/?custom_utm_source=4&referral=5")
    }

    func testTrimsOuterWhitespaceAndAddsHTTPS() throws {
        XCTAssertEqual(try WebURLCleaner.clean(" \n\t docs.example.com/guide \t").absoluteString,
                       "https://docs.example.com/guide")
        XCTAssertEqual(try WebURLCleaner.clean("//docs.example.com/guide").absoluteString,
                       "https://docs.example.com/guide")
    }

    func testPreservesHTTPAndExplicitPorts() throws {
        XCTAssertEqual(try WebURLCleaner.clean("http://localhost:8080/docs").absoluteString,
                       "http://localhost:8080/docs")
        XCTAssertEqual(try WebURLCleaner.clean("docs.example.com:8443/guide").absoluteString,
                       "https://docs.example.com:8443/guide")
        XCTAssertEqual(try WebURLCleaner.clean("[::1]:8443/guide").absoluteString,
                       "https://[::1]:8443/guide")
    }

    func testRejectsUnsupportedSchemes() {
        for (rawURL, scheme) in [
            ("javascript:alert(1)", "javascript"),
            ("FTP://example.com/docs", "ftp"),
            ("mailto:user@example.com", "mailto"),
            ("file:///tmp/docs.html", "file"),
            ("data:text/html,example", "data"),
        ] {
            XCTAssertThrowsError(try WebURLCleaner.clean(rawURL), rawURL) {
                XCTAssertEqual($0 as? WebImportError, .unsupportedScheme(scheme))
            }
        }
    }

    func testRejectsInvalidURLs() {
        for rawURL in ["", " \n ", "https://", "https:///docs", "not a url", "/relative/path",
                       "https://docs.example.com:99999", "https://docs.example.com:abc",
                       "https://docs..example.com", "https://%2F", "https://[not-v6]"] {
            XCTAssertThrowsError(try WebURLCleaner.clean(rawURL), rawURL) {
                XCTAssertEqual($0 as? WebImportError, .invalidURL)
            }
        }
    }

    func testPreservesBusinessParameterBytesOrderAndFragment() throws {
        let rawURL = "https://example.com/docs?q=one+two&gclid=x&tag=a&tag=b&flag&empty="
            + "&return=%2foriginal%3fx%3d1&sig=a%2Bb%252F#run%20a%20test"
        let cleanURL = "https://example.com/docs?q=one+two&tag=a&tag=b&flag&empty="
            + "&return=%2foriginal%3fx%3d1&sig=a%2Bb%252F#run%20a%20test"
        XCTAssertEqual(try WebURLCleaner.clean(rawURL).absoluteString, cleanURL)
    }

    func testRemovesQueryDelimiterWhenOnlyTrackersWerePresent() throws {
        XCTAssertEqual(try WebURLCleaner.clean("https://example.com/path?utm_medium=chat#install").absoluteString,
                       "https://example.com/path#install")
    }

    @MainActor
    func testCleansDocumentationAndKeepsOrderedHeadingsAndContent() async throws {
        let extractor = WebContentExtractor()
        let article = try await extractor.extractArticle(
            fromHTML: documentationHTML,
            baseURL: sourceURL,
            sourceURL: sourceURL
        )

        XCTAssertEqual(article.sourceURL, sourceURL)
        XCTAssertEqual(article.finalURL, sourceURL)
        XCTAssertEqual(article.title, "Sample SDK")
        XCTAssertEqual(article.siteName, "Example Documentation")
        XCTAssertEqual(article.byline, "SDK Team")
        XCTAssertEqual(article.headings, [
            WebExtractedHeading(anchorID: "ink-h-1", level: 1, text: "Sample SDK"),
            WebExtractedHeading(anchorID: "ink-h-2", level: 2, text: "Installation"),
            WebExtractedHeading(anchorID: "ink-h-3", level: 3, text: "Configuration"),
            WebExtractedHeading(anchorID: "ink-h-4", level: 2, text: "Next steps"),
        ])

        let html = article.sanitizedHTML
        for expected in [
            #"<h1 data-inkleaf-heading="ink-h-1">Sample SDK</h1>"#,
            #"<h2 data-inkleaf-heading="ink-h-2">Installation</h2>"#,
            #"<h3 data-inkleaf-heading="ink-h-3">Configuration</h3>"#,
            #"<h2 data-inkleaf-heading="ink-h-4">Next steps</h2>"#,
            "<p>Build your first client.</p>",
            "<ul><li>Install the SDK</li><li>Set your token</li></ul>",
            #"<pre><code class="language-swift"><span>let count = 2</span>"# + "\n"
                + "<span>  print(count)</span></code></pre>",
            "<th>Setting</th>", "<td>Enabled</td>",
            "<blockquote><p>Tokens expire after one hour.</p></blockquote>",
            #"src="https://docs.example.test/media/architecture.png" alt="Architecture""#,
            #"src="https://docs.example.test/guide/chart.png?size=1,2" alt="Chart""#,
            #"href="https://docs.example.test/reference#settings""#,
            "<a>Unsafe link text</a>",
        ] {
            XCTAssertTrue(html.contains(expected), "Missing \(expected) in \(html)")
        }
        for noise in [
            "Site masthead", "Global navigation", "Article sharing", "LEFT SIDEBAR", "ON THIS PAGE", "Breadcrumb path",
            "Site footer", "Accept cookies", "Promoted banner", "Hidden via attribute", "CSS hidden",
            "Hidden ancestor", "Screen reader text", "Runtime script", "COPY CODE", "outside article",
            "<script", "<style", "<iframe", "onclick", "onerror", "javascript:", "srcset=", "data-src=",
            "ink-h-99", "data:image/gif",
        ] {
            XCTAssertFalse(html.contains(noise), "Unexpected \(noise) in \(html)")
        }
    }

    @MainActor
    func testWaitsForClientRenderingAndUsesSPARoute() async throws {
        let html = """
            <!doctype html><html><head><title>Docs shell</title></head><body>
            <nav>Navigation</nav><div role="main"></div><footer></footer>
            <script>
              const main = document.querySelector('[role="main"]');
              setInterval(() => { document.querySelector('footer').textContent = Date.now(); }, 70);
              setTimeout(() => { main.innerHTML = '<h1>Client-rendered guide</h1>'; }, 900);
              setTimeout(() => {
                main.insertAdjacentHTML('beforeend', '<p>Hydrated after the first heading.</p>');
                history.replaceState(null, '', '/guide/hydrated#setup');
              }, 1150);
            </script>
            </body></html>
            """
        let extractor = WebContentExtractor()
        let article = try await extractor.extractArticle(fromHTML: html, baseURL: sourceURL, sourceURL: sourceURL)
        XCTAssertEqual(article.finalURL.absoluteString, "https://docs.example.test/guide/hydrated#setup")
        XCTAssertEqual(article.title, "Client-rendered guide")
        XCTAssertTrue(article.sanitizedHTML.contains("<p>Hydrated after the first heading.</p>"))
        XCTAssertFalse(article.sanitizedHTML.contains("Navigation"))
    }

    @MainActor
    func testFallsBackToReadableContainerWhenThereIsNoSemanticMain() async throws {
        let html = """
            <!doctype html><body>
            <div><a href="/plans">Choose a plan</a><a href="/login">Sign in</a></div>
            <div><h1>Reference</h1><p>Configure the client with an access token before calling the API.</p></div>
            <div><a href="/products">More products</a><a href="/account">My account</a></div>
            </body>
            """
        let article = try await WebContentExtractor().extractArticle(fromHTML: html, baseURL: nil, sourceURL: sourceURL)
        XCTAssertEqual(article.title, "Reference")
        XCTAssertTrue(article.sanitizedHTML.contains("Configure the client with an access token"))
        XCTAssertFalse(article.sanitizedHTML.contains("Choose a plan"))
        XCTAssertFalse(article.sanitizedHTML.contains("More products"))
    }

    @MainActor
    func testThrowsEmptyContentWhenOnlyNoiseIsVisible() async throws {
        let extractor = WebContentExtractor()
        let html = "<main><h1 hidden>Hidden title</h1><p> </p></main><aside>Navigation</aside>"
        do {
            _ = try await extractor.extractArticle(fromHTML: html, baseURL: nil, sourceURL: sourceURL)
            XCTFail("Expected emptyContent")
        } catch {
            XCTAssertEqual(error as? WebImportError, .emptyContent)
        }
        XCTAssertNil(extractor.activeWebView)
    }

    @MainActor
    func testThrowsLoadTimedOutAndReleasesView() async throws {
        let extractor = WebContentExtractor(timeout: .milliseconds(250))
        do {
            _ = try await extractor.extractArticle(
                fromHTML: "<article><p>Must await DOM stability.</p></article>",
                baseURL: nil,
                sourceURL: sourceURL
            )
            XCTFail("Expected loadTimedOut")
        } catch {
            XCTAssertEqual(error as? WebImportError, .loadTimedOut)
        }
        XCTAssertNil(extractor.activeWebView)
    }

    @MainActor
    func testTaskCancellationReleasesWebViewAndAllowsReuse() async throws {
        let extractor = WebContentExtractor()
        let html = "<title>Pending DOM stability</title><main></main>"
        let task = Task {
            try await extractor.extractArticle(fromHTML: html, baseURL: nil, sourceURL: sourceURL)
        }
        for _ in 0..<500 {
            if let webView = extractor.activeWebView, !webView.isLoading, webView.title == "Pending DOM stability" {
                break
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        let isReleased = { [weak webView = extractor.activeWebView] in webView == nil }
        XCTAssertEqual(extractor.activeWebView?.title, "Pending DOM stability")
        XCTAssertEqual(extractor.activeWebView?.isLoading, false)
        XCTAssertEqual(extractor.activeWebView?.configuration.websiteDataStore.isPersistent, false)
        XCTAssertNil(extractor.activeWebView?.window)
        task.cancel()

        do {
            _ = try await task.value
            XCTFail("Expected cancelled")
        } catch {
            XCTAssertEqual(error as? WebImportError, .cancelled)
        }
        XCTAssertNil(extractor.activeWebView)
        for _ in 0..<100 where !isReleased() {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(isReleased())

        let article = try await extractor.extractArticle(
            fromHTML: "<main><h1>Next import</h1></main>", baseURL: nil, sourceURL: sourceURL
        )
        XCTAssertEqual(article.title, "Next import")
        XCTAssertNil(extractor.activeWebView)
    }

    private let documentationHTML = """
        <!doctype html>
        <html><head>
          <title>Docs navigation title</title>
          <meta name="author" content="SDK Team">
          <meta property="og:site_name" content="Example Documentation">
          <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
          <style>.not-rendered { display: none } .transparent { opacity: 0 }</style>
        </head><body>
          <header><h1>Site masthead</h1><nav>Global navigation</nav></header>
          <div class="theme-doc-sidebar-container"><article><h1>LEFT SIDEBAR</h1></article></div>
          <main><article>
            <div class="breadcrumbs">Breadcrumb path</div>
            <header>
              <h1 data-inkleaf-heading="ink-h-99">Sample SDK<a class="hash-link" href="#sample">#</a></h1>
              <nav>Article sharing</nav>
            </header>
            <p>Build your first client.</p>
            <div class="theme-doc-toc-desktop"><h2>ON THIS PAGE</h2></div>
            <h2>Installation</h2>
            <ul><li>Install the SDK</li><li>Set your token</li></ul>
            <div><pre><code class="language-swift token"><span>let count = 2</span>
        <span>  print(count)</span></code></pre><button>COPY CODE</button></div>
            <h3>Configuration</h3>
            <table><thead><tr><th>Setting</th></tr></thead><tbody><tr><td>Enabled</td></tr></tbody></table>
            <blockquote><p>Tokens expire after one hour.</p></blockquote>
            <figure><img loading="lazy" data-src="../media/architecture.png" alt="Architecture"
              src="data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7" onerror="window.failed = true"></figure>
            <img loading="lazy" srcset="chart.png?size=1,2 1x, chart-large.png 2x" alt="Chart">
            <h2>Next steps</h2>
            <p><a href="/reference#settings" onclick="window.clicked = true">Reference</a></p>
            <p><a href="javascript:alert(1)">Unsafe link text</a></p>
            <header>Non-article controls</header>
            <p hidden>Hidden via attribute</p>
            <div class="not-rendered"><h2>CSS hidden</h2></div>
            <section class="transparent"><p>Hidden ancestor</p></section>
            <p class="sr-only">Screen reader text</p>
            <aside>Related navigation</aside>
            <div class="ad-banner">Promoted banner</div>
            <div class="cookie-consent">Accept cookies</div>
            <script>/* Runtime script */</script>
            <iframe title="Embedded frame"></iframe>
            <footer>Site footer</footer>
          </article><p>outside article</p></main>
        </body></html>
        """
}
