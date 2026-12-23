import Foundation
import ChatCore
import FoundationUtils
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram

public final class ChatInputSendAsModel {
    private struct Peer: LoomEncodableRecord {
        let id, title: String, isUser, isGroup, isSupergroup: Bool, subscribers: Int32?, premiumRequired: Bool
    }

    public let screen: ChatInputPartScreen
    public var menuPresentation: TelegramPresentationTheme?
    private let avatars: any LoomPeerAvatarSource
    private weak var chatInteraction: ChatInteraction?
    private var peers: [SendAsPeer] = []
    private var records: [Peer] = []
    private var current: String?
    public private(set) var isVisible = false

    public init?(chatInteraction: ChatInteraction, standaloneSize: NSSize? = nil) {
        let context = chatInteraction.interactionContext
        let avatars = LoomPeerAvatars.make(account: context.account, placeholderFont: { _ in .avatar(13) })
        if let size = standaloneSize {
            let initial: Value = ["w": loomD(size.width), "h": loomD(size.height), "off": true, "items": [], "interactiveStandalone": true]
            guard let environment = (context as? LoomUIContextProviding)?.loomUI,
                  let screen = ChatInputPartScreen(.bundled(id: "chat.input.sendas", bundle: ChatInputPanelBundle.bundle), environment: environment, frame: NSRect(origin: .zero, size: size), state: ["s": initial], images: avatars) else { return nil }
            self.screen = screen
        } else {
            screen = ChatInputPartScreen(kind: "sendas", state: [:], images: avatars)
        }
        self.avatars = avatars
        self.chatInteraction = chatInteraction
        screen.role = "sendas"
        screen.onEvent = { [weak self] name, _ in
            if name == "partTap" { self?.showMenu() }
        }
    }

    private func showMenu() {
        guard isVisible, let chatInteraction, let view = screen.menuView,
              let event = screen.pressEvent(rect: screen.elementRegion("button")?.rect ?? view.bounds) else { return }
        let context = chatInteraction.interactionContext
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, roundsForumAvatars: true, placeholderFont: { _ in .avatar(14) })
        avatars.update(peers.map { $0.peer._asPeer() })
        var options = LoomMenuHost.Options(presentation: (menuPresentation ?? theme).colors, betterInside: true)
        options.images = avatars
        LoomMenuHost.show("chat.input.sendas.menu", bundle: ChatInputPanelBundle.bundle, data: ["peers": records.loomValue, "current": current.loomValue, "premium": .bool(context.isPremium)], event: event, for: view, account: context, options: options) { [weak chatInteraction, peers] id in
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
        isVisible = visible
        push(["off": .bool(!visible), "anim": .bool(animated && screen.hostWindow != nil)])
    }

    public func attach(to document: ChatInputDocumentHost) { screen.attach(to: document, role: "sendas") }

    public func update(_ peers: [SendAsPeer], currentPeerId: PeerId, chatInteraction: ChatInteraction, animated: Bool, photoSize: CGFloat = 34) {
        self.peers = peers
        self.chatInteraction = chatInteraction
        if let selected = peers.first(where: { $0.peer.id == currentPeerId }) { avatars.update([selected.peer._asPeer()]) }
        records = peers.map { peer in
            let raw = peer.peer._asPeer()
            return Peer(id: String(raw.id.toInt64()), title: raw.displayTitle, isUser: raw.isUser, isGroup: raw.isGroup, isSupergroup: raw.isSupergroup,
                        subscribers: peer.subscribers, premiumRequired: peer.isPremiumRequired)
        }
        current = String(currentPeerId.toInt64())
        push(["peers": records.loomValue, "current": current.loomValue, "side": loomD(photoSize), "animated": .bool(animated)])
    }

    private func push(_ update: Value) {
        let args: [Value] = [update, composerNow]
        if let document = screen.documentHost { document.drive("sendAsPanel", args) } else { inCATransaction { _ = screen.standaloneView?.handle("sendAsPanel", args) } }
    }
}
