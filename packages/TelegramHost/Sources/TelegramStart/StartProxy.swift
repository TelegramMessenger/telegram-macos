import SettingsRules

enum StartProxy {
    /// The Mac's engine only says "available" or "not available"; the engine of this program also says why, and the proxy list shows it.
    /// The call into that engine is compiled only where the manifest of SettingsUI builds it (Linux and Windows).
    static func install() {
        #if os(Linux) || os(Windows)
        ProxyCheckWatch.engine = ProxyCheckWatch.engineCheck
        #endif
    }
}
