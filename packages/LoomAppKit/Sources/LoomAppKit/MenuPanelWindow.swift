import PlatformServices
import AppKit

public final class MenuPanelWindow: Window {
}

public func restoreMainWindow(after window: NSWindow, preferred: NSWindow?) {
    guard Platform.current.application.isActive else {
        return
    }
    if let main = NSApp.mainWindow, main !== window, main.isVisible {
        return
    }
    if let preferred, preferred !== window, preferred.isVisible, preferred.canBecomeMain {
        preferred.makeMain()
    } else if let key = NSApp.keyWindow, key !== window, key.isVisible, key.canBecomeMain {
        key.makeMain()
    }
}
