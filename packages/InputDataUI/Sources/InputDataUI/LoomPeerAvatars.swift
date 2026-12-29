import Foundation
import LoomCore; import LoomUI
import SwiftSignalKit
import TelegramCore
import TelegramUtils

public protocol LoomPeerAvatarSource: LoomImageSource {
    var loadsPlaceholdersSynchronously: Bool { get set }
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: LoomColor) -> LoomInlineMedia?)? { get set }
    func peer(_ peerId: EnginePeer.Id) -> EngineRawPeer?
    func update(_ peers: [EngineRawPeer])
    func replacePeers(_ peers: [EngineRawPeer])
    func updateAccount(_ account: Account, peer: EngineRawPeer)
}

public extension LoomPeerAvatarSource {
    func update(_ peers: [EnginePeer]) { update(peers.map { $0._asPeer() }) }
    func replacePeers<S: Sequence>(_ peers: S) where S.Element == EngineRawPeer { replacePeers(Array(peers)) }
}

public enum LoomPeerAvatars {
    public static var makeProvider: ((Account, LoomImageSource?, Bool, @escaping (CGSize) -> LoomFont) -> any LoomPeerAvatarSource)?
    public static var savedLookNameProvider: ((EnginePeer.Id, EnginePeer.Id) -> String)?
    public static func make(account: Account, fallback: LoomImageSource? = nil, roundsForumAvatars: Bool = false, placeholderFont: @escaping (CGSize) -> LoomFont = { _ in .avatar(.text) }) -> any LoomPeerAvatarSource {
        makeProvider?(account, fallback, roundsForumAvatars, placeholderFont) ?? FallbackPeerAvatars(fallback: fallback)
    }
    public static func name(_ peerId: EnginePeer.Id) -> String { "peer:\(peerId.toInt64())" }
    public static func savedLookName(_ peerId: EnginePeer.Id, accountPeerId: EnginePeer.Id) -> String { savedLookNameProvider?(peerId, accountPeerId) ?? name(peerId) }
    public static func inline(account: Account, peer: EngineRawPeer, side: CGFloat) -> LoomInlineMedia? { InlinePeerAvatar(account: account, peer: peer, side: side) }
}

private final class InlinePeerAvatar: LoomHostedArtwork {
    private final class Box: SimpleLayer {
        let avatar = SimpleLayer()
        var side: CGFloat = 0
        override func layoutSublayers() { avatar.frame = CGRect(x: 0, y: contentsAreFlipped() ? 3 : bounds.height - 3 - side, width: side, height: side) }
    }
    private let disposable: Disposable
    init(account: Account, peer: EngineRawPeer, side: CGFloat) {
        let box = Box(), avatar = box.avatar
        box.side = side; box.addSublayer(avatar)
        let photo: PeerPhoto = .peer(peer, peer.smallProfileImage, nil, peerDisplayLetters(peer), nil, nil)
        disposable = (peerAvatarImage(account: account, photo: photo, displayDimensions: CGSize(width: side, height: side), scale: System.backingScale, font: .avatar(side / 3 + 3)) |> deliverOnMainQueue).start(next: { image, _ in avatar.contents = image })
        super.init(box, playsMedia: false)
    }
    deinit { disposable.dispose() }
}

private final class FallbackPeerAvatars: LoomPeerAvatarSource, LoomLayeredImageSource {
    let fallback: LoomImageSource?
    var loadsPlaceholdersSynchronously = false
    var inlineEmoji: ((_ id: String, _ size: CGSize, _ tint: LoomColor) -> LoomInlineMedia?)?
    init(fallback: LoomImageSource?) { self.fallback = fallback }
    func peer(_ peerId: EnginePeer.Id) -> EngineRawPeer? { nil }
    func update(_ peers: [EngineRawPeer]) {}
    func replacePeers(_ peers: [EngineRawPeer]) {}
    func updateAccount(_ account: Account, peer: EngineRawPeer) {}
    func owns(_ name: String) -> Bool { name.hasPrefix("peer:") || name.hasPrefix("peerLook:") }
    func ownSize(_ name: String, scale: CGFloat) -> CGSize? { nil }
    func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? { inlineEmoji?(id, size, tint) ?? fallback?.inlineMedia(id, size: size, tint: tint) }
}
