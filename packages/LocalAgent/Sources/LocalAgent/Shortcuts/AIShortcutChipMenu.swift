import Foundation
import Localization

public enum AIShortcutChipMenu {
    public enum Action: Equatable {
        case stop
        case keep
        case edit
        case library
        case hide
        case remove
        case delete
        case separator
    }

    public static func actions(_ kind: AIShortcutChip.Kind, isRunning: Bool) -> [Action] {
        let base: [Action]
        switch kind {
        case .suggested:
            base = [.keep, .edit, .separator, .hide]
        case .pinned:
            base = [.edit, .library, .separator, .remove, .delete]
        }
        return isRunning ? [.stop] + base : base
    }

    @discardableResult
    public static func apply(_ action: Action, to shortcut: AIShortcut, in scope: String, store: AIShortcutStore) -> Bool {
        switch action {
        case .keep:
            store.pin(store.save(shortcut).id)
        case .hide:
            store.hide(shortcut.id, in: scope)
        case .remove:
            store.unpin(shortcut.id)
        case .delete:
            store.delete(shortcut.id)
        case .stop, .edit, .library, .separator:
            return false
        }
        return true
    }

    public static func deleteInformation(_ shortcut: AIShortcut, store: AIShortcutStore) -> String {
        return store.isPinned(shortcut.id) ? strings().aiShortcutChipMenuRemovedFromAllChats : strings().aiShortcutChipMenuRemovedFromLibrary
    }
}
