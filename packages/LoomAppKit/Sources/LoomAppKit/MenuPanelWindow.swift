import PlatformServices
import AppKit
import LoomUI
@_exported import InAppSettings

public extension Shortcuts {
    func applyMenuEquivalents(to menu: NSMenu) {
        let targets = menuCommands(keyedBy: NSSelectorFromString)
        guard !targets.isEmpty else { return }
        func visit(_ menu: NSMenu) {
            for item in menu.items {
                if let command = item.action.flatMap({ targets[$0] }) { item.apply(shortcut: menuShortcut(for: command)) }
                if let submenu = item.submenu { visit(submenu) }
            }
        }
        visit(menu)
    }
}

public extension NSMenuItem {
    func apply(shortcut: KeyboardShortcut?) {
        if let shortcut, let character = shortcut.menuKeyEquivalent {
            keyEquivalent = character
            keyEquivalentModifierMask = .init(rawValue: shortcut.modifiers.rawValue)
        } else {
            keyEquivalent = ""
            keyEquivalentModifierMask = []
        }
    }

    func apply(shortcutFor command: String) { apply(shortcut: Shortcuts.shared.menuShortcut(for: command)) }
}

public final class MenuPanelWindow: Window {
    private let owner: AnyObject?

    public init(popup rect: CGRect, holding owner: AnyObject? = nil) {
        self.owner = owner
        super.init(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        (_canBecomeMain, _canBecomeKey, level, backgroundColor) = (false, false, .popUpMenu, .clear)
        (isOpaque, hasShadow) = (false, false)
        contentView?.wantsLayer = true
    }
}

public extension Window {
    func raise(by offset: CGFloat, display: Bool) { setFrame(frame.offsetBy(dx: 0, dy: offset), display: display, animate: false) }

    func setTyping(_ typing: Bool, over main: PlatformWindow) {
        guard let main = main as? Window else { return }
        _canBecomeKey = typing
        (typing ? self : main).makeKey()
        let next = typing ? main : self
        if typing ? isMainWindow && main !== self : self is MenuPanelWindow, next.isVisible, next.canBecomeMain { next.makeMain() }
    }
}

public final class FocusAnchor: NSResponder {
    private let copied: () -> Void, resigned: () -> Void

    public init(copied: @escaping () -> Void, resigned: @escaping () -> Void) {
        (self.copied, self.resigned) = (copied, resigned)
        super.init()
    }

    required init?(coder: NSCoder) { nil }
    @objc public func copy(_: Any?) { copied() }
    public override func resignFirstResponder() -> Bool {
        resigned()
        return true
    }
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
