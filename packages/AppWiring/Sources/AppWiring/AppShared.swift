import ApiCredentials
import CallsUI
import ChatExportUI
import FeatureScreensUI
import GalleryUI
import GroupCallScreenUI
import InAppSettings
import InputDataUI
import LoomApp
import PlatformServices
import PrivateCallScreen
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import WebAppUI

open class AppShared: SharedAccountCore, SharedAudioPlayer {
    public var peerCall: PeerCallScreen?
    public var devicesContext: DevicesContext { devices.modify { $0 ?? DevicesContext(accountManager) }! }

    private let devices = Atomic<DevicesContext?>(value: nil)
    private let session = Atomic<PCallSession?>(value: nil)
    private let groupCall = Atomic<GroupCallContext?>(value: nil)
    private let groupCalls = Promise<GroupCallContext?>(nil)
    private let player = Atomic<InlineAudioPlayer?>(value: nil)
    private let playing = ValuePromise<APController?>(nil)
    private var afterCall: [() -> Void] = []
    private let waitingForMainWindow = MetaDisposable()

    open var openWindows: [any AppAccountContext] { [] }
    let mainWindowOpened = ValuePipe<any AppAccountContext>()
    weak var mainContext: (any AppAccountContext)?
    public private(set) lazy var lock = AppLock(self)
    public var lockState: AppLockState { lock.state }
    public var lockStates: Signal<AppLockState, NoError> { lock.states }

    public override init(accountManager: AccountManager<TelegramAccountManagerTypes>) {
        super.init(accountManager: accountManager)
        _ = accountManager.transaction { transaction in
            Logger.shared.logToFile = (transaction.getSharedData(SharedDataKeys.loggingSettings)?.get(LoggingSettings.self) ?? .defaultSettings).logToFile
            Logger.shared.redactSensitiveData = true
        }.start()
    }

    /// Another account takes the main window's pages away (a new one once it has signed in), so the page on top asks first what leaving it asks: a recording, typed input.
    open override func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {
        if openAccounts.state?.primary?.id != id, asksBeforeLeaving(then: { [weak self] in self?.switchToAccount(id: id, action: action) }) { return }
        super.switchToAccount(id: id, action: action)
    }

    @discardableResult public func inMainWindow(of context: any AccountContextProtocol, _ action: @escaping (any AccountContextProtocol) -> Void) -> Disposable {
        let id = context.account.id, wait = MetaDisposable()
        waitingForMainWindow.set(wait)
        if let mainContext, mainContext.account.id == id { action(mainContext); return wait }
        let open = { [weak self, weak wait] in
            guard let self, let wait else { return }
            wait.set((self.mainWindowOpened.signal() |> filter { $0.account.id == id } |> take(1)).start(next: { action($0) }))
            self.switchToAccount(id: id, action: nil)
        }
        if !asksBeforeLeaving(then: open) { open() }
        return wait
    }

    open override func beginNewAuth(testingEnvironment: Bool) {
        if asksBeforeLeaving(then: { [weak self] in self?.beginNewAuth(testingEnvironment: testingEnvironment) }) { return }
        super.beginNewAuth(testingEnvironment: testingEnvironment)
    }

    private func asksBeforeLeaving(then leave: @escaping () -> Void) -> Bool {
        (mainContext?.bindings.rootNavigation().controller as? LoomScreenController)?.asksBeforeLeaving(then: leave) == true
    }

    open override func baseSettingsChanged() { applyEffects() }
    open override func batteryChanged() { applyEffects() }
    private func applyEffects() { LoomSkinHost.applyWindowEffects(allowGlass: !isLite(.liquidGlass), allowBlur: !isLite(.blur)) }
    public func followSkin() {
        LoomSkinHost.chromeChanged = { [weak self] in
            let wasGlass = System.liquidGlass
            self?.applyEffects()
            if System.liquidGlass != wasGlass { telegramUpdateTheme(theme.new(), animated: false) }
        }
    }

    public var hasActiveCall: Bool { getCrossAccountCallSession() != nil || getCrossAccountGroupCall() != nil }
    public var groupCallContext: Signal<GroupCallContext?, NoError> { groupCalls.get() }
    public var inlineAudioController: Signal<APController?, NoError> { playing.get() }
    public func getCrossAccountCallSession() -> PCallSession? { session.with { $0 } }
    public func getCrossAccountGroupCall() -> GroupCallContext? { groupCall.with { $0 } }
    public var currentGroupCall: (any GroupCallContextProtocol)? { getCrossAccountGroupCall() }
    public var activeWindow: PlatformWindow? { openWindows.first?.window }
    public func accountContext(for id: AccountRecordId) -> (any AccountContextProtocol)? { openWindows.first { $0.account.id == id } }
    public func getCrossInlinePlayer() -> InlineAudioPlayer? { player.with { $0 } }
    public func getAudioPlayer() -> APController? { getCrossInlinePlayer()?.controller }
    private func dropDevicesWithoutCall() {
        guard !hasActiveCall else { return }
        _ = devices.swap(nil)
        let resume = afterCall
        afterCall = []
        resume.forEach { $0() }
    }

    private func quietForCall() {
        if let music = getAudioPlayer(), music.pause() {
            afterCall.append { [weak self, weak music] in if let music, self?.getAudioPlayer() === music { _ = music.play() } }
        }
        afterCall.append(pauseGalleryVideo())
    }

    public func closeCallWindowModals() {
        if let window = peerCall?.window { LoomModals.closeAll(in: window) }
        if let window = getCrossAccountGroupCall()?.window.window { LoomModals.closeAll(in: window) }
    }

    public func dropCrossCall() {
        _ = groupCall.swap(nil)
        _ = session.swap(nil)
        dropDevicesWithoutCall()
    }

    public func removeCall(_ call: PCallSession) { _ = session.modify { callSlot($0, removing: call) }; dropDevicesWithoutCall() }

    open func showCall(with call: PCallSession) {
        _ = session.swap(call)
        quietForCall()
        openWindows.forEach { showNavigationCall(call, in: $0) }
    }

    public func showGroupCall(with call: GroupCallContext) {
        openWindows.forEach { showNavigationCall(call, in: $0) }
        _ = groupCall.swap(call)
        quietForCall()
    }

    public func showRunning(in context: any AppAccountContext) {
        for call in [getCrossAccountCallSession(), getCrossAccountGroupCall()] as [Any?] { if let call { showNavigationCall(call, in: context) } }
        getCrossInlinePlayer()?.show(in: context.bindings.rootNavigation())
        showExportBanner(in: context)
    }

    public func asksBeforeStoppingExport(in window: PlatformWindow, then leave: @escaping () -> Void) -> Bool { ChatExportUI.asksBeforeStoppingExport(in: window, then: leave) }

    public func joinConference(_ context: any AccountContextProtocol, _ info: GroupCallInfo, _ reference: InternalGroupCallReference) -> Signal<any GroupCallContextProtocol, NoError> {
        requestOrJoinConferenceCall(context: context, initialInfo: info, reference: reference) |> map { $0 }
    }

    open override func accountClosed(_ id: AccountRecordId) {
        defer { DesktopSettingsBackend.removeAccount(id.int64) }
        BrowserStateContext.cleanup(id)
        if let views = Platform.current.webViews {
            AccountPreferences(id.int64).clearWebProfile(lastAccount: openAccounts.state?.accounts.isEmpty == true) { store, finish in
                if store != .shared || ApiEnvironment.isolatedTestProfile == nil { views.removeData(from: store, completion: finish) }
            }
        }
        closePipVideo(accountId: id)
        if viewer?.accountId == id { closeGalleryViewer(false) }
        if let call = getCrossAccountCallSession(), call.account.id == id {
            call.setToRemovableState()
            call.hangUpCurrentCall()
        }
        if getCrossAccountGroupCall()?.call.account.id == id { _ = endGroupCall(terminate: false).start() }
        if getAudioPlayer()?.account.id == id { endInlinePlayer(animated: false) }
    }

    public func updateCurrentGroupCallValue(_ value: GroupCallContext?) { groupCalls.set(.single(groupCall.modify { _ in value })); dropDevicesWithoutCall() }

    public func endCurrentCall() -> Signal<Bool, NoError> {
        if let call = getCrossAccountGroupCall() { return call.leaveSignal() |> filter { $0 } }
        guard let call = session.swap(nil) else { return .single(true) }
        return call.hangUpCurrentCall() |> filter { $0 } |> take(1)
    }

    public func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> {
        guard let value = groupCall.swap(nil) else { return .single(true) }
        return value.call.leave(terminateIfPossible: terminate) |> filter { $0 } |> take(1)
    }

    public func show(_ controller: APController, attachVisible: ((APController) -> Void)?) {
        let object = InlineAudioPlayer(controller: controller, context: controller.context, attachVisible: attachVisible)
        openWindows.forEach { object.show(in: $0.bindings.rootNavigation()) }
        let previous = player.swap(object)
        playing.set(controller)
        previous?.controller.stop()
    }

    public func endInlinePlayer(animated: Bool) {
        let value = player.swap(nil)
        playing.set(nil)
        value?.controller.stop()
        openWindows.forEach { $0.bindings.rootNavigation().hideHeader(.audio, animated: animated) }
    }
}

private func showNavigationCall(_ call: Any, in context: any AppAccountContext) {
    let binding: CallNavigationLoomContent.Binding
    if let group = call as? GroupCallContext {
        binding = .init(facts: group.call.barFacts, audioLevel: group.call.barLevel(isVisible: group.window.window.unoccluded), canBeRemoved: group.call.canBeRemoved, isFlat: group.call.sharedContext.isLite(.blur),
                        open: { [weak group] in group?.present() }, mute: { [weak group] in group?.call.toggleIsMuted() }, leave: { [weak group] in group?.leave() })
    } else if let session = call as? PCallSession {
        binding = CallNavigationLoomContent.binding(for: session)
    } else { return }
    CallNavigationLoomContent.show(in: context.bindings.rootNavigation(), environment: context.loomUI, session: call, binding: binding)
}
