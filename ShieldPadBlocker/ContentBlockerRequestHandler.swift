import Foundation

final class ContentBlockerRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let attachment: NSItemProvider?

        // Prefer user-compiled rules in the shared App Group container when available.
        if let compiledURL = SharedConstants.compiledRulesURL,
           FileManager.default.fileExists(atPath: compiledURL.path) {
            attachment = NSItemProvider(contentsOf: compiledURL)
        } else if let bundledURL = Bundle.main.url(forResource: "blockerList", withExtension: "json") {
            // Always fall back to the rich bundled ruleset (works even when sideloaded without App Groups).
            attachment = NSItemProvider(contentsOf: bundledURL)
        } else {
            attachment = nil
        }

        let item = NSExtensionItem()
        if let attachment {
            item.attachments = [attachment]
        }
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}
