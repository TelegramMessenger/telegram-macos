import FeatureNavigation
import Foundation
import InputDataUI
import LoomApp
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramTheme

public extension AppAction {
    static var groupCallIsExternalChatOpen: AppAction<Void, Bool> { .init("groupCall.isExternalChatOpen") }
}

public protocol CallScreenHost: CallHost {
    var peerCall: PeerCallScreen? { get set }
    var groupCallContext: Signal<GroupCallContext?, NoError> { get }
    func getCrossAccountGroupCall() -> GroupCallContext?
    func showGroupCall(with call: GroupCallContext)
    func updateCurrentGroupCallValue(_ value: GroupCallContext?)
}

public enum CallsUIHooks {
    public static var forceUpdateStatusBarIconByDockTile: (any SharedAccountContextProtocol) -> Void = { _ in }
    public static var onGroupCallChanged: (GroupCallContext?) -> Void = { _ in }
    public static var groupCallContext: (any SharedAccountContextProtocol) -> Signal<GroupCallContext?, NoError> = { ($0 as? any CallScreenHost)?.groupCallContext ?? .single(nil) }
    public static var currentCall: (any SharedAccountContextProtocol) -> CallSessionInternalId? = { $0.callHost.currentGroupCall?.call.internalId ?? $0.callHost.getCrossAccountCallSession()?.internalId }
    public static var makeNewVoiceChatConfirmation: (any AccountContextProtocol, EnginePeer.Id?) -> Signal<Bool, NoError> = {
        makeNewCallConfirmation(accountContext: $0, newPeerId: $1, newCallType: .voiceChat)
    }
    public static var selectGroupCallJoiner: (any AccountContextProtocol, EnginePeer.Id, @escaping (EnginePeer.Id, Date?, Bool) -> Void, Bool) -> Void = { _, _, _, _ in }
}

public func callActionBlockedByPasscodeLock(_ lock: AppLockState, _ window: PlatformWindow?) -> Bool {
    guard lock.isPasscodeLocked else { return false }
    if let window { CallNotices.show("passcodeLocked", for: window) }
    return true
}

public func showCallNotice(_ event: String, _ arguments: [String], for window: PlatformWindow, onResult: @escaping (String?) -> Void) {
    var answer: String?
    CallNotices.show(event, arguments.map(Value.string), for: window, onResult: { answer = $0.asString }, onClose: { onResult(answer) })
}

enum CallNotices {
    static func show(_ event: String, _ arguments: [Value] = [], id: String = "calls.notices", environment: LoomUIEnvironment? = InputDataUIHooks.loomEnvironment(theme), libraries: LoomLibraries? = nil, for window: PlatformWindow, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        guard let environment, LoomScreens.notice(.bundled(id: id, bundle: .module), environment: environment, account: nil, event: event, arguments: arguments, libraries: libraries, for: window, onResult: onResult, onClose: onClose) else {
            onClose?()
            return
        }
    }
}
