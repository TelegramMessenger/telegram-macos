import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum InvitePrivacyLimitedLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, ids: [PeerId], forbidden: [TelegramForbiddenInvitePeer]) -> LoomLibraries {
        let account = context.account
        var availableLink: String?
        var allowedRecipients: Set<PeerId> = []
        let peers = context.engine.data.get(
            EngineDataList(ids.map { TelegramEngine.EngineData.Item.Peer.Peer(id: $0) }),
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
        )
        let exportedInvitation = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.ExportedInvitation(id: peerId))
        let meUrlPrefix = context.meUrlPrefix
        let invitation = combineLatest(peers, exportedInvitation)
            |> map { peers, exported -> ([Peer], String?) in
                let username = peers.1?._asPeer().addressName
                return (peers.0.compactMap { $0?._asPeer() }, exported?.link ?? username.map { meUrlPrefix + $0 })
            }
        let libraries = make(account: account, invitation: invitation, forbidden: forbidden) { link, recipients in
            availableLink = link
            allowedRecipients = recipients
        }
        libraries.implementAction("invitePrivacy.send") { args, _ in
            guard let link = availableLink else { return }
            var recipients = allowedRecipients
            let message = EnqueueMessage.message(text: link, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
            for value in args.first?.asList ?? [] {
                guard let raw = value.asString.flatMap(Int64.init) else { continue }
                let recipient = PeerId(raw)
                guard recipients.remove(recipient) != nil else { continue }
                _ = enqueueMessages(account: account, peerId: recipient, messages: [message]).startStandalone()
            }
        }
        return libraries
    }

    #if DEBUG
    public static func preview(context: any AccountContextProtocol, peers: [Peer], forbidden: [TelegramForbiddenInvitePeer], hasLink: Bool, premium: Bool) -> LoomLibraries {
        let libraries = make(account: context.account, invitation: .single((peers, hasLink ? "https://t.me/+preview" : nil)), forbidden: forbidden) { _, _ in }
        libraries.implementSource("account.isPremium") { _, _, update in
            update(.bool(premium))
            return {}
        }
        return libraries
    }
    #endif

    private static func make(account: Account, invitation: Signal<([Peer], String?), NoError>, forbidden: [TelegramForbiddenInvitePeer], updateRecipients: @escaping (String?, Set<PeerId>) -> Void) -> LoomLibraries {
        let blocked = Set(forbidden.filter(\.premiumRequiredToContact).map { $0.peer.id })
        let premiumPeers = forbidden.filter(\.canInviteWithPremium).map { $0.peer._asPeer() }
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("invitePrivacy.state") { _, call, update in
            guard let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) else { return {} }
            let images = InvitePrivacyLimitedImages(account: account, premiumPeers: Array(premiumPeers.prefix(3)), fallback: screen.images)
            screen.images = images
            let disposable = (invitation |> deliverOnMainQueue).start(next: { peers, link in
                var seen: Set<PeerId> = []
                let uniquePeers = peers.filter { seen.insert($0.id).inserted }
                images.rowAvatars.update(uniquePeers)
                updateRecipients(link, Set(uniquePeers.map(\.id)).subtracting(blocked))
                update(record(peers: peers, link: link, forbidden: forbidden, blocked: blocked))
            })
            return { disposable.dispose() }
        }
        return libraries
    }

    private static func record(peers: [Peer], link: String?, forbidden: [TelegramForbiddenInvitePeer], blocked: Set<PeerId>) -> Value {
        .record([
            "ready": .bool(true),
            "hasLink": .bool(link != nil),
            "peers": .list(peers.map { peer in
                .record([
                    "id": .string(String(peer.id.toInt64())),
                    "title": .string(peer.displayTitle),
                    "name": .string(peer.compactDisplayTitle),
                    "avatar": .string(LoomPeerAvatars.name(peer.id)),
                    "premiumRequiredToContact": .bool(blocked.contains(peer.id)),
                ])
            }),
            "forbidden": .list(forbidden.map { value in
                .record([
                    "name": .string(value.peer._asPeer().compactDisplayTitle),
                    "canInviteWithPremium": .bool(value.canInviteWithPremium),
                ])
            }),
        ])
    }
}

private final class InvitePrivacyLimitedImages: LoomImageSource {
    static let prefix = "invitePrivacyPremium:"
    let rowAvatars: LoomPeerAvatars
    private let account: Account
    private let premiumPeers: [Peer]

    init(account: Account, premiumPeers: [Peer], fallback: LoomImageSource?) {
        self.account = account
        self.premiumPeers = premiumPeers
        self.rowAvatars = LoomPeerAvatars(account: account, fallback: (fallback as? InvitePrivacyLimitedImages)?.rowAvatars ?? fallback)
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || rowAvatars.handles(name)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix(Self.prefix) && rowAvatars.appliesTransforms(name)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(Self.prefix) {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return rowAvatars.loadImage(name, size: size, scale: scale, options: options, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return rowAvatars.loadImage(name, size: size, scale: scale, update: update) }
        guard let index = Int(name.dropFirst(Self.prefix.count)), premiumPeers.indices.contains(index) else { return nil }
        let peer = premiumPeers[index]
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, peer.namePeerColor, TelegramUtilsHooks.shared.peerLetters(peer), nil, nil)
        let disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: .avatar(size.height / 3 + 3), genCap: true, synchronousLoad: false)
            |> deliverOnImageDisplayQueue).start(next: { image, animated in
                let avatar = index == 0 ? image : image.flatMap { Self.clippedAvatar($0, size: size, scale: scale) }
                update(avatar, animated)
            })
        return LoomImageRequest { disposable.dispose() }
    }

    private static func clippedAvatar(_ image: CGImage, size: CGSize, scale: CGFloat) -> CGImage? {
        let bounds = CGRect(origin: .zero, size: size)
        return generateImage(size, scale: scale, rotatedContext: { _, context in
            context.clear(bounds)
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: bounds)
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.clear.cgColor)
            context.fillEllipse(in: bounds.insetBy(dx: -7.5, dy: -7.5).offsetBy(dx: 15 - size.width, dy: 0))
        })
    }
}
