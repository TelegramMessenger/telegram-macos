import Foundation
import ChatCore
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI

public final class ChatInputSendAsModel {
    public let screen: ChatInputPartScreen
    public var menuPresentation: TelegramPresentationTheme?
    private let avatars: any LoomPeerAvatarSource
    private weak var chatInteraction: ChatInteraction?
    private var peers: [SendAsPeer] = []
    private var state: LoomRecord

    public var isVisible: Bool { state["off"] != .bool(true) }

    public init?(chatInteraction: ChatInteraction, standaloneSize: NSSize? = nil) {
        let context = chatInteraction.interactionContext
        let size = standaloneSize ?? NSMakeSize(34, 34)
        let avatars = LoomPeerAvatars.make(account: context.account, placeholderFont: { _ in .avatar(13) })
        let initial: LoomRecord = ["w": loomD(size.width), "h": loomD(size.height), "off": true, "items": [],
                                   "interactiveStandalone": .bool(standaloneSize != nil)]
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = ChatInputPartScreen(.bundled(id: "chat.input.sendas", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: NSRect(origin: .zero, size: size), state: ["s": .record(initial)], images: avatars) else { return nil }
        self.screen = screen
        self.avatars = avatars
        self.state = initial
        self.chatInteraction = chatInteraction
        screen.role = "sendas"
        screen.onEvent = { [weak self] name, _ in
            if name == "partTap" { self?.showMenu() }
        }
    }

    private func showMenu() {
        guard isVisible, let chatInteraction, let view = screen.menuView,
              let event = screen.pressEvent(rect: view.element(id: "button").map { view.rect(of: $0) } ?? view.bounds) else { return }
        let context = chatInteraction.interactionContext
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, roundsForumAvatars: true, placeholderFont: { _ in .avatar(14) })
        avatars.update(peers.map { $0.peer._asPeer() })
        var options = LoomMenuHost.Options(presentation: (menuPresentation ?? theme).colors, betterInside: true)
        options.images = avatars
        let data: [String: Value] = ["peers": state["peers"] ?? [], "current": state["current"] ?? .null, "premium": .bool(context.isPremium)]
        LoomMenuHost.show("chat.input.sendas.menu", bundle: ChatInputPanelBundle.bundle, data: data, event: event, for: view, account: context, options: options) { [weak chatInteraction, peers] id in
            guard let chatInteraction, let peer = peers.first(where: { String($0.peer.id.toInt64()) == id }) else { return }
            let context = chatInteraction.interactionContext
            let plan = ChatInputRootPlanner.shared.resolve("sendAsPicked", [.bool(peer.isPremiumRequired), .bool(context.isPremium)], document: nil)
            switch plan["destination"]?.asString {
            case "premium": AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .sendAs, false, nil, nil))
            case "select": chatInteraction.toggleSendAs(peer.peer.id)
            default: break
            }
        }
    }

    public func setVisible(_ visible: Bool, animated: Bool) {
        guard visible != isVisible else { return }
        push(["off": .bool(!visible), "anim": .bool(animated && screen.hostWindow != nil)])
    }

    public func attach(to document: ChatInputDocumentHost) { screen.attach(to: document, role: "sendas") }

    public func update(_ peers: [SendAsPeer], currentPeerId: PeerId, chatInteraction: ChatInteraction, animated: Bool, photoSize: CGFloat = 34) {
        self.peers = peers
        self.chatInteraction = chatInteraction
        if let selected = peers.first(where: { $0.peer.id == currentPeerId }) { avatars.update([selected.peer._asPeer()]) }
        let records: [Value] = peers.map { peer in
            let raw = peer.peer._asPeer()
            return ["id": .string(String(raw.id.toInt64())), "title": .string(raw.displayTitle),
                    "isUser": .bool(raw.isUser), "isGroup": .bool(raw.isGroup), "isSupergroup": .bool(raw.isSupergroup),
                    "subscribers": peer.subscribers.map { .int(Int($0)) } ?? .null, "premiumRequired": .bool(peer.isPremiumRequired)]
        }
        push(["peers": .list(records), "current": .string(String(currentPeerId.toInt64())), "side": loomD(photoSize), "animated": .bool(animated)])
    }

    private func push(_ update: Value) {
        let next = ChatInputRootPlanner.shared.resolve("sendAsPanel", [.record(state), update, .double(ProcessInfo.processInfo.systemUptime)], document: screen.documentHost, cache: false)
        guard next != state, next["items"] != nil else { return }
        state = next
        inCATransaction { _ = screen.handle("update", [.record(next)]) }
        if let key = next["expire"], key != .null, let duration = next["d"]?.asDouble {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in self?.push(["remove": key]) }
        }
    }
}
