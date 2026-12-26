import LoomSignalBridge
import PlatformServices
import Strings

enum StartMenuKeys {
    static var usual: [KeyboardKey: () -> Void] {
        let hide = { Platform.current.application.hide() }
        var keys: [KeyboardKey: () -> Void] = [.Q: { Platform.current.application.terminate() }, .M: hide]
        #if os(macOS)
        keys[.H] = hide
        #endif
        return keys
    }

    static func install(_ keys: [KeyboardKey: () -> Void] = usual, in window: PortableWindow) {
        for (key, action) in keys {
            window.set(key, .command, with: window) { event in
                guard event.modifiers.isDisjoint(with: [.shift, .option, .control]) else { return .rejected }
                action()
                return .invoked
            }
        }
        window.set(.F11, nil, with: window) { [weak window] event in
            if !event.isARepeat { window?.toggleFullScreen(nil) }
            return .invoked
        }
    }
}
