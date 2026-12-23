import CLoomHost
import PlatformServices

struct ClientWindow {
    static let host = ClientWindow(isActive: { loom_host_active() }, activate: { loom_host_activate() })
    static var shown: ClientWindow?

    let isActive: () -> Bool
    let activate: () -> Void

    static var isFocused: Bool { shown?.isActive() ?? Platform.current.application.isActive }
    static var isWatched: Bool { isFocused || shown == nil && !Platform.current.application.isRunning }

    static func bringForward() {
        Platform.current.application.activate(ignoringOtherApps: true)
        shown?.activate()
    }
}
