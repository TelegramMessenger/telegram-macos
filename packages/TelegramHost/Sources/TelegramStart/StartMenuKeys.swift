import InAppSettings
import LoomSignalBridge
import PlatformServices
import Strings

enum StartMenuKeys {
    static var usual: [KeyboardKey: () -> Void] {
        var keys: [KeyboardKey: () -> Void] = [.Q: { Platform.current.application.terminate() }, .M: { Platform.current.application.hide() }]
        #if os(macOS)
        keys[.H] = keys[.M]
        #endif
        keys[.Comma] = {
            if let main = StartContext.current?.window, main.perform(shortcut: "show_settings") == .invoked { main.makeKeyAndOrderFront(nil) }
        }
        for (key, step) in [(KeyboardKey.Zero, 0), (.Minus, -1), (.Equal, 1)] {
            keys[key] = { FastSettings.interfaceScale = FastSettings.steppedScale(FastSettings.interfaceScale, displayed: 100, step: step) }
        }
        return keys
    }

    static func install(_ keys: [KeyboardKey: () -> Void] = usual, in window: PortableWindow) {
        for (key, action) in keys.merging([.W: { [weak window] in window?.closeOrHide() }], uniquingKeysWith: { given, _ in given }) {
            window.set(key, .command, with: window) { event in
                guard !Shortcuts.shared.belongsToCall(event), event.modifiers.isDisjoint(with: key == .Equal ? [.option, .control] : [.shift, .option, .control]) else { return .rejected }
                action()
                return .invoked
            }
        }
        window.set(.F11, nil, with: window) { [weak window] event in
            if !event.isARepeat, !Shortcuts.shared.belongsToCall(event) { window?.toggleFullScreen(nil) }
            return .invoked
        }
    }
}
