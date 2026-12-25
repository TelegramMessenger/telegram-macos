import SettingsRules

enum StartProxy {
    static func install() {
        #if os(Linux) || os(Windows)
        ProxyCheckWatch.engine = ProxyCheckWatch.engineCheck
        #endif
    }
}
