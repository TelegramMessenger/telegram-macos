import LoomSignalBridge
import PlatformServices
import Strings

enum StartMenuKeys {
    static var app: [KeyboardKey: () -> Void] {
        let hide = { Platform.current.application.hide() }
        #if os(macOS)
        return [.Q: { Platform.current.application.terminate() }, .M: hide, .H: hide]
        #else
        return [.Q: { Platform.current.application.terminate() }, .M: hide]
        #endif
    }

    static func install(_ keys: [KeyboardKey: () -> Void] = app, in window: PortableWindow) {
        for (key, action) in keys {
            window.set(key, .command, with: window) { event in
                guard event.modifiers.isDisjoint(with: [.shift, .option, .control]) else { return .rejected }
                action()
                return .invoked
            }
        }
    }
}
