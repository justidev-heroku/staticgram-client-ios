import Foundation

private final class ComponentsKitBundleToken: NSObject {}

// SwiftPM normally generates this accessor. This source belongs only to the Bazel module.
extension Bundle {
    static let module: Bundle = {
        let owner = Bundle(for: ComponentsKitBundleToken.self)
        // The owner can be TelegramUIFramework, the app executable or an XCTest bundle.
        for container in [owner, Bundle.main] {
            if let url = container.url(forResource: "XeroGramUIResources", withExtension: "bundle"),
               let resources = Bundle(url: url) {
                return resources
            }
        }
        // Packaging checks reject a missing bundle. Don't crash a release build on a missing icon.
        assertionFailure("Missing XeroGramUIResources.bundle")
        return owner
    }()
}
