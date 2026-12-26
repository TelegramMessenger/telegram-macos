import ContextTestSupport
import Foundation
import PlatformServices
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia

final class FeatureTestSharedContext: TestSharedContext, SharedAudioPlayer {
    var audio: APController?, endedAudio = 0
    var inlineAudioController: Signal<APController?, NoError> { .single(audio) }
    func getAudioPlayer() -> APController? { audio }
    func show(_ controller: APController, attachVisible: ((APController) -> Void)?) { audio = controller }
    func endInlinePlayer(animated: Bool) { endedAudio += 1 }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?
}

final class FeatureTestAccountContext: TestAccountContext {
    var offline: Account!
    var account: Account { offline }
    lazy var engine = TelegramEngine(account: account)
    lazy var starsContext = engine.payments.peerStarsContext()
    var premium = false
    let sharedContext = FeatureTestSharedContext()
    let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true)
    let globalPeerHandler = Promise<ChatLocation?>(nil)
    let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    lazy var hostWindow: PlatformWindow = FeatureTestWindow(CGSize(width: 400, height: 300))
    var peerId: PeerId { testPeerId(Namespaces.Peer.CloudUser, 1) }
    var isPremium: Bool { premium }
    var isInGlobalSearch = false
    var contentConfig: ContentSettingsConfiguration = .default
    var globalLocationId: ChatLocation?
}
