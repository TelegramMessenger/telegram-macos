import Foundation
import LoomCore; import LoomUI
import Postbox
import TelegramCore

public protocol LoomPeerAvatarSource: LoomImageSource {
    var loadsPlaceholdersSynchronously: Bool { get set }
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: LoomColor) -> LoomInlineMedia?)? { get set }
    func peer(_ peerId: PeerId) -> Peer?
    func update(_ peers: [Peer])
    func replacePeers(_ peers: [Peer])
    func updateAccount(_ account: Account, peer: Peer)
}

public extension LoomPeerAvatarSource {
    func replacePeers<S: Sequence>(_ peers: S) where S.Element == Peer { replacePeers(Array(peers)) }
}

public enum LoomPeerAvatars {
    public static var makeProvider: ((Account, LoomImageSource?, Bool, @escaping (CGSize) -> LoomFont) -> any LoomPeerAvatarSource)?
    public static var savedLookNameProvider: ((PeerId, PeerId) -> String)?
    public static var inlineAvatarProvider: ((Account, Peer, CGFloat) -> LoomInlineMedia)?
    public static func make(account: Account, fallback: LoomImageSource? = nil, roundsForumAvatars: Bool = false, placeholderFont: @escaping (CGSize) -> LoomFont = { _ in .avatar(.text) }) -> any LoomPeerAvatarSource {
        makeProvider?(account, fallback, roundsForumAvatars, placeholderFont) ?? FallbackPeerAvatars(fallback: fallback)
    }
    public static func name(_ peerId: PeerId) -> String { "peer:\(peerId.toInt64())" }
    public static func savedLookName(_ peerId: PeerId, accountPeerId: PeerId) -> String { savedLookNameProvider?(peerId, accountPeerId) ?? name(peerId) }
    public static func inline(account: Account, peer: Peer, side: CGFloat) -> LoomInlineMedia? { inlineAvatarProvider?(account, peer, side) }
}

private final class FallbackPeerAvatars: LoomPeerAvatarSource {
    private let fallback: LoomImageSource?
    var loadsPlaceholdersSynchronously = false
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: LoomColor) -> LoomInlineMedia?)?
    init(fallback: LoomImageSource?) { self.fallback = fallback }
    func peer(_ peerId: PeerId) -> Peer? { nil }
    func update(_ peers: [Peer]) {}
    func replacePeers(_ peers: [Peer]) {}
    func updateAccount(_ account: Account, peer: Peer) {}
    private func owns(_ name: String) -> Bool { name.hasPrefix("peer:") || name.hasPrefix("peerLook:") }
    private func target(_ name: String) -> LoomImageSource? { owns(name) ? nil : fallback }
    func handles(_ name: String) -> Bool { owns(name) || fallback?.handles(name) == true }
    func appliesTransforms(_ name: String) -> Bool { target(name)?.appliesTransforms(name) == true }
    func drawsRowThumbInWindowSpace(_ name: String) -> Bool { target(name)?.drawsRowThumbInWindowSpace(name) == true }
    func imageSize(_ name: String, scale: CGFloat) -> CGSize? { target(name)?.imageSize(name, scale: scale) }
    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { inlineEmoji?(id, size, tint) ?? fallback?.inlineMedia(id, size: size, tint: tint) }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let fb = target(name) else { return nil }
        return fb.appliesTransforms(name) ? fb.loadImage(name, size: size, scale: scale, options: options, update: update) : fb.loadImage(name, size: size, scale: scale, update: update)
    }
    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? { target(name)?.loadImage(name, size: size, scale: scale, update: update) }
}
