import Cocoa
import TGUIKit
import ChatModeTypes
import LoomCore
import LoomTelegram

enum ChatInputPartsLoomLibrary {
    static func selection(_ host: @escaping () -> ChatInputSelectionLoomHost?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputSelection])
        libraries.implementAction("chatInputSelection.tap") { args, _ in
            guard let id = args.first?.asString else { return }
            host()?.onTap?(id)
        }
        return libraries
    }

    static func sendAs(_ host: @escaping () -> ChatInputSendAsLoomHost?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputSendAs])
        libraries.implementAction("chatInputSendAs.tap") { _, _ in
            guard let host = host(), host.isVisible else { return }
            host.onTap?()
        }
        return libraries
    }

    static func actionChips(_ owner: @escaping () -> ChatActionChipsLoom?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputActionChips])
        func target(_ args: [Value]) -> (owner: ChatActionChipsLoom, chip: ChatCustomActionChip, anchor: NSView)? {
            guard let owner = owner(), let id = args.first?.asString, let chip = owner.chips.first(where: { $0.id == id }), let anchor = owner.anchor(for: id) else { return nil }
            return (owner, chip, anchor)
        }
        libraries.implementAction("chatInputActionChips.tap") { args, _ in
            guard let hit = target(args) else { return }
            let owner = hit.owner, chip = hit.chip
            if chip.style != .add, !chip.isRunning, let launch = owner.launch, let source = owner.snapshot(id: chip.id) {
                launch(source)
                owner.flown.insert(chip.id)
                owner.push()
            }
            chip.tap(hit.anchor)
        }
        libraries.implementAction("chatInputActionChips.menu") { args, _ in
            guard let hit = target(args) else { return }
            let items = hit.chip.menu(hit.anchor)
            guard !items.isEmpty, let event = hit.owner.screen.menuEvent ?? NSApp.currentEvent else { return }
            let menu = ContextMenu()
            for item in items {
                menu.addItem(item)
            }
            AppMenu.show(menu: menu, event: event, for: hit.anchor)
        }
        return libraries
    }

    static func dictation(_ owner: @escaping () -> ChatDictationEnhanceLoom?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputDictation])
        libraries.implementAction("chatInputDictation.enhance") { _, _ in
            guard let owner = owner(), !owner.isWorking else { return }
            owner.onEnhance?()
        }
        libraries.implementAction("chatInputDictation.styles") { _, _ in
            guard let owner = owner(), !owner.isWorking else { return }
            if let onStyles = owner.onStyles, let event = owner.screen.menuEvent ?? NSApp.currentEvent {
                onStyles(event)
            } else {
                owner.onEnhance?()
            }
        }
        return libraries
    }
}
