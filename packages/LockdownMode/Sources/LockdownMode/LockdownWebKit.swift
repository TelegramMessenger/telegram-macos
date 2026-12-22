import PlatformServices

public extension LockdownMode {
    static func applyWebLockdown(to configuration: PlatformWebViewConfiguration, ephemeral: Bool = true) {
        if effectiveRule(for: .advancedWebFeatures) != .allow {
            configuration.enableLockdown(ephemeral: ephemeral)
        }
    }
}
