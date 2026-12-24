import AppAnalytics
import Foundation
import PlatformServices
import Postbox
import TelegramCore
import TelegramUtils
import TelegramContext
import TelegramTheme
import FeatureNavigation
import InputDataUI
import WalletContext
import LoomCore
import LoomUI
import LoomTelegramAPI

public func normalizedWalletAddress(_ input: String) -> String? {
    if #available(macOS 10.15, *) { return WalletContext.transferAddress(from: input) }
    return nil
}

@available(macOS 10.15, *)
public final class WalletDestination: LoomBoundLibrary {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    private let usernameAssets: WalletCollectibleAssets?
    let mode: WalletRecipientMode
    let initialAmount: Int64?
    let transferAnimation: WalletSendTransferAnimation?
    let onSuccess: (() -> Void)?
    let avatars: any FeaturePeerAvatarSource

    private var openedCollectiblePreview = false
    public let initialQuery: String
    public var isCollectible: Bool { mode != .transfer }
    public func eligible(_ peer: EnginePeer) -> Bool { (peer._asPeer() as? TelegramUser)?.canBeDirectRecipient(accountPeerId: context.peerId) == true }
    public func title(_ peer: EnginePeer) -> String { peer._asPeer().displayTitle }
    public func update(_ peers: [EnginePeer]) { avatars.update(peers.map { $0._asPeer() }) }
    private weak var sendPage: LoomScreenController?
    weak var modal: LoomScreenModal?

    public init?(_ arguments: LoomScreenArguments) {
        guard let (context, environment, walletContext) = arguments.walletServices else { return nil }
        initialQuery = arguments.state["initialAddress"]?.asString.flatMap { $0.isEmpty ? nil : walletParseRecipient($0) }?.address ?? ""
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        usernameAssets = WalletCollectibleAssets(arguments)
        mode = arguments.native("mode") ?? .transfer
        initialAmount = arguments.state["initialAmount"]?.asInt.map { Int64($0) }
        transferAnimation = arguments.native("animation")
        onSuccess = arguments.native("success")
        avatars = FeaturePeerAvatars.make(account: context.account)
    }

    var window: PlatformWindow {
        return walletUIWindow(context, modal)
    }

    func openSendStep(_ address: String?, _ publicKey: Data?, _ peer: Peer?, _ isTypedRecipient: Bool, amount: Int64?, comment: String?) {
        guard sendPage == nil, let modal else {
            return
        }
        let environment = self.environment
        let window = self.window
        let opensRecipientChat = peer != nil && address != nil
        let initial = isTypedRecipient ? amount ?? initialAmount : nil
        var native: [String: Any] = ["wallet": walletContext, "environment": environment, "parent": modal]
        native["publicKey"] = publicKey
        native["peer"] = peer
        if opensRecipientChat, let peer {
            native["completed"] = walletOpenRecipientChat(environment: environment, window: window, peerId: peer.id)
        } else {
            native["animation"] = transferAnimation
        }
        guard let page = LoomScreens.controller("wallet.send", context: context, state: [
            "initialAddress": address.map(Value.string) ?? .null, "initialAmount": initial.map { .int(Int($0)) } ?? .null,
            "initialComment": isTypedRecipient ? comment.map(Value.string) ?? .null : .null
        ], native: native) as? LoomScreenController else { return }
        page.onClose = { [weak self, weak page] in
            if let page, self?.sendPage === page {
                self?.sendPage = nil
            }
        }
        sendPage = page
        modal.push(page, animated: true)
    }

    func openCollectiblePreview(_ address: String, _ recipientPeer: EnginePeer?, _ collectible: WalletContext.Collectible) {
        guard !openedCollectiblePreview, let modal else {
            return
        }
        openedCollectiblePreview = true
        let targetWindow = window
        modal.closeDirectly()
        let subject = WalletTransactionSubject.collectiblePreview(address: address, recipientPeer: recipientPeer, collectible: collectible)
        LoomScreens.present("wallet.transaction", context: context, native: ["environment": environment, "wallet": walletContext, "subject": subject, "success": onSuccess as Any], window: targetWindow)
    }

    public func open(_ address: String?, _ key: Data?, _ peer: EnginePeer?, _ typed: Bool, _ amount: Int64?, _ comment: String?) {
        switch mode {
        case .transfer: openSendStep(address, key, peer?._asPeer(), typed, amount: amount, comment: comment)
        case let .collectible(item): if let address { openCollectiblePreview(address, peer, item) }
        }
    }

    public func moveToGifts() {
        guard let (collectible, slug) = mode.giftForMove(restrictsTrading: environment.restrictsCollectibleTrading) else { return }
        walletMoveCollectibleToGifts(context: context, environment: environment, walletContext: walletContext, collectible: collectible, slug: slug, name: collectible.name, window: context.window)
    }

    public func deposit(_ address: String) {
        LoomScreens.present("wallet.receive", context: context, state: ["address": .string(address)], native: ["environment": environment, "wallet": walletContext], window: window)
    }

    public func bind(_ screen: inout LoomScreenConfiguration) {
        if let usernameAssets {
            usernameAssets.bind(&screen)
            screen.state["usernameMode"] = true
            screen.meta.merge(WalletLoomScreens.usernameRecipientMeta) { $1 }
        }
        screen.images = avatars
        guard case let .collectible(item) = mode else { return }
        screen.state["collectible"] = ["isGift": .bool(item.kind == .gift), "slug": item.giftSlug.map(Value.string) ?? .null,
                                       "restrictsTrading": .bool(environment.restrictsCollectibleTrading)]
        screen.meta["analytics"] = .string(AnalyticsScreen.walletCollectibleRecipient.rawValue)
    }

    public func attach(_ screen: LoomScreenController) { modal = screen.hostModal; usernameAssets?.attach(screen) }
}
