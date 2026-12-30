import AppWiring
import InAppSettings
import LoomRenderer
import LoomSignalBridge
import PlatformServices
import Strings
import TelegramUtils

enum StartMenuKeys {
    static func install(_ custom: [KeyboardKey: () -> Void]? = nil, in window: PortableWindow, factor: @escaping (PortableWindow) -> Double = { window in
        Double(RenderWindows.all.first { $0.stage?.window === window }?.interfaceScale ?? 1)
    }) {
        var keys: [KeyboardKey: () -> Void] = [.Q: AppQuit.quit, .M: { Platform.current.application.hide() }]
        #if os(macOS)
        keys[.H] = keys[.M]
        #endif
        keys[.Comma] = {
            guard let main = StartContext.current?.window, main.perform(shortcut: "show_settings") == .invoked else { return }
            NotificationNavigation.uncoverChats()
            main.makeKeyAndOrderFront(nil)
        }
        for (key, step) in [(KeyboardKey.Zero, 0), (.Minus, -1), (.Equal, 1)] {
            keys[key] = { [weak window] in
                DeviceSettings.interfaceScale = InterfaceRules.steppedScale(DeviceSettings.interfaceScale, displayed: Int(((window.map(factor) ?? 1) * 100).rounded()), step: step)
            }
        }
        for (key, action) in (custom ?? keys).merging([.W: { [weak window] in window?.closeOrHide() }], uniquingKeysWith: { given, _ in given }) {
            window.set(key, .command, with: window) { event in
                guard !Shortcuts.shared.belongsToCall(event), event.modifiers.isDisjoint(with: key == .Equal ? [.option, .control] : [.shift, .option, .control]) else { return .rejected }
                if key != .W || !event.isARepeat { action() }
                return .invoked
            }
        }
        window.set(.F11, nil, with: window) { [weak window] event in
            if !event.isARepeat, window?.isBorderless == false, window?.isManagedBySystem == false, !Shortcuts.shared.belongsToCall(event) { window?.toggleFullScreen(nil) }
            return .invoked
        }
    }
}
