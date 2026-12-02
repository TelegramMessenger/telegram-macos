import Cocoa
import TGUIKit
import LoomCore
import LoomTelegram

enum ChatInputActionsLoomLibrary {
    static func make(_ model: @escaping () -> ChatInputActionsModel?) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.chatInputActions])
        func shown(_ args: [Value]) -> (model: ChatInputActionsModel, id: String, anchor: ChatInputActionAnchor?)? {
            guard let model = model(), let id = args.first?.asString, model.host.isShown(id) else { return nil }
            model.hover.cancel()
            return (model, id, model.anchor(id))
        }
        libraries.implementAction("chatInputActions.tap") { args, _ in
            guard let hit = shown(args) else { return }
            let model = hit.model, id = hit.id, anchor = hit.anchor
            let chatInteraction = model.chatInteraction
            if id == "entertainments" {
                model.entertainmentClick(anchor)
            } else if id == "shortcuts" {
                if let anchor {
                    model.shortcutsToggle?.tap(anchor)
                }
            } else if id == "keyboard" {
                model.toggleKeyboard()
            } else if id == "mute" {
                ChatInputActionsShared.toggleMute(chatInteraction, tooltipAnchor: anchor)
                model.refreshMute()
            } else if id == "gift" {
                chatInteraction.sendGift({ [weak model] in model?.anchor("gift") })
            } else if id == "suggestPost" {
                chatInteraction.suggestPost()
            } else if id == "scheduled" {
                chatInteraction.openScheduledMessages()
            } else if id == "secretTimer" {
                if model.secretMenuOnClick {
                    model.showMenu(model.secretTimerMenu(), anchor: anchor, fromPress: true)
                } else if let anchor {
                    chatInteraction.showDeleterSetup(anchor)
                }
            }
        }
        let menu: ([Value], LoomCall) -> Void = { args, _ in
            guard let hit = shown(args) else { return }
            let model = hit.model, id = hit.id, anchor = hit.anchor
            if id == "shortcuts" {
                model.showMenu(model.shortcutsMenu(anchor), anchor: anchor)
            } else if id == "secretTimer", model.secretMenuOnClick {
                model.showMenu(model.secretTimerMenu(), anchor: anchor)
            }
        }
        libraries.implementAction("chatInputActions.long", menu)
        libraries.implementAction("chatInputActions.menu", menu)
        libraries.implementAction("chatInputActions.hover") { args, _ in
            guard let model = model(), args.first?.asString == "entertainments" else { return }
            let hovering = args.count > 1 && args[1] == .bool(true)
            model.hover.update(hovering) { [weak model] in
                guard let model, !model.isHidden else { return }
                guard ChatInputActionsShared.usesEntertainmentPopover(model.chatInteraction) || !ChatInputUIHooks.shared.isEntertainmentSidebarVisible(model.window) else { return }
                model.showEntertainment(model.anchor("entertainments"))
            }
        }
        return libraries
    }

}
