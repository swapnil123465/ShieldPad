import WebKit
import XCTest
@testable import ShieldPad

@MainActor
final class ShieldPadTests: XCTestCase {
    /// Proves that the entire CI-generated AdGuard + Peter Lowe blockerList.json compiles
    /// inside Apple's real WebKit Content Blocker compiler on iPad Simulator with zero errors.
    func testAdGuardBlockerListCompilesInRealWebKit() async throws {
        let hostBundle = Bundle(for: ShieldBrowserController.self)
        let url = try XCTUnwrap(
            hostBundle.url(forResource: "blockerList", withExtension: "json"),
            "blockerList.json must be bundled into ShieldPad.app"
        )
        let jsonString = try String(contentsOf: url, encoding: .utf8)
        let decoded = try JSONDecoder().decode([ContentBlockerRule].self, from: Data(jsonString.utf8))
        XCTAssertGreaterThan(decoded.count, 200, "Expected at least 200 compiled content blocker rules")

        let start = Date()
        let compiled: WKContentRuleList = try await withCheckedThrowingContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "ShieldPadSimulatorTestRules",
                encodedContentRuleList: jsonString
            ) { list, error in
                if let list {
                    continuation.resume(returning: list)
                } else {
                    let message = error?.localizedDescription ?? "Unknown WebKit compile error"
                    continuation.resume(throwing: NSError(domain: "ShieldPadTests", code: -1, userInfo: [NSLocalizedDescriptionKey: message]))
                }
            }
        }
        let elapsed = Date().timeIntervalSince(start)
        print("ShieldPadTests: Compiled \(decoded.count) WebKit Content Blocker rules in \(String(format: "%.2f", elapsed))s")
        XCTAssertEqual(compiled.identifier, "ShieldPadSimulatorTestRules")
    }

    /// Simulates a WordPress/streaming page (like hdhub4u) with both real delegated button clicks
    /// AND click-hijack popups, verifying that real buttons work while all popup attacks are blocked.
    func testShieldBrowserBlocksPopupsWhileAllowingRealButtons() async throws {
        let controller = ShieldBrowserController()
        controller.webView.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let html = """
        <!DOCTYPE html>
        <html>
        <head><title>Streaming Button & Popup Test</title></head>
        <body>
          <button id="downloadQualityBtn" type="button">1080p Download</button>
          <div id="status">WAITING</div>
          <script>
            // Delegated document click handler (just like WordPress/jQuery buttons)
            document.addEventListener('click', function(e) {
              if (e.target && e.target.id === 'downloadQualityBtn') {
                document.getElementById('status').textContent = 'QUALITY_SELECTED';
              }
            });

            window.runButtonAndPopupTest = function() {
              document.getElementById('downloadQualityBtn').click();

              window.open('https://rotating-popunder-777.xyz/click', '_blank');

              var a = document.createElement('a');
              a.href = 'https://evil-redirect-123.xyz/offer';
              a.target = '_blank';
              a.click();

              var f = document.createElement('form');
              f.action = 'https://monetag-pop-456.xyz/go';
              f.target = '_blank';
              f.method = 'GET';
              f.submit();

              return document.getElementById('status').textContent;
            };
          </script>
        </body>
        </html>
        """

        controller.webView.loadHTMLString(html, baseURL: URL(string: "https://hdhub4u.example/"))

        var isReady = false
        for _ in 0..<60 {
            if let ready = try? await controller.webView.evaluateJavaScript("typeof window.runButtonAndPopupTest === 'function'") as? Bool,
               ready {
                isReady = true
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(isReady, "Timed out waiting for test HTML page to load in WKWebView")

        let status = try await controller.webView.evaluateJavaScript("window.runButtonAndPopupTest();") as? String
        XCTAssertEqual(status, "QUALITY_SELECTED", "Legitimate delegated button click must succeed")

        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertGreaterThanOrEqual(
            controller.blockedCount,
            3,
            "Expected ShieldPad to block all 3 popup attack vectors while allowing the real button"
        )
        XCTAssertEqual(
            controller.webView.url?.host,
            "hdhub4u.example",
            "Current page must remain on hdhub4u.example without being hijacked"
        )
    }

    /// Verifies end-to-end file downloading inside ShieldBrowser via WKDownloadDelegate
    /// all the way to saving a verified file into Documents/Downloads on Apple iPad Simulator.
    func testShieldBrowserEndToEndFileDownload() async throws {
        let controller = ShieldBrowserController()
        controller.webView.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
        let html = """
        <!DOCTYPE html>
        <html>
        <body>
          <a id="dlBtn" download="shieldpad-test.txt" href="data:application/octet-stream;base64,SGVsbG8gU2hpZWxkUGFkIERvd25sb2FkIQ==">Download</a>
        </body>
        </html>
        """

        controller.webView.loadHTMLString(html, baseURL: URL(string: "https://hubdrive.example/"))

        var ready = false
        for _ in 0..<60 {
            if let exists = try? await controller.webView.evaluateJavaScript("Boolean(document.getElementById('dlBtn'))") as? Bool,
               exists {
                ready = true
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(ready, "Timed out waiting for download page to load")

        _ = try await controller.webView.evaluateJavaScript("document.getElementById('dlBtn').click(); true;")

        var downloadedURL: URL?
        for _ in 0..<40 {
            if let fileURL = controller.lastDownloadedFileURL {
                downloadedURL = fileURL
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }

        let fileURL = try XCTUnwrap(downloadedURL, "Expected WKDownloadDelegate to save the downloaded file")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Downloaded file must exist on disk")
        let contents = try String(contentsOf: fileURL, encoding: .utf8)
        XCTAssertEqual(contents, "Hello ShieldPad Download!")
        try? FileManager.default.removeItem(at: fileURL)
    }

    func testDomainNormalizationAndRuleEngine() {
        XCTAssertEqual(ProtectionSettings.normalizeDomain("https://www.HDHub4u.tv/movie/123"), "hdhub4u.tv")
        XCTAssertEqual(ShieldBrowserController.rootDomain(of: "cdn.sub.hdhub4u.tv"), "hdhub4u.tv")
        XCTAssertTrue(ShieldBrowserController.isKnownAdHost("cdn.popads.net"))
        XCTAssertFalse(ShieldBrowserController.isKnownAdHost("hdhub4u.tv"))
    }
}
