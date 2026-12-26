import PlatformServices

public extension LockdownMode {
    static var blocksWebPages: Bool { effectiveRule(for: .advancedWebFeatures) != .allow && Platform.current.webViews?.opensLockedDownPages == false }

    static func applyWebLockdown(to configuration: PlatformWebViewConfiguration, ephemeral: Bool = true) {
        if effectiveRule(for: .advancedWebFeatures) != .allow {
            configuration.enableLockdown(ephemeral: ephemeral)
        }
    }
}
