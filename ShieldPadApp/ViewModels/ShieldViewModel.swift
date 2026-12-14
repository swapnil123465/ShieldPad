import Foundation
import SafariServices
import SwiftUI

@MainActor
final class ShieldViewModel: ObservableObject {
    @Published var settings: ProtectionSettings
    @Published var isContentBlockerEnabled: Bool?
    @Published var activeRuleCount: Int = 0
    @Published var isReloading: Bool = false
    @Published var statusBanner: String?
    @Published var errorMessage: String?

    init() {
        let loaded = ProtectionSettings.load()
        self.settings = loaded
        self.activeRuleCount = RuleEngine.compileRules(for: loaded).count
    }

    func bootstrap() async {
        await applyAndReloadRules(silent: true)
        await refreshExtensionState()
    }

    func refreshExtensionState() async {
        let identifier = SharedConstants.contentBlockerBundleIdentifier
        let latestSettings = ProtectionSettings.load()
        self.settings.totalBlockedByWebExtension = latestSettings.totalBlockedByWebExtension

        await withCheckedContinuation { continuation in
            SFContentBlockerManager.getStateOfContentBlocker(withIdentifier: identifier) { [weak self] state, _ in
                Task { @MainActor in
                    self?.isContentBlockerEnabled = state?.isEnabled
                    continuation.resume()
                }
            }
        }
    }

    func updateToggle(_ keyPath: WritableKeyPath<ProtectionSettings, Bool>, to newValue: Bool) {
        settings[keyPath: keyPath] = newValue
        Task {
            await applyAndReloadRules(silent: false)
        }
    }

    func addAllowlistedDomain(_ raw: String) -> Bool {
        guard let domain = ProtectionSettings.normalizeDomain(raw) else {
            errorMessage = "Enter a valid domain like example.com"
            return false
        }
        errorMessage = nil
        if !settings.allowlistedDomains.contains(domain) {
            settings.allowlistedDomains.insert(domain, at: 0)
            Task { await applyAndReloadRules(silent: false) }
        }
        return true
    }

    func removeAllowlistedDomains(at offsets: IndexSet) {
        settings.allowlistedDomains.remove(atOffsets: offsets)
        Task { await applyAndReloadRules(silent: false) }
    }

    func addCustomBlockedDomain(_ raw: String) -> Bool {
        guard let domain = ProtectionSettings.normalizeDomain(raw) else {
            errorMessage = "Enter a valid domain like ads.example.com"
            return false
        }
        errorMessage = nil
        if !settings.customBlockedDomains.contains(domain) {
            settings.customBlockedDomains.insert(domain, at: 0)
            Task { await applyAndReloadRules(silent: false) }
        }
        return true
    }

    func removeCustomBlockedDomains(at offsets: IndexSet) {
        settings.customBlockedDomains.remove(atOffsets: offsets)
        Task { await applyAndReloadRules(silent: false) }
    }

    func applyAndReloadRules(silent: Bool) async {
        isReloading = true
        defer { isReloading = false }

        settings.save()
        do {
            let count = try RuleEngine.writeCompiledRules(for: settings)
            activeRuleCount = count
            let identifier = SharedConstants.contentBlockerBundleIdentifier
            try await reloadSafariContentBlocker(identifier: identifier)
            if !silent {
                statusBanner = "Synced \(count) rules to Safari"
                errorMessage = nil
            }
        } catch {
            // Even if Safari hasn't enabled the blocker yet, keep the compiled rule count updated.
            activeRuleCount = RuleEngine.compileRules(for: settings).count
            if !silent {
                statusBanner = "Saved \(activeRuleCount) rules (enable in Safari Settings to activate)"
            }
        }
    }

    private func reloadSafariContentBlocker(identifier: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            SFContentBlockerManager.reloadContentBlocker(withIdentifier: identifier) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
