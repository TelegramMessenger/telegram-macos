import LoomSignalBridge
import PlatformServices
import Strings

enum StartMenuKeys {
    static func install(in window: PortableWindow, quit: @escaping () -> Void = { Platform.current.application.terminate() }, minimize: @escaping () -> Void = { Platform.current.application.hide() }) {
        for (key, action) in [(KeyboardKey.Q, quit), (.M, minimize)] {
            window.set(key, .command, with: window) { event in
                guard event.modifiers.isDisjoint(with: [.shift, .option, .control]) else { return .rejected }
                action()
                return .invoked
            }
        }
    }
}
