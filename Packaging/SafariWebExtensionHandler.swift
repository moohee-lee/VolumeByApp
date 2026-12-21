import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        // The web extension uses the same local connection as Chromium, not native messaging.
        context.completeRequest(returningItems: nil)
    }
}
