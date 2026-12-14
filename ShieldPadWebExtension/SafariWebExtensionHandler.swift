import Foundation
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let request = context.inputItems.first as? NSExtensionItem
        let message: Any?

        if #available(iOS 15.0, *) {
            message = request?.userInfo?[SFExtensionMessageKey]
        } else {
            message = request?.userInfo?["message"]
        }

        let payload = (message as? [String: Any]) ?? [:]
        let action = payload["action"] as? String ?? "getSettings"

        var settings = ProtectionSettings.load()
        var responseBody: [String: Any] = ["ok": true]

        switch action {
        case "getSettings":
            responseBody["settings"] = encodeSettings(settings)

        case "toggleAllowlist":
            if let rawHost = payload["domain"] as? String,
               let domain = ProtectionSettings.normalizeDomain(rawHost) {
                if let index = settings.allowlistedDomains.firstIndex(of: domain) {
                    settings.allowlistedDomains.remove(at: index)
                } else {
                    settings.allowlistedDomains.append(domain)
                }
                settings.save()
            }
            responseBody["settings"] = encodeSettings(settings)

        case "updateToggles":
            if let popups = payload["blockPopupsAndRedirects"] as? Bool {
                settings.blockPopupsAndRedirects = popups
            }
            if let cosmetic = payload["blockCosmeticOverlays"] as? Bool {
                settings.blockCosmeticOverlays = cosmetic
            }
            if let annoyances = payload["blockAnnoyancesAndCookieNags"] as? Bool {
                settings.blockAnnoyancesAndCookieNags = annoyances
            }
            settings.save()
            responseBody["settings"] = encodeSettings(settings)

        case "reportBlocked":
            let delta = payload["count"] as? Int ?? 1
            if delta > 0 {
                settings.totalBlockedByWebExtension += delta
                settings.save()
            }
            responseBody["totalBlocked"] = settings.totalBlockedByWebExtension

        default:
            responseBody["ok"] = false
            responseBody["error"] = "Unknown action"
        }

        let response = NSExtensionItem()
        if #available(iOS 15.0, *) {
            response.userInfo = [SFExtensionMessageKey: responseBody]
        } else {
            response.userInfo = ["message": responseBody]
        }
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }

    private func encodeSettings(_ settings: ProtectionSettings) -> [String: Any] {
        [
            "blockAds": settings.blockAds,
            "blockPopupsAndRedirects": settings.blockPopupsAndRedirects,
            "blockTrackers": settings.blockTrackers,
            "blockCosmeticOverlays": settings.blockCosmeticOverlays,
            "blockAnnoyancesAndCookieNags": settings.blockAnnoyancesAndCookieNags,
            "allowlistedDomains": settings.allowlistedDomains,
            "customBlockedDomains": settings.customBlockedDomains,
            "totalBlockedByWebExtension": settings.totalBlockedByWebExtension
        ]
    }
}
