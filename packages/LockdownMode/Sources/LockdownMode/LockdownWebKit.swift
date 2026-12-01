import Foundation
import WebKit

public extension LockdownMode {
    static func applyWebLockdown(to configuration: WKWebViewConfiguration, ephemeral: Bool = true) {
        guard effectiveRule(for: .advancedWebFeatures) != .allow else {
            return
        }
        if #available(macOS 10.15, *) {
            let preferences = configuration.defaultWebpagePreferences ?? WKWebpagePreferences()
            if #available(macOS 13.0, *) {
                preferences.isLockdownModeEnabled = true
            }
            let selector = NSSelectorFromString("setSecurityRestrictionMode:")
            if preferences.responds(to: selector) {
                preferences.setValue(2, forKey: "securityRestrictionMode")
            }
            configuration.defaultWebpagePreferences = preferences
        }
        if ephemeral {
            configuration.websiteDataStore = .nonPersistent()
        }
    }
}
