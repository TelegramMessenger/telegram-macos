import TelegramCore; import Foundation; import LoomUI; import PlatformServices
import TelegramContext
import TelegramTheme
import TelegramUtils
import HiddenChats
import LoomCore
import InputDataUI
import LockdownDialogs

public protocol UIChatListTextAction {
    var text: String { get }
    var info: String { get }

    func action() -> Void
    func dismiss() -> Void

    var canDismiss: Bool { get }

    var icon: LoomPixelImage? { get }

    func isEqual(_ rhs: any UIChatListTextAction) -> Bool
}

public extension UIChatListTextAction {
    var icon: LoomPixelImage? {
        return nil
    }
}

struct ChatListBannerAction: UIChatListTextAction {
    enum Kind: Equatable {
        case balance, frozen, simLimited, suggestion, hidden, crash(String, String, String)
    }

    let kind: Kind
    let text: String
    let info: String
    var titleEntities: [MessageTextEntity] = []
    var infoEntities: [MessageTextEntity] = []
    var icon: LoomPixelImage? = nil
    let open: () -> Void
    var close: () -> Void = {}

    var canDismiss: Bool { kind != .frozen && kind != .simLimited }
    func action() { open() }
    func dismiss() { close() }
    func isEqual(_ rhs: any UIChatListTextAction) -> Bool { (rhs as? Self)?.kind == kind }

    static func crash(_ card: ChatListCrashReportCard) -> Self {
        Self(kind: .crash(card.id, card.title, card.info),
             text: card.title, info: card.info,
             icon: card.icon, open: card.action, close: card.dismiss)
    }

    static func hidden(_ account: Account, _ labels: ChatListSlots) -> Self {
        Self(kind: .hidden, text: labels.text("title"), info: labels.text("info"),
             open: { HiddenChatsEntry.shared.addChats?(account) },
             close: { HiddenChatsContext.context(for: account).dismissAddHint() })
    }

    static func balance(_ context: any AccountContextProtocol, _ labels: ChatListSlots) -> Self {
        Self(kind: .balance, text: labels.text("title"), info: labels.text("info"), open: {
            AppActions.perform(.featureShowStarsProlongSubscriptionTopup, context, (context.window, .init(context.myPeer!), 500))
        })
    }

    static func frozen(_ context: any AccountContextProtocol, _ labels: ChatListSlots) -> Self {
        Self(kind: .frozen, text: labels.text("title"), info: labels.text("info"),
             open: { LoomScreens.open("passkeys.frozenaccount", context: context, presentation: .modal) })
    }

    static func suggestion(_ context: any AccountContextProtocol, id: String, url: String, title: ServerSuggestionInfo.Item.Text, subtitle: ServerSuggestionInfo.Item.Text) -> Self {
        Self(kind: .suggestion, text: title.string, info: subtitle.string, titleEntities: title.entities, infoEntities: subtitle.entities, open: {
            AppActions.perform(.chatExecuteInAppLink, context, (url.nsstring, { peerId, _, messageId, action in
                confirmLockdownChatNavigation(context: context, peerId: peerId) {
                    if let chat = LoomScreens.controller("chat.screen", context: context, state: ["peerId": .int(Int(peerId.toInt64())), "additional": .bool(true)], native: ["focus": ChatFocusTarget(messageId: messageId) as Any, "action": action as Any]) as? LoomScreenController {
                        context.bindings.rootNavigation().push(chat)
                    }
                }
            }))
        }, close: { _ = context.engine.notices.dismissServerProvidedSuggestion(suggestion: id).start() })
    }
}

extension UIChatListTextAction {
    var bannerData: Value {
        let banner = self as? ChatListBannerAction
        let kind: String
        switch banner?.kind {
        case .balance: kind = "balance"
        case .hidden: kind = "hidden"
        case .suggestion: kind = "suggestion"
        case .frozen: kind = "frozen"
        default: kind = "custom"
        }
        return .record(["kind": .string(kind), "title": .string(text), "info": .string(info), "icon": .bool(icon != nil),
                        "titleEntities": LoomInputRichText.displayRecords(banner?.titleEntities ?? []),
                        "infoEntities": LoomInputRichText.displayRecords(banner?.infoEntities ?? [])])
    }
}
