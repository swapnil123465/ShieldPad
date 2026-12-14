import Foundation

struct ProtectionSettings: Codable, Equatable {
    var blockAds: Bool = true
    var blockPopupsAndRedirects: Bool = true
    var blockTrackers: Bool = true
    var blockCosmeticOverlays: Bool = true
    var blockAnnoyancesAndCookieNags: Bool = true
    var allowlistedDomains: [String] = []
    var customBlockedDomains: [String] = []
    var totalBlockedByWebExtension: Int = 0
    var lastUpdated: Date = Date()

    static func load() -> ProtectionSettings {
        guard let data = SharedConstants.sharedDefaults.data(forKey: SharedConstants.settingsDefaultsKey),
              let decoded = try? JSONDecoder().decode(ProtectionSettings.self, from: data) else {
            return ProtectionSettings()
        }
        return decoded
    }

    func save() {
        var copy = self
        copy.lastUpdated = Date()
        if let encoded = try? JSONEncoder().encode(copy) {
            SharedConstants.sharedDefaults.set(encoded, forKey: SharedConstants.settingsDefaultsKey)
        }
    }

    /// Normalizes user input such as "https://www.Example.com/path" -> "example.com".
    static func normalizeDomain(_ raw: String) -> String? {
        let trimmed = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !trimmed.isEmpty else { return nil }

        let candidate: String
        if trimmed.contains("://") {
            candidate = URL(string: trimmed)?.host ?? trimmed
        } else {
            candidate = URL(string: "https://\(trimmed)")?.host ?? trimmed
        }

        var cleaned = candidate
        if cleaned.hasPrefix("www.") {
            cleaned = String(cleaned.dropFirst(4))
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))

        // Basic domain validation: must contain at least one dot and only valid hostname characters.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard cleaned.contains("."),
              !cleaned.contains(".."),
              cleaned.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return cleaned
    }
}
