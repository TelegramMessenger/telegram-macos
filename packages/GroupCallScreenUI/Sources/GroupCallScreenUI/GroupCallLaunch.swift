import Foundation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import LoomAppKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramTheme
import TgVoipWebrtc

private func activeCall(from info: GroupCallInfo) -> CachedChannelData.ActiveCall {
    .init(id: info.id, accessHash: info.accessHash, title: info.title, scheduleTimestamp: info.scheduleTimestamp, subscribedToScheduled: info.subscribedToScheduled, isStream: info.isStream)
}

public func getGroupCallPanelData(context: any AccountContextProtocol, peerId: PeerId) -> Signal<GroupCallPanelData?, NoError> {
    guard peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudGroup else {
        return .single(nil)
    }
    let account = context.account
    return context.account.viewTracker.peerView(peerId)
        |> map { peerView -> (CachedChannelData.ActiveCall?, Bool) in
            if let cached = peerView.cachedData as? CachedChannelData { return (cached.activeCall, peerViewMainPeer(peerView)?.isChannel == true) }
            if let cached = peerView.cachedData as? CachedGroupData { return (cached.activeCall, false) }
            return (nil, false)
        }
        |> mapToSignal { activeCall, isChannel -> Signal<GroupCallPanelData?, NoError> in
            guard let activeCall else { return .single(nil) }
            return GroupCallScreenUIHooks.shared.groupCallContext(context.sharedContext) |> mapToSignal { groupCall in
                if let groupCall, groupCall.call.peerId == peerId && groupCall.call.account.id == account.id {
                    return groupCall.call.summaryState |> map { summary in
                        GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: summary?.info, topParticipants: summary?.topParticipants ?? [], participantCount: summary?.participantCount ?? 0, activeSpeakers: summary?.activeSpeakers ?? [], groupCall: groupCall)
                    }
                }
                return Signal { subscriber in
                    guard let callContext = AppActions.perform(.callsCoreCachedGroupCallContexts, context) else {
                        subscriber.putNext(nil)
                        subscriber.putCompletion()
                        return EmptyDisposable
                    }
                    let disposable = MetaDisposable()
                    callContext.impl.syncWith { impl in
                        let cached = impl.get(account: context.account, engine: context.engine, peerId: peerId, isChannel: isChannel, call: .init(activeCall), isMuted: true, e2eContext: nil)
                        disposable.set((cached.context.panelData |> deliverOnMainQueue).start(next: { panelData in
                            cached.keep()
                            subscriber.putNext(panelData)
                        }))
                    }
                    return disposable
                }
            }
        }
}

public func requestOrJoinGroupCall(context: any AccountContextProtocol, peerId: PeerId?, joinAs: PeerId, initialCall: CachedChannelData.ActiveCall?, initialInfo: GroupCallInfo? = nil, joinHash: String? = nil, isConference: Bool = false, reference: InternalGroupCallReference?) -> Signal<RequestOrJoinGroupCallResult, NoError> {
    guard let peerId else { return .complete() }
    let sharedContext = context.sharedContext
    let account = context.account
    return combineLatest(queue: .mainQueue(), sharedContext.activeAccounts |> take(1), account.postbox.loadedPeerWithId(peerId)) |> mapToSignal { _, peer in
        if let existing = GroupCallScreenUIHooks.shared.getCrossAccountGroupCall(sharedContext), existing.call.peerId == peerId, existing.call.account.id == account.id {
            return .single(.samePeer(existing))
        }
        return GroupCallScreenUIHooks.shared.makeNewVoiceChatConfirmation(context, peerId)
            |> mapToSignal { _ in sharedContext.endCurrentCall() }
            |> map { _ in
                .success(startGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: initialInfo.map(activeCall) ?? initialCall, initialInfo: initialInfo, joinHash: joinHash, isConference: isConference, isChannel: peer.isChannel, reference: reference))
            }
    }
}

public func requestOrJoinConferenceCall(context: any AccountContextProtocol, initialInfo: GroupCallInfo, reference: InternalGroupCallReference) -> Signal<RequestOrJoinGroupCallResult, NoError> {
    let sharedContext = context.sharedContext
    let account = context.account
    return (sharedContext.activeAccounts |> take(1)) |> mapToSignal { _ in
        if let existing = GroupCallScreenUIHooks.shared.getCrossAccountGroupCall(sharedContext), existing.call.callId == initialInfo.id, existing.call.account.id == account.id {
            return .single(.samePeer(existing))
        }
        return GroupCallScreenUIHooks.shared.makeNewVoiceChatConfirmation(context, nil)
            |> mapToSignal { _ in sharedContext.endCurrentCall() }
            |> map { _ in
                .success(startGroupCall(context: context, peerId: nil, joinAs: context.peerId, initialCall: activeCall(from: initialInfo), initialInfo: initialInfo, isConference: true, isChannel: false, reference: reference))
            }
    }
}

private func startGroupCall(context: any AccountContextProtocol, peerId: PeerId?, joinAs: PeerId, initialCall: CachedChannelData.ActiveCall?, initialInfo: GroupCallInfo?, internalId: CallSessionInternalId = CallSessionInternalId(), joinHash: String? = nil, isConference: Bool, isChannel: Bool, reference: InternalGroupCallReference?) -> GroupCallContext {
    let keyPair: TelegramKeyPair? = isConference ? TelegramE2EEncryptionProviderImpl.shared.generateKeyPair() : nil
    let initial: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)? = initialCall.map { call in
        let ref = reference ?? .id(id: call.id, accessHash: call.accessHash)
        return (EngineGroupCallDescription(id: call.id, accessHash: call.accessHash, title: call.title, scheduleTimestamp: call.scheduleTimestamp, subscribedToScheduled: call.subscribedToScheduled, isStream: call.isStream), ref)
    }
    return GroupCallContext(
        call: PresentationGroupCallImpl(accountContext: context, initialCall: initial, internalId: internalId, peerId: peerId, isChannel: isChannel, invite: joinHash, joinAsPeerId: joinAs, initialInfo: initialInfo, isStream: initialInfo?.isStream ?? initialCall?.isStream ?? false, streamPeerId: peerId, keyPair: keyPair, conferenceSourceId: nil, isConference: isConference, initialOutput: .init(isMuted: true), isLiveStream: false),
        peerMemberContextsManager: context.peerChannelMemberCategoriesContextsManager,
        window: makeGroupWindow(isStream: false)
    )
}

enum GroupCallNotices {
    static func show(_ event: String, _ arguments: [Value] = [], for window: Window, onResult: ((Value) -> Void)? = nil, onClose: (() -> Void)? = nil) {
        CallAsk.register()
        guard let environment = InputDataUIHooks.shared.loomEnvironment(theme), LoomScreens.notice(.bundled(id: "calls.groupcall.notices", bundle: .module), environment: environment, account: nil, event: event, arguments: arguments, for: window, onResult: onResult, onClose: onClose) else {
            onClose?()
            return
        }
    }
}

public func createVoiceChat(context: any AccountContextProtocol, peerId: PeerId, displayAsList: [FoundPeer]? = nil, canBeScheduled: Bool = false) {
    let confirmation = combineLatest(queue: .mainQueue(), GroupCallScreenUIHooks.shared.makeNewVoiceChatConfirmation(context, peerId), context.account.postbox.loadedPeerWithId(peerId)) |> mapToSignalPromotingError { _, peer in
        Signal<(GroupCallInfo?, PeerId), CreateGroupCallError> { subscriber in
            let disposable = MetaDisposable()
            let create: (PeerId, Date?, Bool) -> Void = { joinAs, schedule, isStream in
                let scheduleDate = schedule.map { Int32($0.timeIntervalSince1970) }
                disposable.set(context.engine.calls.createGroupCall(peerId: peerId, title: nil, scheduleDate: scheduleDate, isExternalStream: isStream).start(next: { info in
                    subscriber.putNext((info, joinAs))
                    subscriber.putCompletion()
                }, error: subscriber.putError))
            }
            if let displayAsList {
                if displayAsList.count > 1 || canBeScheduled {
                    LoomScreens.present("calls.displayas", context: context, state: ["canBeScheduled": .bool(canBeScheduled)], native: ["peer": peer, "list": displayAsList, "complete": create])
                } else {
                    create(context.peerId, nil, false)
                }
            } else {
                GroupCallScreenUIHooks.shared.selectGroupCallJoiner(context, peerId, create, canBeScheduled)
            }
            return ActionDisposable { disposable.dispose() }
        } |> runOn(.mainQueue())
    }

    let requestCall: Signal<RequestOrJoinGroupCallResult, CreateGroupCallError> = confirmation |> mapToSignal { call, joinAs in
        requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: call.map(activeCall), reference: nil)
            |> castError(CreateGroupCallError.self)
    } |> deliverOnMainQueue

    _ = requestCall.start(next: { result in
        switch result {
        case let .success(callContext), let .samePeer(callContext):
            applyGroupCallResult(context.sharedContext, callContext)
        default:
            GroupCallNotices.show("createFailed", [.null], for: context.window)
        }
    }, error: { error in
        if case .anonymousNotAllowed = error {
            GroupCallNotices.show("createFailed", ["anonymousNotAllowed"], for: context.window)
        } else {
            GroupCallNotices.show("createFailed", [.null], for: context.window)
        }
    })
}
