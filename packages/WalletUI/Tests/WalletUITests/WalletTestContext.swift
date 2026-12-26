import ContextTestSupport
import InputDataUI
import LoomTelegram
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

final class WalletTestSharedContext: TestSharedContext {
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?
}

final class WalletTestContext: TestAccountContext, LoomUIContextProviding {
    let account: Account, engine: TelegramEngine, testWindow = WalletTestSurface.window()
    private(set) lazy var loomUI: LoomUIEnvironment = {
        let libraries = LoomTelegramLibraries.registry(), window = testWindow
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in window }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        return LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            return context
        }
    }()
    init(_ account: Account) { (self.account, engine) = (account, TelegramEngine(account: account)) }
    let sharedContext = WalletTestSharedContext()
    let cancelGlobalSearch = ValuePromise<Bool>(false, ignoreRepeated: true)
    let globalPeerHandler = Promise<ChatLocation?>(nil)
    let globalForumId = ValuePromise<PeerId?>(nil, ignoreRepeated: true)
    var hostWindow: PlatformWindow { testWindow }
    var peerId: PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)) }
    var isInGlobalSearch = false
    var appConfiguration: AppConfiguration = .defaultValue
    var contentConfig: ContentSettingsConfiguration = .default
    var globalLocationId: ChatLocation?
}
