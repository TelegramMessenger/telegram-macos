import Cocoa
@_exported import InAppSettings

public extension KeyboardShortcut {
    init?(event: NSEvent) {
        self.init(keyCode: event.keyCode, modifiers: PlatformModifierFlags(rawValue: event.modifierFlags.rawValue))
    }
}

public extension Shortcuts {
    func menuSelector(for command: String) -> Selector? {
        (catalog.action(command)?.menu ?? commands.first { $0.id == command }?.menu).map(NSSelectorFromString)
    }

    func applyMenuEquivalents(to menu: NSMenu) {
        var targets: [Selector: String] = [:]
        for action in catalog.actions { if let name = action.menu { targets[NSSelectorFromString(name)] = action.id } }
        for command in commands { if let name = command.menu { targets[NSSelectorFromString(name)] = command.id } }
        guard !targets.isEmpty else { return }
        func visit(_ menu: NSMenu) {
            for item in menu.items {
                if let action = item.action, let command = targets[action] {
                    item.apply(shortcut: shortcuts(for: command).first { $0.menuKeyEquivalent != nil })
                }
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
            keyEquivalentModifierMask = NSEvent.ModifierFlags(rawValue: shortcut.modifiers.rawValue)
        } else {
            keyEquivalent = ""
            keyEquivalentModifierMask = []
        }
    }

    func apply(shortcutFor command: String) {
        apply(shortcut: Shortcuts.shared.shortcuts(for: command).first { $0.menuKeyEquivalent != nil })
    }
}
