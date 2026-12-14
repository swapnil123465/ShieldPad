import Foundation

enum SharedConstants {
    /// App Group shared across the host app and both Safari extensions.
    /// When sideloaded without a matching App Group entitlement, all helpers
    /// gracefully fall back to UserDefaults.standard and bundled defaults.
    static let appGroupIdentifier = "group.com.shieldpad.app"

    /// Extension bundle identifiers derived dynamically from the host bundle ID
    /// so sideloading tools that rewrite bundle prefixes still match properly.
    static var contentBlockerBundleIdentifier: String {
        let base = hostBundleIdentifier
        return "\(base).ContentBlocker"
    }

    static var webExtensionBundleIdentifier: String {
        let base = hostBundleIdentifier
        return "\(base).WebExtension"
    }

    static var hostBundleIdentifier: String {
        let current = Bundle.main.bundleIdentifier ?? "com.shieldpad.app"
        if current.hasSuffix(".ContentBlocker") {
            return String(current.dropLast(".ContentBlocker".count))
        }
        if current.hasSuffix(".WebExtension") {
            return String(current.dropLast(".WebExtension".count))
        }
        return current
    }

    static let compiledRulesFilename = "compiledBlockerList.json"
    static let settingsDefaultsKey = "shieldpad.protectionSettings.v1"

    static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
    }

    static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    }

    static var compiledRulesURL: URL? {
        sharedContainerURL?.appendingPathComponent(compiledRulesFilename)
    }
}
