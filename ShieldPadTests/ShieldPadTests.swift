import WebKit
import XCTest
@testable import ShieldPad

@MainActor
final class ShieldPadTests: XCTestCase {
    /// Proves that the entire CI-generated AdGuard + EasyList blockerList.json compiles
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

    /// Simulates hdhub4u-style click-hijack popups (window.open, synthetic <a target="_blank">.click(),
    /// hidden <form target="_blank">.submit(), and document click-hijack listeners) inside a real
    /// WKWebView on iPad Simulator and verifies ShieldPad blocks them.
    func testShieldBrowserBlocksClickHijackPopupsInLiveWKWebView() async throws {
        let controller = ShieldBrowserController()
        let html = """
        <!DOCTYPE html>
        <html>
        <head><title>Streaming Test</title></head>
        <body>
          <a id="movieIcon" href="https://hdhub4u.example/movie-1">Watch Movie</a>
          <script>
            document.addEventListener('click', function() {
              window.open('https://random-ad-9981.xyz/pop', '_blank');
            }, true);

            window.runPopupAttacks = function() {
              // 1) Direct window.open to rotating ad domain
              window.open('https://rotating-popunder-777.xyz/click', '_blank');

              // 2) Synthetic hidden <a target="_blank">.click()
              var a = document.createElement('a');
              a.href = 'https://evil-redirect-123.xyz/offer';
              a.target = '_blank';
              a.click();

              // 3) Hidden <form target="_blank">.submit()
              var f = document.createElement('form');
              f.action = 'https://monetag-pop-456.xyz/go';
              f.target = '_blank';
              f.method = 'GET';
              f.submit();
              return true;
            };
          </script>
        </body>
        </html>
        """

        controller.webView.loadHTMLString(html, baseURL: URL(string: "https://hdhub4u.example/"))

        // Wait cleanly until the cold Simulator WKWebView finishes executing the page script (up to 15s).
        var isReady = false
        for _ in 0..<60 {
            if let ready = try? await controller.webView.evaluateJavaScript("typeof window.runPopupAttacks === 'function'") as? Bool,
               ready {
                isReady = true
                break
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(isReady, "Timed out waiting for test HTML page to load in WKWebView")

        let result = try await controller.webView.evaluateJavaScript("window.runPopupAttacks();")
        XCTAssertEqual(result as? Bool, true)

        // Allow JS -> WKScriptMessageHandler bridge messages to arrive on main actor
        try await Task.sleep(nanoseconds: 500_000_000)

        XCTAssertGreaterThanOrEqual(
            controller.blockedCount,
            3,
            "Expected ShieldPad to block all 3 popup attack vectors (window.open, synthetic a.click, hidden form.submit)"
        )
        XCTAssertEqual(
            controller.webView.url?.host,
            "hdhub4u.example",
            "Current page must remain on hdhub4u.example without being hijacked"
        )
    }

    func testDomainNormalizationAndRuleEngine() {
        XCTAssertEqual(ProtectionSettings.normalizeDomain("https://www.HDHub4u.tv/movie/123"), "hdhub4u.tv")
        XCTAssertEqual(ShieldBrowserController.rootDomain(of: "cdn.sub.hdhub4u.tv"), "hdhub4u.tv")
        XCTAssertTrue(ShieldBrowserController.isKnownAdHost("cdn.popads.net"))
        XCTAssertFalse(ShieldBrowserController.isKnownAdHost("hdhub4u.tv"))
    }
}
