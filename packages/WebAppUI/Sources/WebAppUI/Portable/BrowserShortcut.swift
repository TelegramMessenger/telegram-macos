import PlatformServices
import Strings

enum BrowserShortcut {
    case closeTab
    case forwardToWindow

    init?(_ event: PlatformInputEvent) {
        guard event.modifiers.contains(.command) else { return nil }
        if event.characters?.lowercased() == "w" {
            self = .closeTab
            return
        }
        switch event.keyPress.flatMap(KeyboardKey.init(rawValue:)) {
        case .Escape, .Zero, .One, .Two, .Three, .Four, .Five, .Six, .Seven, .Eight, .Nine:
            self = .forwardToWindow
        default:
            return nil
        }
    }
}
