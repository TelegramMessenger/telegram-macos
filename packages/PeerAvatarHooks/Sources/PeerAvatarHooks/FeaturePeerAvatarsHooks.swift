import Cocoa
import LoomUI
import Postbox
import TelegramCore
import TGUIKit

public protocol FeaturePeerAvatarSource: LoomImageSource {
    var loadsPlaceholdersSynchronously: Bool { get set }
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: CGColor) -> LoomInlineMedia?)? { get set }
    func peer(_ peerId: PeerId) -> Peer?
    func update(_ peers: [Peer])
    func replacePeerList(_ peers: [Peer])
}

public extension FeaturePeerAvatarSource {
    func replacePeers<S: Sequence>(_ peers: S) where S.Element == Peer {
        replacePeerList(Array(peers))
    }
}

public enum FeaturePeerAvatars {
    private static let prefix = "peer:"
    private static let paidPrefix = "peerBadge:paid:"
    private static let lookPrefix = "peerLook:"
    private static let stackPrefix = "peerStack:"
    private static let contentPrefix = "peerContent:"

    public static var makeProvider: ((_ account: Account, _ fallback: LoomImageSource?, _ roundsForumAvatars: Bool, _ placeholderFont: @escaping (CGSize) -> NSFont) -> any FeaturePeerAvatarSource)?
    public static var peerDisplayTitleProvider: ((Peer) -> String)?

    public static func peerDisplayTitle(_ peer: Peer) -> String {
        if let peerDisplayTitleProvider {
            return peerDisplayTitleProvider(peer)
        }
        return peer.debugDisplayTitle
    }

    public static func make(
        account: Account,
        fallback: LoomImageSource? = nil,
        roundsForumAvatars: Bool = false,
        placeholderFont: @escaping (CGSize) -> NSFont = { _ in .avatar(.text) }
    ) -> any FeaturePeerAvatarSource {
        if let makeProvider {
            return makeProvider(account, fallback, roundsForumAvatars, placeholderFont)
        }
        return FallbackPeerAvatarSource(fallback: fallback)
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

    fileprivate static func owns(_ name: String) -> Bool {
        name.hasPrefix(prefix) || name.hasPrefix(paidPrefix) || name.hasPrefix(lookPrefix) || name.hasPrefix(stackPrefix) || name.hasPrefix(contentPrefix)
    }
}

private final class FallbackPeerAvatarSource: FeaturePeerAvatarSource {
    private let fallback: LoomImageSource?
    private var peers: [PeerId: Peer] = [:]
    var loadsPlaceholdersSynchronously = false
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: CGColor) -> LoomInlineMedia?)?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    func peer(_ peerId: PeerId) -> Peer? {
        peers[peerId]
    }

    func update(_ peers: [Peer]) {
        for peer in peers {
            self.peers[peer.id] = peer
        }
    }

    func replacePeerList(_ peers: [Peer]) {
        self.peers = Dictionary(peers.lazy.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
    }

    func handles(_ name: String) -> Bool {
        FeaturePeerAvatars.owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !FeaturePeerAvatars.owns(name) && fallback?.appliesTransforms(name) == true
    }

    func drawsRowThumbInWindowSpace(_ name: String) -> Bool {
        !FeaturePeerAvatars.owns(name) && fallback?.drawsRowThumbInWindowSpace(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if FeaturePeerAvatars.owns(name) { return nil }
        return fallback?.imageSize(name, scale: scale)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        inlineEmoji?(id, size, tint) ?? fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !FeaturePeerAvatars.owns(name), let fallback else {
            return loadImage(name, size: size, scale: scale, update: update)
        }
        return fallback.appliesTransforms(name)
            ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update)
            : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard !FeaturePeerAvatars.owns(name) else { return nil }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }
}
