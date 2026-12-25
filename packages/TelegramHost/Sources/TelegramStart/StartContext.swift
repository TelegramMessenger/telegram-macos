import BuildConfig
import InputDataUI
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramHelpers
import TelegramMediaImages
import TelegramUtils

final class StartShared: SharedAccountCore, SharedAccountContextProtocol {
    let appEncryptionValue: AppEncryptionParameters
    let hasActiveCall = false
    private let lock: PlatformFileLock
    private let listener: AnyObject?
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?

    init(accountManager: AccountManager<TelegramAccountManagerTypes>, key: AppEncryptionParameters, lock: PlatformFileLock, listener: AnyObject?) {
        (appEncryptionValue, self.lock, self.listener) = (key, lock, listener)
        super.init(accountManager: accountManager)
    }

    func endCurrentCall() -> Signal<Bool, NoError> { .single(true) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(true) }
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
    override func baseSettingsChanged() { applyEffects() }
    override func batteryChanged() { applyEffects() }

    private func applyEffects() { LoomSkinHost.applyWindowEffects(allowGlass: !isLite(.liquidGlass), allowBlur: !isLite(.blur)) }
}

extension PeerChannelMemberCategoriesContextsManager: @retroactive LoomMemberRequests {}

final class StartContext: AccountContextCore<StartShared>, AccountContextProtocol, LoomBackendContext, LoomUIContextProviding {
    let loomUI: LoomUIEnvironment
    private(set) lazy var loomImages: LoomImageSource? = LoomMessageImages.pipeline(account: account, emoji: { _ in .single(nil) })
    let debug = false
    var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    private(set) lazy var inAppPurchaseManager: any InAppPurchaseManagerProtocol = InAppPurchaseManager(engine: engine)
    private(set) lazy var data: LoomAppDataAccountBackend = {
        var hooks = LoomAppDataAccountHooks(visibility: .single(LoomTelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) { _ in true }))
        hooks.context = self
        return LoomAppDataAccountBackend(engine: engine, hooks: hooks)
    }()

    init(_ account: Account, shared: StartShared, window: PlatformWindow, environment: LoomUIEnvironment) {
        loomUI = environment
        repliesPeerId = account.testingEnvironment ? test_repliesPeerId : prod_repliesPeerId
        super.init(engine: TelegramEngine(account: account), sharedContext: shared, window: window)
        observePremiumProducts(.single([]))
    }

    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
}
