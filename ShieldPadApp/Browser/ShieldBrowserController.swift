import Foundation
import SwiftUI
import UIKit
import WebKit

enum ShieldMode: String {
    case strict = "Strict"
    case relaxed = "Relaxed"
    case off = "Off"

    var next: ShieldMode {
        switch self {
        case .strict: return .relaxed
        case .relaxed: return .off
        case .off: return .strict
        }
    }
}

struct ShieldLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timestamp: Date
    let kind: String
    let detail: String
    let url: URL?
}

/// Native WKWebView controller enforcing Apple WebKit Content Rule Lists (AdGuard + Peter Lowe),
/// MAIN-world page-guard.js popup interception, Swift-level WKUIDelegate/WKNavigationDelegate firewalls,
/// and full WKDownloadDelegate file downloading into the iPad Files app.
@MainActor
final class ShieldBrowserController: NSObject, ObservableObject {
    @Published var urlString: String = ""
    @Published var currentTitle: String = "Shield Browser"
    @Published var isLoading: Bool = false
    @Published var estimatedProgress: Double = 0
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false
    @Published var shieldMode: ShieldMode = .strict
    @Published var blockedCount: Int = 0
    @Published var rulesCompiledCount: Int = 0
    @Published var isRulesReady: Bool = false
    @Published var lastBlockedPopupURL: URL?
    @Published var lastBlockedPopupReason: String?
    @Published var activityLog: [ShieldLogEntry] = []

    var strictPopupMode: Bool {
        shieldMode == .strict
    }

    // Active & completed download state
    @Published var activeDownloadName: String?
    @Published var activeDownloadProgress: Double = 0
    @Published var isDownloading: Bool = false
    @Published var lastDownloadedFileURL: URL?
    @Published var downloadErrorMessage: String?

    let webView: WKWebView

    private var toastDismissTask: Task<Void, Never>?
    private var observations: [NSKeyValueObservation] = []
    private var downloadProgressObservation: NSKeyValueObservation?
    private var currentDownload: WKDownload?
    private var currentDownloadDestination: URL?
    private var cachedRuleList: WKContentRuleList?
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
        if let url = Bundle.main.url(forResource: "page-guard", withExtension: "js"),
           let source = try? String(contentsOf: url, encoding: .utf8) {
            let guardScript = WKUserScript(
                source: source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            )
            ucc.addUserScript(guardScript)
        }

        let allSelectors = (RuleEngine.cosmeticAdSelectors + RuleEngine.annoyanceSelectors)
            .joined(separator: ", ")
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "`", with: "\\`")

        let bridgeSource = """
        (() => {
          window.__shieldPadBridgeActive = true;
          window.addEventListener('shieldpad:config', (e) => {
            if (!e || !e.detail) return;
            window.__shieldPadBridgeActive = e.detail.enabled !== false;
            const styleEl = document.getElementById('shieldpad-cosmetic-css');
            if (!window.__shieldPadBridgeActive && styleEl) {
              styleEl.remove();
            }
          });

          window.addEventListener('shieldpad:blocked', (e) => {
            try {
              window.webkit.messageHandlers.shieldPadBridge.postMessage({
                type: 'blocked',
                kind: (e.detail && e.detail.kind) || 'popup',
                target: (e.detail && e.detail.target) || '',
                url: (e.detail && e.detail.url) || ''
              });
            } catch (_) {}
          });

          const injectCosmeticCSS = () => {
            if (!window.__shieldPadBridgeActive) return;
            if (document.getElementById('shieldpad-cosmetic-css')) return;
            const style = document.createElement('style');
            style.id = 'shieldpad-cosmetic-css';
            style.textContent = `\(allSelectors) { display: none !important; visibility: hidden !important; pointer-events: none !important; }`;
            (document.head || document.documentElement).appendChild(style);
          };
          injectCosmeticCSS();

          const AD_FRAME_RE = /(?:doubleclick\\.net|googlesyndication\\.com|adnxs\\.com|amazon-adsystem\\.com|taboola\\.com|outbrain\\.com|criteo\\.|popads\\.net|popcash\\.net|propellerads\\.com|exoclick\\.com|adsterra\\.com|mgid\\.com|revcontent\\.com|hilltopads\\.|clickadu\\.com|admaven\\.com|monetag\\.com|highperformanceformat\\.|topcreativeformat\\.|bidgear\\.com|magsrv\\.com|pemsrv\\.com|adtng\\.com|realsrv\\.com|tsyndicate\\.com|imasdk\\.googleapis\\.com|inpagepush\\.com|notix\\.io|adskeeper\\.)/i;

          const unlockScroll = () => {
            for (const el of [document.documentElement, document.body]) {
              if (!el) continue;
              const cs = window.getComputedStyle(el);
              if (cs.overflow === 'hidden' || cs.overflowY === 'hidden') {
                el.style.setProperty('overflow', 'auto', 'important');
                el.style.setProperty('overflow-y', 'auto', 'important');
              }
            }
          };

          const stripOverlays = () => {
            if (!window.__shieldPadBridgeActive) return;
            injectCosmeticCSS();
            if (!document.body) return;

            // 1) Remove dynamically injected ad & video-ad iframes
            const frames = document.querySelectorAll('iframe:not([data-sp-checked])');
            for (const f of frames) {
              f.setAttribute('data-sp-checked', '1');
              const src = f.getAttribute('src') || '';
              const tag = (f.id || '') + ' ' + (typeof f.className === 'string' ? f.className : '');
              if (AD_FRAME_RE.test(src) || /(?:google_ads_iframe|aswift_|taboola|outbrain|ad_frame|popunder|adsterra|exoclick|inpage[-_]?push|interstitial)/i.test(tag)) {
                f.remove();
                try {
                  window.webkit.messageHandlers.shieldPadBridge.postMessage({ type: 'blocked', kind: 'ad-iframe', target: '', url: '' });
                } catch (_) {}
              }
            }

            // 2) Strip empty transparent clickjacking traps and obvious interstitial/anti-adblock overlays
            const vw = window.innerWidth, vh = window.innerHeight;
            if (vw <= 0 || vh <= 0) return;
            const nodes = document.querySelectorAll('body > a, a[target="_blank"], div[style*="z-index"], [class*="interstitial"], [id*="interstitial"], [class*="adblock"], [id*="adblock"], [class*="inpage-push"]');
            for (const el of nodes) {
              const s = window.getComputedStyle(el);
              if (s.display === 'none' || s.visibility === 'hidden' || s.pointerEvents === 'none') continue;
              if (s.position !== 'fixed' && s.position !== 'absolute') continue;
              const z = parseInt(s.zIndex, 10);
              const marker = (el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '');
              if (/(?:interstitial|popup-ad|ad-overlay|adblock-warning|adblock-notice|adblock-modal|anti-adblock|inpage-push|fc-ab-root)/i.test(marker)) {
                el.remove();
                unlockScroll();
                try {
                  window.webkit.messageHandlers.shieldPadBridge.postMessage({ type: 'blocked', kind: 'overlay', target: '', url: '' });
                } catch (_) {}
                continue;
              }
              if (Number.isNaN(z) || z < 100) continue;
              const r = el.getBoundingClientRect();
              if (r.width < vw * 0.65 || r.height < vh * 0.65) continue;
              const op = parseFloat(s.opacity || '1');
              const transparentBg = s.backgroundColor === 'rgba(0, 0, 0, 0)' || s.backgroundColor === 'transparent';
              const textLen = (el.textContent || '').trim().length;
              const hasRealContent = Boolean(el.querySelector('a, button, input, textarea, select, form, video, img'));
              if (!hasRealContent && (op <= 0.05 || (transparentBg && textLen < 10))) {
                el.remove();
                unlockScroll();
                try {
                  window.webkit.messageHandlers.shieldPadBridge.postMessage({ type: 'blocked', kind: 'overlay', target: '', url: '' });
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
                identifier: "ShieldPadAdGuardRulesV2_\(rules.count)",
                json: jsonString
            )
            cachedRuleList = ruleList
            applyContentRuleListForCurrentMode()
            isRulesReady = true
        } catch {
            if let fallbackData = try? JSONEncoder().encode(RuleEngine.compileCoreFallbackRules(for: settings)),
               let fallbackJSON = String(data: fallbackData, encoding: .utf8),
               let fallbackList = try? await compileContentRuleList(identifier: "ShieldPadCoreFallback", json: fallbackJSON) {
                cachedRuleList = fallbackList
                applyContentRuleListForCurrentMode()
                isRulesReady = true
            }
        }
    }

    private func applyContentRuleListForCurrentMode() {
        let ucc = webView.configuration.userContentController
        ucc.removeAllContentRuleLists()
        if shieldMode != .off, let cachedRuleList {
            ucc.add(cachedRuleList)
        }
    }

    private func pushModeConfigToPage() {
        let enabled = shieldMode != .off ? "true" : "false"
        let strict = shieldMode == .strict ? "true" : "false"
        let js = "window.dispatchEvent(new CustomEvent('shieldpad:config', { detail: { enabled: \(enabled), blockPopups: \(enabled), strictMode: \(strict) } }));"
        webView.evaluateJavaScript(js, completionHandler: nil)
    }

    private func appendLog(kind: String, detail: String, url: URL? = nil) {
        activityLog.insert(ShieldLogEntry(timestamp: Date(), kind: kind, detail: detail, url: url), at: 0)
        if activityLog.count > 60 {
            activityLog.removeLast(activityLog.count - 60)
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

    func goHome() {
        webView.stopLoading()
        urlString = ""
        currentTitle = "Shield Browser"
        dismissToast()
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

    func dismissDownloadBanner() {
        lastDownloadedFileURL = nil
        downloadErrorMessage = nil
    }

    func cancelActiveDownload() {
        currentDownload?.cancel(nil)
        downloadProgressObservation?.invalidate()
        downloadProgressObservation = nil
        currentDownload = nil
        isDownloading = false
        activeDownloadName = nil
        activeDownloadProgress = 0
    }

    func cycleShieldMode() {
        let previous = shieldMode
        shieldMode = shieldMode.next
        applyContentRuleListForCurrentMode()
        pushModeConfigToPage()
        appendLog(kind: "MODE", detail: "Switched to \(shieldMode.rawValue)")

        // Reload cleanly when toggling Off <-> On so blocked/unblocked scripts apply immediately.
        if (previous == .off || shieldMode == .off) && !urlString.isEmpty {
            webView.reload()
        }
    }

    func toggleStrictMode() {
        cycleShieldMode()
    }

    func openLoggedURL(_ url: URL) {
        allowedOnceHost = url.host?.lowercased()
        webView.load(URLRequest(url: url))
    }

    func clearActivityLog() {
        activityLog.removeAll()
    }

    private func recordBlockedPopup(url: URL?, reason: String, showToast: Bool = true) {
        blockedCount += 1
        appendLog(kind: "BLOCKED", detail: reason, url: url)
        guard showToast, let url else { return }
        lastBlockedPopupURL = url
        lastBlockedPopupReason = url.host ?? reason
        toastDismissTask?.cancel()
        toastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled {
                self.lastBlockedPopupURL = nil
                self.lastBlockedPopupReason = nil
            }
        }
    }

    static func downloadsDirectoryURL() -> URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = docs.appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func uniqueDestinationURL(for suggestedFilename: String) -> URL {
        let dir = downloadsDirectoryURL()
        let safeName = suggestedFilename
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = safeName.isEmpty ? "download-\(Int(Date().timeIntervalSince1970))" : safeName

        var candidate = dir.appendingPathComponent(baseName)
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var counter = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem)-\(counter)" : "\(stem)-\(counter).\(ext)"
            candidate = dir.appendingPathComponent(nextName)
            counter += 1
        }
        return candidate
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

    private func attachDownload(_ download: WKDownload) {
        download.delegate = self
        currentDownload = download
        isDownloading = true
        downloadErrorMessage = nil
        lastDownloadedFileURL = nil
        activeDownloadProgress = 0
        downloadProgressObservation?.invalidate()
        downloadProgressObservation = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
            Task { @MainActor in
                self?.activeDownloadProgress = progress.fractionCompleted
            }
        }
    }
}

extension ShieldBrowserController: WKUIDelegate {
    /// Intercepts EVERY window.open() and target="_blank" attempt in native Swift:
    /// - Real user-tapped non-ad buttons (.linkActivated) open smoothly in the current tab so buttons always work.
    /// - Known ad domains and script-triggered cross-origin popups (.other) are blocked cleanly.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let targetURL = navigationAction.request.url else {
            recordBlockedPopup(url: nil, reason: "blank popup", showToast: false)
            return nil
        }

        let scheme = (targetURL.scheme ?? "").lowercased()
        if scheme == "blob" || scheme == "data" {
            webView.load(navigationAction.request)
            return nil
        }

        if scheme != "http" && scheme != "https" {
            recordBlockedPopup(url: nil, reason: "script popup", showToast: false)
            return nil
        }

        let targetHost = (targetURL.host ?? "").lowercased()
        let currentHost = (webView.url?.host ?? "").lowercased()

        // When Shield is temporarily Off, let everything open cleanly in this view.
        if shieldMode == .off {
            webView.load(navigationAction.request)
            return nil
        }

        // Always block known ad/popunder hosts silently (never clutter toast with spam).
        if Self.isKnownAdHost(targetHost) {
            recordBlockedPopup(url: targetURL, reason: targetHost, showToast: false)
            return nil
        }

        let sameSite = !currentHost.isEmpty && Self.rootDomain(of: currentHost) == Self.rootDomain(of: targetHost)
        if sameSite {
            webView.load(navigationAction.request)
            return nil
        }

        // If the user physically tapped a visible non-ad button/link (<a target="_blank">),
        // load it directly in this view so legitimate download/mirror buttons always respond on first tap!
        if navigationAction.navigationType == .linkActivated || navigationAction.navigationType == .formSubmitted {
            webView.load(navigationAction.request)
            return nil
        }

        // Script-triggered cross-origin popup (.other): block in Strict Mode and offer 1-tap "Allow Once".
        if strictPopupMode {
            if allowedOnceHost == targetHost {
                allowedOnceHost = nil
                webView.load(navigationAction.request)
                return nil
            }
            recordBlockedPopup(url: targetURL, reason: targetHost, showToast: true)
            return nil
        }

        webView.load(navigationAction.request)
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        // Avoid silently breaking legitimate download confirmation prompts;
        // block only obvious scam/ad host dialogs.
        let host = frame.request.url?.host ?? ""
        completionHandler(!Self.isKnownAdHost(host))
    }
}

extension ShieldBrowserController: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        if navigationAction.shouldPerformDownload {
            decisionHandler(.download, preferences)
            return
        }

        guard let url = navigationAction.request.url else {
            decisionHandler(.allow, preferences)
            return
        }

        let isMainFrame = navigationAction.targetFrame?.isMainFrame ?? true
        let host = (url.host ?? "").lowercased()

        if isMainFrame && !host.isEmpty {
            appendLog(kind: "NAV", detail: "\(host) (\(navigationAction.navigationType.rawValue))", url: url)

            if shieldMode == .off {
                decisionHandler(.allow, preferences)
                return
            }

            if allowedOnceHost == host {
                allowedOnceHost = nil
                decisionHandler(.allow, preferences)
                return
            }

            if Self.isKnownAdHost(host) {
                recordBlockedPopup(url: url, reason: host, showToast: false)
                decisionHandler(.cancel, preferences)
                return
            }
        }

        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        pushModeConfigToPage()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pushModeConfigToPage()
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        if let httpResponse = navigationResponse.response as? HTTPURLResponse {
            let disposition = (httpResponse.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased()
            if disposition.contains("attachment") {
                decisionHandler(.download)
                return
            }
        }

        if !navigationResponse.canShowMIMEType {
            decisionHandler(.download)
            return
        }

        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        attachDownload(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        attachDownload(download)
    }
}

extension ShieldBrowserController: WKDownloadDelegate {
    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let destination = Self.uniqueDestinationURL(for: suggestedFilename)
        currentDownloadDestination = destination
        activeDownloadName = destination.lastPathComponent
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        downloadProgressObservation?.invalidate()
        downloadProgressObservation = nil
        currentDownload = nil
        isDownloading = false
        activeDownloadProgress = 1.0
        lastDownloadedFileURL = currentDownloadDestination
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloadProgressObservation?.invalidate()
        downloadProgressObservation = nil
        currentDownload = nil
        isDownloading = false
        downloadErrorMessage = error.localizedDescription
    }
}

extension ShieldBrowserController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "shieldPadBridge",
              let body = message.body as? [String: Any],
              (body["type"] as? String) == "blocked" else {
            return
        }

        if let urlStr = body["url"] as? String,
           !urlStr.isEmpty,
           let parsed = URL(string: urlStr),
           let host = parsed.host,
           !Self.isKnownAdHost(host) {
            recordBlockedPopup(url: parsed, reason: host, showToast: true)
        } else {
            blockedCount += 1
        }
    }
}

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var delegate: WKScriptMessageHandler?
    init(delegate: WKScriptMessageHandler) {
        self.delegate = delegate
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        delegate?.userContentController(userContentController, didReceive: message)
    }
}
