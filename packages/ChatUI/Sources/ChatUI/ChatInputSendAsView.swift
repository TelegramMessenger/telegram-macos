import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TelegramTheme
import TelegramContext
import TelegramMedia
import AvatarUI
import FeatureNavigation
import InputDataUI



public final class ChatInputSendAsView : Control {
    private weak var chatInteraction: ChatInteraction?
    private var peers: [SendAsPeer]?
    private var currentPeerId: PeerId?
    private var avatar: AvatarControl?
    private var loomHost: ChatInputSendAsLoomHost?
    private var loomUnavailable = false
    
    public var menuPresentation: AppMenu.Presentation?

    var menuInteraction: ChatInteraction? {
        chatInteraction
    }
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.scaleOnClick = true

        
        
        self.contextMenu = { [weak self] in
            self?.makeMenu()
        }
        
    }

    private func makeMenu() -> ContextMenu? {
        guard let list = self.peers, let chatInteraction = self.chatInteraction else {
            return nil
        }
        return ChatInputSendAsShared.menu(peers: list, currentPeerId: currentPeerId, chatInteraction: chatInteraction, presentation: menuPresentation)
    }
    
    public override func layout() {
        super.layout()
        if let loomHost {
            loomHost.layout(size: frame.size)
            return
        }
        guard let avatar = self.avatar else {
            return
        }
        if avatar.frame.width == 30 {
            avatar.centerY(x: frame.width - avatar.frame.width)
        } else {
            avatar.center()
        }
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public var first: Bool = true
    
    private func makeLoomHost(_ chatInteraction: ChatInteraction) -> ChatInputSendAsLoomHost? {
        if let loomHost {
            return loomHost
        }
        guard !loomUnavailable, avatar == nil, let host = ChatInputSendAsLoomHost(context: chatInteraction.interactionContext, size: frame.size) else {
            loomUnavailable = true
            return nil
        }
        host.mount()
        addSubview(host.container)
        host.screen.role = "sendas"
        host.onTap = { [weak self, weak host] in
            guard let host else { return }
            ChatInputGlassDrag.showMenu(self?.makeMenu(), screen: host.screen)
        }
        loomHost = host
        return host
    }

    public func update(_ peers: [SendAsPeer], currentPeerId: PeerId, chatInteraction: ChatInteraction, animated: Bool, photoSize: CGFloat = 30, loom: Bool = false) {
        let currentIsUpdated = self.currentPeerId != currentPeerId
        self.currentPeerId = currentPeerId
        self.peers = peers
        self.chatInteraction = chatInteraction
        
        let currentPeer = peers.first(where: { $0.peer.id == currentPeerId })
        self.setAccessibilityLabel(ChatInputSendAsShared.label(currentPeer))
        if loom, currentIsUpdated, let host = makeLoomHost(chatInteraction) {
            host.switchTo(currentPeer?.peer._asPeer(), photoSize: photoSize, animated: animated, animatesIn: animated && !first, size: frame.size)
            first = false
            return
        }
        if currentIsUpdated {
            
            if let view = self.avatar {
                if animated {
                    view.layer?.animateScaleSpring(from: 1, to: 0.1, duration: 0.3, removeOnCompletion: false, completion: { [weak view] _ in
                        view?.removeFromSuperview()
                    })
                } else {
                    view.removeFromSuperview()
                }
            }
            let avatar = AvatarControl(font: .avatar(13))
            avatar.frame = NSMakeRect(0, 0, photoSize, photoSize)
            avatar.userInteractionEnabled = false
            avatar.setPeer(account: chatInteraction.interactionContext.account, peer: currentPeer?.peer._asPeer())
            self.addSubview(avatar)
            if photoSize != 30 {
                avatar.center()
            } else {
                avatar.centerY(x: frame.width - avatar.frame.width)
            }
            self.avatar = avatar
            
            if animated, !first {
                avatar.layer?.animateScaleSpring(from: 0.1, to: 1.0, duration: 0.3)
            }
            first = false
        }
    }
}

enum ChatInputSendAsShared {
    static func label(_ currentPeer: SendAsPeer?) -> String {
        return [L.voiceOver.chatSendAs, currentPeer?.peer._asPeer().displayTitle].compactMap { $0 }.joined(separator: ", ")
    }

    static func menu(peers list: [SendAsPeer], currentPeerId: PeerId?, chatInteraction: ChatInteraction, presentation: AppMenu.Presentation?) -> ContextMenu {
        let menu = ContextMenu(presentation: presentation ?? .init(colors: theme.colors), betterInside: true)
        let context = chatInteraction.interactionContext
        var items:[ContextMenuItem] = []
        var peers = list
        if let index = peers.firstIndex(where: { $0.peer.id == currentPeerId }) {
            peers.move(at: index, to: 0)
        }
        let header = ContextMenuItem(L.chat.sendAsHeader)
        header.isEnabled = false
        items.append(header)
        for (i, peer) in peers.enumerated() {
            items.append(ContextSendAsMenuItem(peer: peer, context: context, isSelected: i == 0, handler: { [weak chatInteraction] in
                guard let chatInteraction else { return }
                toggle(peer, chatInteraction: chatInteraction)
            }))
        }
        for item in items {
            menu.addItem(item)
        }
        return menu
    }

    static func toggle(_ peer: SendAsPeer, chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        if peer.isPremiumRequired && !context.isPremium {
            AppActions.perform(.featureShowPremiumBoardingPrompt, context, (context.window, .sendAs, false, nil, nil))
        } else {
            chatInteraction.toggleSendAs(peer.peer.id)
        }
    }
}

final class ChatInputSendAsModel {
    static let size = NSMakeSize(34, 34)

    let host: ChatInputSendAsLoomHost
    private weak var chatInteraction: ChatInteraction?
    private var peers: [SendAsPeer]?
    private var currentPeerId: PeerId?
    private var first = true
    var menuPresentation: AppMenu.Presentation?

    var screen: ChatInputPartScreen {
        host.screen
    }

    var isVisible: Bool {
        host.isVisible
    }

    init?(chatInteraction: ChatInteraction) {
        guard let host = ChatInputSendAsLoomHost(context: chatInteraction.interactionContext, size: ChatInputSendAsModel.size) else { return nil }
        self.host = host
        self.chatInteraction = chatInteraction
        host.screen.role = "sendas"
        host.set(visible: false, animated: false)
        host.onTap = { [weak self] in
            self?.showMenu()
        }
    }

    private func showMenu() {
        guard let peers, let chatInteraction else { return }
        let menu = ChatInputSendAsShared.menu(peers: peers, currentPeerId: currentPeerId, chatInteraction: chatInteraction, presentation: menuPresentation)
        ChatInputGlassDrag.showMenu(menu, screen: host.screen)
    }

    func setVisible(_ visible: Bool, animated: Bool) {
        host.set(visible: visible, animated: animated && host.screen.hostWindow != nil)
    }

    func attach(to document: ChatInputDocumentHost) {
        host.screen.attach(to: document, role: "sendas")
    }

    func update(_ peers: [SendAsPeer], currentPeerId: PeerId, chatInteraction: ChatInteraction, animated: Bool, photoSize: CGFloat = 34) {
        let currentIsUpdated = self.currentPeerId != currentPeerId
        self.currentPeerId = currentPeerId
        self.peers = peers
        self.chatInteraction = chatInteraction
        let currentPeer = peers.first(where: { $0.peer.id == currentPeerId })
        host.label = ChatInputSendAsShared.label(currentPeer)
        if currentIsUpdated {
            host.switchTo(currentPeer?.peer._asPeer(), photoSize: photoSize, animated: animated, animatesIn: animated && !first, size: ChatInputSendAsModel.size)
            first = false
        }
    }
}
