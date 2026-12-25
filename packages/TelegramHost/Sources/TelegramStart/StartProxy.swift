import SettingsRules

enum StartProxy {
    /// The Mac's engine only says "available" or "not available"; the engine of this program also says why, and the proxy list shows it.
    static func install() { ProxyCheckWatch.engine = ProxyCheckWatch.engineCheck }
}
