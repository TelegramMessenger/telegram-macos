import SwiftSignalKit
import TelegramCore
import LoomCore
import Foundation; import LoomUI; import PlatformServices
import TelegramCallsCore
import TelegramUtils
import TelegramContext
import AppAnalytics

public enum PCallResult { case success(PCallSession), fail, samePeer(PCallSession) }

public func phoneCall(context: any AccountContextProtocol, peerId: EnginePeer.Id, ignoreSame: Bool = false, isVideo: Bool = false) -> Signal<PCallResult, NoError> {
    phoneCall(account: context.account, sharedContext: context.sharedContext, window: context.window, peerId: peerId, ignoreSame: ignoreSame, isVideo: isVideo)
}

func phoneCall(account: Account, sharedContext: any SharedAccountContextProtocol, window: PlatformWindow?, peerId: EnginePeer.Id, ignoreSame: Bool = false, isVideo: Bool = false) -> Signal<PCallResult, NoError> {
    let alertWindow = window ?? sharedContext.callHost.activeWindow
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
        if !hasMicrophone() {
            if let alertWindow { CallNotices.show("noMicrophone", for: alertWindow) }
            if Platform.current.captureDevices.microphones.isEmpty { return .complete() }
        }
        return getPrivateCallSessionData(account, sharedContext: sharedContext, peerId: peerId)
            |> deliverOnMainQueue
            |> mapToSignal { data -> Signal<PCallResult, NoError> in
                let host = sharedContext.callHost
                let (currentCall, currentGroupCall) = (host.getCrossAccountCallSession(), host.currentGroupCall)
                let isRecall = ignoreSame && currentGroupCall == nil && currentCall?.peerId == peerId && currentCall?.account.id == account.id
                let canClaimCallSlot = { !sharedContext.hasActiveCall || (isRecall && host.getCrossAccountCallSession() === currentCall && host.currentGroupCall == nil) }
                return makeNewCallConfirmation(sharedContext: sharedContext, account: account, window: alertWindow, newPeerId: peerId, newCallType: .call, ignoreSame: isRecall)
                    |> filter { $0 }
                    |> mapToSignal { _ -> Signal<Bool, NoError> in
                        if canClaimCallSlot() { return .single(true) }
                        guard host.getCrossAccountCallSession() === currentCall, host.currentGroupCall === currentGroupCall else { return .complete() }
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

public func makeNewCallConfirmation(accountContext: any AccountContextProtocol, newPeerId: EnginePeer.Id?, newCallType: CallConfirmationType, ignoreSame: Bool = false) -> Signal<Bool, NoError> {
    makeNewCallConfirmation(sharedContext: accountContext.sharedContext, account: accountContext.account, window: accountContext.window, newPeerId: newPeerId, newCallType: newCallType, ignoreSame: ignoreSame)
}

func makeNewCallConfirmation(sharedContext: any SharedAccountContextProtocol, account: Account, window: PlatformWindow?, newPeerId: EnginePeer.Id?, newCallType: CallConfirmationType, ignoreSame: Bool = false) -> Signal<Bool, NoError> {
    guard sharedContext.hasActiveCall else { return .single(true) }
    let (currentPeerId, currentAccount, currentCallType): (EnginePeer.Id?, Account, CallConfirmationType)
    if let session = sharedContext.callHost.getCrossAccountCallSession() {
        (currentPeerId, currentAccount, currentCallType) = (session.peerId, session.account, .call)
    } else if let groupCall = sharedContext.callHost.currentGroupCall {
        (currentPeerId, currentAccount, currentCallType) = (groupCall.call.peerId, groupCall.call.account, .voiceChat)
    } else {
        fatalError("wtf")
    }
    if ignoreSame, newPeerId == currentPeerId { return .single(true) }
    let from: Signal<EnginePeer?, NoError> = currentPeerId.map { id in TelegramEngine(account: currentAccount).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) } ?? .single(nil)
    let to: Signal<EnginePeer?, NoError> = newPeerId.map { id in TelegramEngine(account: account).data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id)) } ?? .single(nil)
    return combineLatest(from, to) |> deliverOnMainQueue |> mapToSignal { fromPeer, toPeer in
        guard let window = window ?? sharedContext.callHost.activeWindow else { return .single(false) }
        let arguments: [Value] = [.string(currentCallType.rawValue), .string(newCallType.rawValue), .string(fromPeer?._asPeer().displayTitle ?? ""), .string(toPeer?._asPeer().displayTitle ?? "")]
        return Signal<Bool, NoError> { subscriber in
            CallNotices.show("replaceCall", arguments, for: window, onResult: { if $0 == .bool(true) { subscriber.putNext(true) } }, onClose: { subscriber.putCompletion() })
            return EmptyDisposable
        }
    }
}
