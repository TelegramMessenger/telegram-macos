import SwiftSignalKit
import TelegramCore
import Postbox
import LoomCore
import Foundation; import LoomUI; import PlatformServices
import TelegramCallsCore
import TelegramUtils
import TelegramContext
import AppAnalytics

public enum PCallResult { case success(PCallSession), fail, samePeer(PCallSession) }

public func phoneCall(context: any AccountContextProtocol, peerId: PeerId, ignoreSame: Bool = false, isVideo: Bool = false) -> Signal<PCallResult, NoError> {
    phoneCall(account: context.account, sharedContext: context.sharedContext, window: context.window, peerId: peerId, ignoreSame: ignoreSame, isVideo: isVideo)
}

func phoneCall(account: Account, sharedContext: any SharedAccountContextProtocol, window: PlatformWindow?, peerId: PeerId, ignoreSame: Bool = false, isVideo: Bool = false) -> Signal<PCallResult, NoError> {
    let alertWindow = window ?? CallsCoreHooks.shared.activeWindow()
    let permissions: Signal<(Bool, Bool?), NoError> = combineLatest(queue: .mainQueue(), requestMicrophonePermission(), isVideo ? (requestCameraPermission() |> map(Optional.init)) : .single(nil))
    let isVideoPossible = account.postbox.transaction { transaction -> Bool in
        let appConfig = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self) ?? AppConfiguration.defaultValue
        return (VideoCallsConfiguration(appConfiguration: appConfig).videoCallsSupport == .full || isVideo) && ((transaction.getPeerCachedData(peerId: peerId) as? CachedUserData)?.videoCallsAvailable ?? true)
    }
    return combineLatest(queue: .mainQueue(), permissions, isVideoPossible, sharedContext.activeAccounts |> take(1)) |> mapToSignal { permissions, isVideoPossible, activeAccounts -> Signal<PCallResult, NoError> in
        if activeAccounts.accounts.contains(where: { $0.1.peerId == peerId }) {
            if let alertWindow { CallNotices.show("sameDevice", for: alertWindow) }
            return .complete()
        }
        guard permissions.0 else {
            if let alertWindow { CallNotices.show("microphoneDenied", for: alertWindow, onResult: { if $0 == .string("settings") { Platform.current.workspace.openSettings(.microphone) } }) }
            return .complete()
        }
        return getPrivateCallSessionData(account, accountManager: sharedContext.accountManager, peerId: peerId)
            |> deliverOnMainQueue
            |> mapToSignal { data -> Signal<PCallResult, NoError> in
                let hooks = PhoneCallUIHooks.shared
                let (currentCall, currentGroupCall) = (hooks.getCrossAccountCallSession(sharedContext), hooks.getCrossAccountGroupCall(sharedContext))
                let isRecall = ignoreSame && currentGroupCall == nil && currentCall?.peerId == peerId && currentCall?.account.id == account.id
                let canClaimCallSlot = { !sharedContext.hasActiveCall || (isRecall && hooks.getCrossAccountCallSession(sharedContext) === currentCall && hooks.getCrossAccountGroupCall(sharedContext) == nil) }
                return makeNewCallConfirmation(sharedContext: sharedContext, account: account, window: alertWindow, newPeerId: peerId, newCallType: .call, ignoreSame: isRecall)
                    |> filter { $0 }
                    |> mapToSignal { _ -> Signal<Bool, NoError> in
                        if canClaimCallSlot() { return .single(true) }
                        guard hooks.getCrossAccountCallSession(sharedContext) === currentCall, hooks.getCrossAccountGroupCall(sharedContext) === currentGroupCall else { return .complete() }
                        return sharedContext.endCurrentCall()
                    }
                    |> filter { $0 } |> take(1) |> deliverOnMainQueue
                    |> mapToSignal { _ -> Signal<PCallResult, NoError> in
                        guard canClaimCallSlot() else { return .single(.fail) }
                        let (id, requestResolved) = (CallSessionInternalId(), Atomic(value: false))
                        let dropRequest = { account.callSessionManager.drop(internalId: id, reason: .disconnect, debugLog: .single(nil)) }
                        return account.callSessionManager.request(peerId: peerId, isVideo: isVideo, enableVideo: isVideoPossible, internalId: id)
                            |> deliverOnMainQueue
                            |> map { id -> PCallResult in
                                guard !requestResolved.swap(true) else { return .fail }
                                guard canClaimCallSlot() else { dropRequest(); return .fail }
                                Analytics.shared.send(AnalyticsEvents.callStart(video: isVideo))
                                return .success(PCallSession(sharedContext: sharedContext, account: account, isOutgoing: true, incomingConferenceSource: nil, incomingParticipants: [], peerId: peerId, id: id, initialState: nil, startWithVideo: isVideo, isVideoPossible: isVideoPossible, data: data))
                            }
                            |> afterDisposed { if !requestResolved.swap(true) { dropRequest() } }
                    }
            }
    }
}

public enum CallConfirmationType: String { case call, voiceChat }

public func makeNewCallConfirmation(accountContext: any AccountContextProtocol, newPeerId: PeerId?, newCallType: CallConfirmationType, ignoreSame: Bool = false) -> Signal<Bool, NoError> {
    makeNewCallConfirmation(sharedContext: accountContext.sharedContext, account: accountContext.account, window: accountContext.window, newPeerId: newPeerId, newCallType: newCallType, ignoreSame: ignoreSame)
}

func makeNewCallConfirmation(sharedContext: any SharedAccountContextProtocol, account: Account, window: PlatformWindow?, newPeerId: PeerId?, newCallType: CallConfirmationType, ignoreSame: Bool = false) -> Signal<Bool, NoError> {
    guard sharedContext.hasActiveCall else { return .single(true) }
    let (currentPeerId, currentAccount, currentCallType): (PeerId?, Account, CallConfirmationType)
    if let session = PhoneCallUIHooks.shared.getCrossAccountCallSession(sharedContext) {
        (currentPeerId, currentAccount, currentCallType) = (session.peerId, session.account, .call)
    } else if let groupCall = PhoneCallUIHooks.shared.getCrossAccountGroupCall(sharedContext) {
        (currentPeerId, currentAccount, currentCallType) = (groupCall.call.peerId, groupCall.call.account, .voiceChat)
    } else {
        fatalError("wtf")
    }
    if ignoreSame, newPeerId == currentPeerId { return .single(true) }
    let from: Signal<Peer?, NoError> = currentPeerId.map { id in currentAccount.postbox.transaction { $0.getPeer(id) } } ?? .single(nil)
    let to: Signal<Peer?, NoError> = newPeerId.map { id in account.postbox.transaction { $0.getPeer(id) } } ?? .single(nil)
    return combineLatest(from, to) |> deliverOnMainQueue |> mapToSignal { fromPeer, toPeer in
        guard let window = window ?? CallsCoreHooks.shared.activeWindow() else { return .single(false) }
        let arguments: [Value] = [.string(currentCallType.rawValue), .string(newCallType.rawValue), .string(fromPeer?.displayTitle ?? ""), .string(toPeer?.displayTitle ?? "")]
        return Signal<Bool, NoError> { subscriber in
            CallNotices.show("replaceCall", arguments, for: window, onResult: { if $0 == .bool(true) { subscriber.putNext(true) } }, onClose: { subscriber.putCompletion() })
            return EmptyDisposable
        }
    }
}
