import ContextTestSupport
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class GalleryTestContext: TestAccountContext, TestSharedContext {
    var sharedContext: GalleryTestContext { self }
    var peerId: PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)) }
    var contentConfig: ContentSettingsConfiguration = .default
    let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true)
    var premiumLimits: PremiumLimitConfig { fatalError() }
    let globalPeerHandler = Promise<ChatLocation?>(nil)
    let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var isInGlobalSearch = false
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?
}
