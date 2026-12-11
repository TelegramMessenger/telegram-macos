import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import LoomUI

public final class LoomPeerAvatars: LoomImageSource, LoomPeerLookup {
    private final class Load {
        let peerId: PeerId
        let size: CGSize
        let scale: CGFloat
        let font: NSFont?
        let update: (CGImage?, Bool) -> Void
        let disposable = MetaDisposable()

        init(peerId: PeerId, size: CGSize, scale: CGFloat, font: NSFont?, update: @escaping (CGImage?, Bool) -> Void) {
            self.peerId = peerId
            self.size = size
            self.scale = scale
            self.font = font
            self.update = update
        }

        deinit {
            disposable.dispose()
        }
    }

    private static let prefix = "peer:"
    private static let paidPrefix = "peerBadge:paid:"
    private static let lookPrefix = "peerLook:"
    private static let stackPrefix = "peerStack:"
    private static let contentPrefix = "peerContent:"
    private let account: Account
    private let fallback: LoomImageSource?
    private let roundsForumAvatars: Bool
    private let placeholderFont: (CGSize) -> NSFont
    public var loadsPlaceholdersSynchronously = false
    private var peers: [PeerId: Peer] = [:]
    private var loads: [PeerId: [ObjectIdentifier: Load]] = [:]

    public convenience init(account: Account, fallback: LoomImageSource? = nil) {
        self.init(account: account, fallback: fallback, placeholderFont: { _ in .avatar(.text) })
    }

    public init(account: Account, fallback: LoomImageSource?, roundsForumAvatars: Bool = false, placeholderFont: @escaping (CGSize) -> NSFont) {
        self.account = account
        self.fallback = fallback
        self.roundsForumAvatars = roundsForumAvatars
        self.placeholderFont = placeholderFont
    }

    public static func name(_ peerId: PeerId) -> String {
        prefix + String(peerId.toInt64())
    }

    public static func stackName(_ peerId: PeerId, cut inset: Int) -> String {
        stackPrefix + "\(inset):" + String(peerId.toInt64())
    }

    public static func contentName(_ peerId: PeerId, size: Int, inset: Int, clipped: Bool) -> String {
        contentPrefix + "\(size):\(inset):\(clipped ? 1 : 0):" + String(peerId.toInt64())
    }

    private static func owns(_ name: String) -> Bool {
        name.hasPrefix(prefix) || name.hasPrefix(paidPrefix) || name.hasPrefix(lookPrefix) || name.hasPrefix(stackPrefix) || name.hasPrefix(contentPrefix)
    }

    private static func stackImage(_ image: CGImage, size: CGSize, scale: CGFloat, inset: CGFloat) -> CGImage? {
        generateImage(size, scale: scale, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.draw(image, in: CGRect(origin: CGPoint(), size: size))
            context.translateBy(x: size.width / 2.0, y: size.height / 2.0)
            context.scaleBy(x: 1.0, y: -1.0)
            context.translateBy(x: -size.width / 2.0, y: -size.height / 2.0)
            context.setBlendMode(.copy)
            context.setFillColor(NSColor.clear.cgColor)
            context.fillEllipse(in: CGRect(origin: CGPoint(), size: size).insetBy(dx: -(inset / 2), dy: -(inset / 2)).offsetBy(dx: -(size.width - inset), dy: 0.0))
        })
    }

    public static func savedLookName(_ peerId: PeerId, accountPeerId: PeerId) -> String {
        if peerId.isAnonymousSavedMessages { return lookPrefix + "anonymous" }
        if peerId == accountPeerId { return lookPrefix + "saved" }
        if peerId == repliesPeerId { return lookPrefix + "replies" }
        return name(peerId)
    }

    private static func lookImage(_ look: Substring, size: CGSize) -> Signal<(CGImage?, Bool), NoError>? {
        let icon: CGImage
        let inset: CGFloat
        switch look {
        case "anonymous": icon = theme.icons.chat_hidden_author; inset = 5
        case "saved": icon = theme.icons.searchSaved; inset = 15
        case "replies": icon = theme.icons.chat_replies_avatar; inset = 17
        default: return nil
        }
        let type: EmptyAvatartType = .icon(colors: theme.colors.peerColors(5), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(size.width - inset, size.height - inset)), cornerRadius: nil)
        return generateEmptyPhoto(size, type: type, bubble: false) |> map { ($0, false) }
    }

    public static func paidBadge(_ text: String) -> (name: String, width: Int) {
        (paidPrefix + text, Int(paidBadgeImage(text).backingSize.width))
    }

    private static func paidBadgeImage(_ text: String) -> CGImage {
        generalSendPaidMessage(bgColor: theme.colors.accent, outerColor: theme.colors.background, imageColor: theme.colors.underSelectedColor, count: .initialize(string: text, color: theme.colors.underSelectedColor, font: .avatar(.small)))
    }

    public func peer(_ peerId: PeerId) -> Peer? {
        peers[peerId]
    }

    public func update(_ peers: [Peer]) {
        for peer in peers {
            let previous = self.peers[peer.id]
            if let previous, previous === peer { continue }
            self.peers[peer.id] = peer
            if let previous = previous, previous.isEqual(peer) { continue }
            if let live = loads[peer.id] {
                for load in live.values { start(load) }
            }
        }
    }

    public func handles(_ name: String) -> Bool {
        LoomPeerAvatars.owns(name) || fallback?.handles(name) == true
    }

    public func replacePeers(_ peers: some Sequence<Peer>) {
        let previous = self.peers
        self.peers = Dictionary(peers.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for (peerId, live) in loads {
            if let peer = self.peers[peerId] {
                if previous[peerId]?.isEqual(peer) == true { continue }
                for load in live.values { start(load) }
            } else {
                for load in live.values { load.disposable.set(nil) }
            }
        }
    }

    public var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: CGColor) -> LoomInlineMedia?)?

    public func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        inlineEmoji?(id, size, tint) ?? fallback?.inlineMedia(id, size: size, tint: tint)
    }

    public func appliesTransforms(_ name: String) -> Bool {
        !LoomPeerAvatars.owns(name) && fallback?.appliesTransforms(name) == true
    }

    public func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !LoomPeerAvatars.owns(name) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    public func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if name.hasPrefix(LoomPeerAvatars.paidPrefix) {
            let image = LoomPeerAvatars.paidBadgeImage(String(name.dropFirst(LoomPeerAvatars.paidPrefix.count)))
            let factor = max(1, scale)
            return CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
        }
        if LoomPeerAvatars.owns(name) { return nil }
        return fallback?.imageSize(name, scale: scale)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !LoomPeerAvatars.owns(name), let fallback = fallback else { return loadImage(name, size: size, scale: scale, update: update) }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    public func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if name.hasPrefix(LoomPeerAvatars.paidPrefix) {
            update(LoomPeerAvatars.paidBadgeImage(String(name.dropFirst(LoomPeerAvatars.paidPrefix.count))), false)
            return nil
        }
        if name.hasPrefix(LoomPeerAvatars.lookPrefix) {
            guard let signal = LoomPeerAvatars.lookImage(name.dropFirst(LoomPeerAvatars.lookPrefix.count), size: size) else { return nil }
            let disposable = (signal |> deliverOnImageDisplayQueue).start(next: { image, animated in update(image, animated) })
            return LoomImageRequest { disposable.dispose() }
        }
        if name.hasPrefix(LoomPeerAvatars.stackPrefix) {
            let parts = name.dropFirst(LoomPeerAvatars.stackPrefix.count).split(separator: ":")
            guard parts.count == 2, let inset = Int(parts[0]), let value = Int64(parts[1]) else { return nil }
            return track(PeerId(value), size: size, scale: scale, update: { image, animated in
                update(image.flatMap { LoomPeerAvatars.stackImage($0, size: size, scale: scale, inset: CGFloat(inset)) }, animated)
            })
        }
        if name.hasPrefix(LoomPeerAvatars.contentPrefix) {
            let parts = name.dropFirst(LoomPeerAvatars.contentPrefix.count).split(separator: ":")
            guard parts.count == 4, let side = Int(parts[0]), side > 0, let inset = Int(parts[1]), let value = Int64(parts[3]) else { return nil }
            let render = CGSize(width: side, height: side)
            let clipped = parts[2] == "1"
            return track(PeerId(value), size: render, scale: scale, font: .avatar(CGFloat(side) / 3 + 3), update: { image, animated in
                update(clipped ? image.flatMap { LoomPeerAvatars.stackImage($0, size: render, scale: scale, inset: CGFloat(inset)) } : image, animated)
            })
        }
        guard name.hasPrefix(LoomPeerAvatars.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        guard let value = Int64(name.dropFirst(LoomPeerAvatars.prefix.count)) else { return nil }
        return track(PeerId(value), size: size, scale: scale, update: update)
    }

    private func track(_ peerId: PeerId, size: CGSize, scale: CGFloat, font: NSFont? = nil, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let load = Load(peerId: peerId, size: size, scale: scale, font: font, update: update)
        let id = ObjectIdentifier(load)
        loads[load.peerId, default: [:]][id] = load
        start(load)
        return LoomImageRequest { [weak self, weak load] in
            guard let load = load else { return }
            load.disposable.dispose()
            self?.loads[load.peerId]?[id] = nil
            if self?.loads[load.peerId]?.isEmpty == true { self?.loads[load.peerId] = nil }
        }
    }

    private func start(_ load: Load) {
        guard let peer = peers[load.peerId] else {
            load.disposable.set(nil)
            load.update(nil, false)
            return
        }
        let update = load.update
        let main = !roundsForumAvatars && peer.isMonoForum ? (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { peers[$0] } : nil
        let font = load.font ?? placeholderFont(load.size)
        if let cached = LoomPeerAvatars.cachedImage(peer, main: main, size: load.size, scale: load.scale, font: font, roundsForumAvatars: roundsForumAvatars) {
            load.disposable.set(nil)
            update(cached, false)
            return
        }
        load.disposable.set((LoomPeerAvatars.signal(peer, main: main, account: account, size: load.size, scale: load.scale, font: font, synchronousPlaceholder: loadsPlaceholdersSynchronously, roundsForumAvatars: roundsForumAvatars) |> deliverOnImageDisplayQueue).start(next: { image, animated in
            update(image, animated)
        }))
    }

    private static func cachedImage(_ peer: Peer, main: Peer?, size: CGSize, scale: CGFloat, font: NSFont, roundsForumAvatars: Bool) -> CGImage? {
        if peer.emptyAvatar != nil {
            return nil
        }
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            return nil
        }
        let isForum = !roundsForumAvatars && (peer.isForumOrMonoForum || peer is TelegramCommunity)
        let look = main ?? peer
        let representation = look.smallProfileImage
        return cachedPeerAvatarImage(peer: peer, representation: representation, displayLetters: TelegramUtilsHooks.shared.peerLetters(look), displayDimensions: size, scale: scale, font: font, disableForum: !isForum)
    }

    private static func signal(_ peer: Peer, main: Peer?, account: Account, size: CGSize, scale: CGFloat, font: NSFont, synchronousPlaceholder: Bool, roundsForumAvatars: Bool) -> Signal<(CGImage?, Bool), NoError> {
        if let emptyAvatar = peer.emptyAvatar {
            return generateEmptyPhoto(size, type: emptyAvatar, bubble: false) |> map { ($0, false) }
        }
        if let user = peer as? TelegramUser, user.firstName == nil && user.lastName == nil {
            let icon = theme.icons.deletedAccount
            let type: EmptyAvatartType = .icon(colors: theme.colors.peerColors(Int(peer.id.id._internalGetInt64Value() % 7)), icon: icon, iconSize: icon.backingSize.aspectFitted(NSMakeSize(min(50, size.width - 20), min(size.height - 20, 50))), cornerRadius: nil)
            return generateEmptyPhoto(size, type: type, bubble: peer.isMonoForum) |> map { ($0, false) }
        }
        let isForum = !roundsForumAvatars && (peer.isForumOrMonoForum || peer is TelegramCommunity)
        let look = main ?? peer
        let representation = look.smallProfileImage
        let photo: PeerPhoto = .peer(peer, representation, look.namePeerColor, TelegramUtilsHooks.shared.peerLetters(look), nil, nil)
        return peerAvatarImage(account: account, photo: photo, displayDimensions: size, scale: scale, font: font, synchronousLoad: synchronousPlaceholder && representation == nil, disableForum: !isForum)
    }
}
