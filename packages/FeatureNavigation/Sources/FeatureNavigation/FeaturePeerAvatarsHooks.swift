import Foundation
import InputDataUI
import LoomCore; import LoomUI
import Postbox
import TelegramCore

public typealias FeaturePeerAvatarSource = LoomPeerAvatarSource

public enum FeaturePeerAvatars {
    public static var peerDisplayTitleProvider: ((Peer) -> String)?
    public static func peerDisplayTitle(_ peer: Peer) -> String { peerDisplayTitleProvider?(peer) ?? peer.debugDisplayTitle }
    public static func make(account: Account, fallback: LoomImageSource? = nil, roundsForumAvatars: Bool = false, placeholderFont: @escaping (CGSize) -> LoomFont = { _ in .avatar(.text) }) -> any FeaturePeerAvatarSource {
        LoomPeerAvatars.make(account: account, fallback: fallback, roundsForumAvatars: roundsForumAvatars, placeholderFont: placeholderFont)
    }
    public static func name(_ peerId: PeerId) -> String { LoomPeerAvatars.name(peerId) }
}
