import PlatformServices
import AppKit

public final class MenuPanelWindow: Window {
}

public final class CompanionWindow: Window {
    private weak var host: Window?
    private let margin: CGFloat

    public init(over host: Window, margin: CGFloat) {
        (self.host, self.margin) = (host, margin)
        super.init(contentRect: host.frame.insetBy(dx: -margin, dy: -margin), styleMask: [.borderless], backing: .buffered, defer: false)
        colorSpace = nil
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        level = host.level
        appearance = host.appearance
        _canBecomeKey = false
        _canBecomeMain = false
        contentView?.wantsLayer = true
        contentView?.layer?.masksToBounds = false
    }

    public var isAttached: Bool { parent != nil }

    public func attach() {
        guard let host else { return }
        followHost()
        if parent !== host { host.addChildWindow(self, ordered: .above) }
    }

    public func detach() {
        host?.removeChildWindow(self)
        orderOut(nil)
    }

    public func followHost() {
        guard let frame = host?.frame.insetBy(dx: -margin, dy: -margin), self.frame != frame else { return }
        setFrame(frame, display: false)
    }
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
