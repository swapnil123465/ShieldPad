import Foundation
import SwiftUI
import WebKit

/// Native WKWebView controller enforcing Apple WebKit Content Rule Lists (35,000+ AdGuard/EasyList rules),
/// MAIN-world page-guard.js popup interception, and Swift-level WKUIDelegate/WKNavigationDelegate firewalls.
@MainActor
final class ShieldBrowserController: NSObject, ObservableObject {
    @Published var urlString: String = ""
    @Published var currentTitle: String = "Shield Browser"
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var strictPopupMode: Bool = true
    @Published var blockedCount: Int = 0
    @Published var rulesCompiledCount: Int = 0
    @Published var isRulesReady: Bool = false
    @Published var lastBlockedPopupURL: URL?
    @Published var lastBlockedPopupReason: String?

    let webView: WKWebView

    private var toastDismissTask: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var allowedOnceHost: String?

    private static let adPopupHostKeywords: [String] = [
        "popads.net", "popcash.net", "propellerads.com", "propellerclick.com", "propellerpops.com",
        "adsterra.com", "highperformanceformat.com", "topcreativeformat.com", "profitablegatecpm.com",
        "effectivegatecpm.com", "exoclick.com", "exosrv.com", "realsrv.com", "juicyads.com",
        "trafficjunky.net", "trafficstars.com", "hilltopads.net", "hilltopads.com", "clickadu.com",
        "admaven.com", "ad-maven.com", "monetag.com", "onclicka.com", "onclickperformance.com",
        "galaksion.com", "zeropark.com", "pushground.com", "evadav.com", "richpush.co",
        "bidvertiser.com", "adcash.com", "acscdn.com", "popmyads.com", "popunder.net",
        "doubleclick.net", "googlesyndication.com", "taboola.com", "outbrain.com", "mgid.com",
        "revcontent.com", "bidgear.com", "magsrv.com", "pemsrv.com", "adtng.com", "tsyndicate.com",
        "clksite.com", "onclkds.com", "deloplen.com", "dolohen.com", "propu.sh", "alwingulla.com",
        "thubanoa.com", "inpagepush.com", "1xbet", "melbet", "parimatch", "mostbet", "bet365"
    ]

    override init() {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.defaultWebpagePreferences.preferredContentMode = .desktop

        let ucc = WKUserContentController()
        config.userContentController = ucc

        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        self.webView = wv

        super.init()

        wv.navigationDelegate = self
        wv.uiDelegate = self
        ucc.add(WeakScriptMessageHandler(delegate: self), name: "shieldPadBridge")
        installUserScripts(into: ucc)
        observeWebView()

        Task {
            await compileAndAttachAdGuardRules()
        }
    }

    private func installUserScripts(into ucc: WKUserContentController) {
        // 1) Inject our MAIN-world page-guard.js at documentStart across all frames.
        if let url = Bundle.main.url(forResource: "page-guard", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            let guardScript = WKUserScript(
                source: source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            ucc.addUserScript(guardScript)
        }

        // 2) Bridge blocked-popup events back to Swift + strip transparent clickjacking overlays.
        let bridgeSource = """
        (() => {
          window.addEventListener('shieldpad:blocked', (e) => {
            try {
              window.webkit.messageHandlers.shieldPadBridge.postMessage({
                type: 'blocked',
                kind: (e.detail && e.detail.kind) || 'popup',
                target: (e.detail && e.detail.target) || ''
              });
            } catch (_) {}
          });

          const stripOverlays = () => {
            if (!document.body) return;
            const vw = window.innerWidth, vh = window.innerHeight;
            if (vw <= 0 || vh <= 0) return;
            const nodes = document.querySelectorAll('body > a, body > div, body > aside, a[target="_blank"], div[style*="fixed"], div[style*="z-index"]');
            for (const el of nodes) {
              const s = window.getComputedStyle(el);
              if (s.display === 'none' || s.visibility === 'hidden' || s.pointerEvents === 'none') continue;
              if (s.position !== 'fixed' && s.position !== 'absolute') continue;
              const z = parseInt(s.zIndex, 10);
              if (Number.isNaN(z) || z < 10) continue;
              const r = el.getBoundingClientRect();
              if (r.width < vw * 0.5 || r.height < vh * 0.5) continue;
              const op = parseFloat(s.opacity || '1');
              const transparentBg = s.backgroundColor === 'rgba(0, 0, 0, 0)' || s.backgroundColor === 'transparent';
              const textLen = (el.textContent || '').trim().length;
              const hasForm = Boolean(el.querySelector('input, textarea, select, form, video'));
              if (!hasForm && (op <= 0.08 || (transparentBg && textLen < 20))) {
                el.remove();
                try {
                  window.webkit.messageHandlers.shieldPadBridge.postMessage({ type: 'blocked', kind: 'overlay', target: '' });
                } catch (_) {}
              }
            }
          };

          if (document.readyState === 'loading') {
            document.addEventListener('DOMContentLoaded', stripOverlays, { once: true });
          } else {
            stripOverlays();
          }
          new MutationObserver(() => requestAnimationFrame(stripOverlays))
            .observe(document.documentElement || document, { childList: true, subtree: true });
        })();
        """
        ucc.addUserScript(
            WKUserScript(source: bridgeSource, injectionTime: .atDocumentStart, forMainFrameOnly: false)
        )
    }

    func compileAndAttachAdGuardRules() async {
        let settings = ProtectionSettings.load()
        let rules = RuleEngine.compileRules(for: settings)
        rulesCompiledCount = rules.count

        guard let data = try? JSONEncoder().encode(rules),
              let jsonString = String(data: data, encoding: .utf8) else {
            return
        }

        do {
            let ruleList = try await compileContentRuleList(
                identifier: "ShieldPadAdGuardRules",
                json: jsonString
            )
            webView.configuration.userContentController.removeAllContentRuleLists()
            webView.configuration.userContentController.add(ruleList)
            isRulesReady = true
        } catch {
            // Fallback to core RuleEngine rules if the huge list fails for any reason
            if let fallbackData = try? JSONEncoder().encode(RuleEngine.compileCoreFallbackRules(for: settings)),
               let fallbackJSON = String(data: fallbackData, encoding: .utf8),
               let fallbackList = try? await compileContentRuleList(identifier: "ShieldPadCoreFallback", json: fallbackJSON) {
                webView.configuration.userContentController.removeAllContentRuleLists()
                webView.configuration.userContentController.add(fallbackList)
                isRulesReady = true
            }
        }
    }

    private func compileContentRuleList(identifier: String, json: String) async throws -> WKContentRuleList {
        try await withCheckedThrowingContinuation { continuation in
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: identifier,
                encodedContentRuleList: json
            ) { list, error in
                if let list {
                    continuation.resume(returning: list)
                } else {
                    continuation.resume(throwing: error ?? NSError(domain: "ShieldPad", code: -1))
                }
            }
        }
    }

    private func observeWebView() {
        observations = [
            webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.urlString = wv.url?.absoluteString ?? ""
                }
            },
            webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    let t = wv.title ?? ""
                    self?.currentTitle = t.isEmpty ? "Shield Browser" : t
                }
            },
            webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.isLoading = wv.isLoading
                }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.estimatedProgress = wv.estimatedProgress
                }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.canGoBack = wv.canGoBack
                }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
                Task { @MainActor in
                    self?.canGoForward = wv.canGoForward
                }
            }
        ]
    }

    func navigate(to input: String) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let targetURL: URL?
        if trimmed.contains("://"), let direct = URL(string: trimmed) {
            targetURL = direct
        } else if !trimmed.contains(" ") && trimmed.contains("."),
                  let withScheme = URL(string: "https://\(trimmed)") {
            targetURL = withScheme
        } else {
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? trimmed
            targetURL = URL(string: "https://duckduckgo.com/?q=\(encoded)")
        }

        if let url = targetURL {
            allowedOnceHost = url.host?.lowercased()
            webView.load(URLRequest(url: url))
        }
    }

    func allowLastBlockedPopupOnce() {
        guard let url = lastBlockedPopupURL else { return }
        allowedOnceHost = url.host?.lowercased()
        lastBlockedPopupURL = nil
        lastBlockedPopupReason = nil
        webView.load(URLRequest(url: url))
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        lastBlockedPopupURL = nil
        lastBlockedPopupReason = nil
    }

    func toggleStrictMode() {
        strictPopupMode.toggle()
        let js = "window.dispatchEvent(new CustomEvent('shieldpad:config', { detail: { enabled: true, blockPopups: true, strictMode: \(strictPopupMode ? "true" : "false") } }));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func recordBlockedPopup(url: URL?, reason: String) {
        blockedCount += 1
        if let url {
            lastBlockedPopupURL = url
            lastBlockedPopupReason = url.host ?? reason
            toastDismissTask?.cancel()
            toastDismissTask = Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if !Task.isCancelled {
                    self.lastBlockedPopupURL = nil
                    self.lastBlockedPopupReason = nil
                }
            }
        }
    }

    static func rootDomain(of host: String) -> String {
        let clean = host.lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression)
        let parts = clean.split(separator: ".")
        guard parts.count > 2 else { return clean }
        let lastTwo = parts.suffix(2).joined(separator: ".")
        let twoPartTLDs = ["co.in", "co.uk", "com.au", "co.jp", "org.uk", "com.br"]
        if twoPartTLDs.contains(lastTwo) && parts.count >= 3 {
            return parts.suffix(3).joined(separator: ".")
        }
        return lastTwo
    }

    static func isKnownAdHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return adPopupHostKeywords.contains { lower == $0 || lower.hasSuffix(".\($0)") || lower.contains($0) }
    }
}

extension ShieldBrowserController: WKUIDelegate {
    /// Physically intercepts EVERY window.open() and target="_blank" popup attempt in native Swift!
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let targetURL = navigationAction.request.url else {
            recordBlockedPopup(url: nil, reason: "blank popup")
            return nil
        }

        let targetHost = (targetURL.host ?? "").lowercased()
        let currentHost = (webView.url?.host ?? "").lowercased()

        // Always block known ad/popunder hosts and about:blank popups.
        if targetURL.scheme != "http" && targetURL.scheme != "https" {
            recordBlockedPopup(url: nil, reason: "script popup")
            return nil
        }

        if Self.isKnownAdHost(targetHost) {
            recordBlockedPopup(url: targetURL, reason: targetHost)
            return nil
        }

        let sameSite = !currentHost.isEmpty && Self.rootDomain(of: currentHost) == Self.rootDomain(of: targetHost)
        if sameSite {
            // Smoothly open same-site target="_blank" movie/article links in the current view.
            webView.load(navigationAction.request)
            return nil
        }

        // In Strict Mode (default ON): block ALL cross-origin popup tabs and offer 1-tap "Allow Once".
        if strictPopupMode {
            if allowedOnceHost == targetHost {
                allowedOnceHost = nil
                webView.load(navigationAction.request)
                return nil
            }
            recordBlockedPopup(url: targetURL, reason: targetHost)
            return nil
        }

        webView.load(navigationAction.request)
        return nil
    }
}

extension ShieldBrowserController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let host = (url.host ?? "").lowercased()

        if isMainFrame && !host.isEmpty {
            if allowedOnceHost == host {
                allowedOnceHost = nil
                decisionHandler(.allow)
                return
            }

            // Block top-level redirects to known ad/popunder networks.
            if Self.isKnownAdHost(host) {
                recordBlockedPopup(url: url, reason: host)
                decisionHandler(.cancel)
                return
            }

            // Block sneaky script-driven cross-origin redirects (popunder replacing current tab)
            // when the user didn't directly click a link to that host.
            if strictPopupMode,
               navigationAction.navigationType == .other,
               let currentHost = webView.url?.host?.lowercased(),
               !currentHost.isEmpty,
               Self.rootDomain(of: currentHost) != Self.rootDomain(of: host) {
                // Allow standard OAuth / SSO redirects
                let authHosts = ["accounts.google.com", "appleid.apple.com", "login.microsoftonline.com", "github.com"]
                if !authHosts.contains(where: { host == $0 || host.hasSuffix(".\($0)") }) {
                    recordBlockedPopup(url: url, reason: host)
                    decisionHandler(.cancel)
                    return
                }
            }
        }

        decisionHandler(.allow)
    }
}

extension ShieldBrowserController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "shieldPadBridge",
              let body = message.body as? [String: Any],
              (body["type"] as? String) == "blocked" else {
            return
        }
        blockedCount += 1
    }
}

/// Prevents retain cycle between WKUserContentController and ShieldBrowserController.
private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
