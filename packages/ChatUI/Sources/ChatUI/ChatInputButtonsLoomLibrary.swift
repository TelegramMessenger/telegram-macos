import Cocoa
import TGUIKit
import LoomCore
import LoomTelegram

enum ChatInputButtonsLoomLibrary {
    static func library(role: String) -> LoomLibrary {
        if role == "ai" {
            return LoomTelegramLibraries.chatInputAI
        }
        if role == "expand" {
            return LoomTelegramLibraries.chatInputExpand
        }
        return LoomTelegramLibraries.chatInputAttach
    }

    static func button(role: String, _ slot: @escaping () -> ChatInputButtonLoomSlot?) -> LoomLibraries {
        let declared = Self.library(role: role)
        let libraries = LoomLibraries([declared])
        let name = declared.name
        libraries.implementAction(name + ".tap") { _, _ in
            guard let slot = slot(), slot.isVisible else { return }
            slot.onTap?()
        }
        libraries.implementAction(name + ".long") { _, _ in
            guard let slot = slot(), slot.isVisible else { return }
            slot.onLong?()
        }
        libraries.implementAction(name + ".menu") { _, _ in
            guard let slot = slot(), slot.isVisible else { return }
            slot.onMenu?()
        }
        libraries.implementAction(name + ".drag") { args, _ in
            guard let slot = slot(), slot.isVisible, let onDrag = slot.onDrag else { return }
            let drag = ChatInputButtonsLoomForward.drag(args)
            onDrag(drag.dx, drag.dy, drag.ended)
        }
        return libraries
    }

    static func expand(_ button: @escaping () -> ChatInputDocumentExpandButton?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputExpand])
        libraries.implementAction("chatInputExpand.tap") { _, _ in
            button()?.onTap?()
        }
        libraries.implementAction("chatInputExpand.long") { _, _ in }
        libraries.implementAction("chatInputExpand.menu") { _, _ in }
        libraries.implementAction("chatInputExpand.drag") { _, _ in }
        return libraries
    }

    static func botMenu(_ host: @escaping () -> ChatInputBotMenuLoomHost?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputBotMenu])
        libraries.implementAction("chatInputBotMenu.tap") { _, _ in
            guard let host = host(), host.isVisible else { return }
            host.onTap?()
        }
        libraries.implementAction("chatInputBotMenu.drag") { args, _ in
            guard let host = host(), host.isVisible else { return }
            let drag = ChatInputButtonsLoomForward.drag(args)
            host.onDrag?(drag.dx, drag.dy, drag.ended)
        }
        return libraries
    }
}
