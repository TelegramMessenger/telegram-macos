import AppAnalytics
import CallVideoLayer
import ColorPalette
import Colors
import Foundation
import InputDataUI
import LoomApp
import PlatformServices
import SwiftSignalKit
import TelegramCallsCore
import TelegramContext
import TelegramCore
import TelegramTheme

enum GroupCallEntry {
    case join, leaveCurrentCall, askToLeaveCurrentCall

    init<Call: Equatable>(current: Call?, agreedToLeave: Call?) {
        self = current == nil ? .join : current == agreedToLeave ? .leaveCurrentCall : .askToLeaveCurrentCall
    }
}

func makeGroupWindow(isStream: Bool) -> CallWindow {
    let size = isStream ? GroupCallTheme.minFullScreenSize : GroupCallTheme.minSize
    let rect = Platform.current.screens.main.map { CallWindowGeometry.centred(size, in: $0.frame, backingScale: CGFloat(System.backingScale)) } ?? CGRect(origin: CGPoint(x: 100, y: 100), size: size)
    return screenCallWindow(rect, minimum: size, name: "GroupCallWindow5", appearance: darkPalette.appearance)
}

public final class GroupCallContext: GroupCallContextProtocol {
    private let controller: LoomScreenHost?
    private let session: GroupCallLoomSession?
    private let navigation: LoomNavigationHost?
    public let window: CallWindow
    public let call: PresentationGroupCall
    private let presentDisposable = MetaDisposable()
    private let removeDisposable = MetaDisposable()
    private var source: WindowSource?
    private var presentTransition: CallWindowTransition?
    private let analyticsJoinTime: TimeInterval = Analytics.shared.now

    public init(call: PresentationGroupCall, window: CallWindow) {
        Analytics.shared.send(AnalyticsEvents.groupCallJoin(kind: call.isConference ? .conference : call.isStream ? .liveStream : .voiceChat))
        self.call = call
        self.window = window
        window.styleForCall()
        let session = GroupCallLoomSession(call: call, window: window), page = session.makeScreen()
        self.controller = page
        self.session = page == nil ? nil : session
        self.navigation = page.map {
            let navigation = window.hostCall($0)
            navigation.viewDidAppear(false)
            return navigation
        }
        removeDisposable.set((call.canBeRemoved |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            Analytics.shared.send(AnalyticsEvents.groupCallLeave(duration: AnalyticsValues.CallDuration(bucketing: Int(Analytics.shared.now - analyticsJoinTime))))
            close(last: true)
        }))
        window.closeInterceptor = { [weak self] in
            self?.close()
            return true
        }
    }

    deinit {
        presentDisposable.dispose()
        removeDisposable.dispose()
        if !Thread.isMainThread {
            let interface = (controller, session, navigation, window, presentTransition)
            DispatchQueue.main.async { withExtendedLifetime(interface) {} }
        }
    }

    public func present(source: WindowSource? = nil) {
        guard let controller else { return }
        presentDisposable.set((controller.ready.get() |> take(1)).start(completed: { [weak self] in
            guard let self else { return }
            (call.sharedContext as? any CallScreenHost)?.updateCurrentGroupCallValue(self)
            CallsUIHooks.onGroupCallChanged(self)
            guard presentTransition == nil, let navigation else { return }
            if navigation.view.window !== window { self.source = source }
            presentTransition = window.presentCall(CallWindowTransition.self, navigation, source: source) { [weak self] in self?.presentTransition = nil }
        }))
    }

    private func close(last: Bool = false) {
        let finish: (Bool) -> Void = { [weak self] last in
            guard let self else { return }
            let host = call.sharedContext as? any CallScreenHost
            if last, callSlot(host?.getCrossAccountGroupCall(), removing: self) == nil {
                host?.updateCurrentGroupCallValue(nil)
                CallsUIHooks.onGroupCallChanged(nil)
            }
            LoomModals.closeAll(in: window)
            navigation?.viewWillDisappear(false)
            presentTransition?.cancel()
            presentTransition = nil
            let clearIfLast = { [window] in if last { window.detachCall() } }
            if window.isVisible, let navigation {
                window.dismissCall(CallWindowTransition.self, navigation, source: last ? source : nil, completion: clearIfLast)
            } else {
                clearIfLast()
            }
            navigation?.viewDidDisappear(false)
        }
        if window.isFullScreen {
            window.afterFullScreen { finish(last) }
        } else {
            finish(last || (call.sharedContext as? any CallScreenHost)?.getCrossAccountGroupCall() == nil)
        }
    }

    public func leave() { _ = call.sharedContext.endGroupCall(terminate: false).start() }

    public func leaveSignal() -> Signal<Bool, NoError> {
        session?.disableSounds = true
        return call.sharedContext.endGroupCall(terminate: false)
    }
}

public func applyGroupCallResult(_ result: GroupCallContext) {
    assert(Thread.isMainThread)
    (result.call.sharedContext as? any CallScreenHost)?.showGroupCall(with: result)
    result.present(source: Hosts.current.sourceUnderCursor(fits: CallWindowTransition.fits))
}

private func activeCall(from info: GroupCallInfo) -> CachedChannelData.ActiveCall {
    .init(id: info.id, accessHash: info.accessHash, title: info.title, scheduleTimestamp: info.scheduleTimestamp, subscribedToScheduled: info.subscribedToScheduled, isStream: info.isStream)
}

public func getGroupCallPanelData(context: any AccountContextProtocol, peerId: EnginePeer.Id) -> Signal<GroupCallPanelData?, NoError> {
    guard peerId.namespace == Namespaces.Peer.CloudChannel || peerId.namespace == Namespaces.Peer.CloudGroup else { return .single(nil) }
    let account = context.account
    return context.account.viewTracker.peerView(peerId)
        |> map { peerView -> (CachedChannelData.ActiveCall?, Bool) in
            if let cached = peerView.cachedData as? CachedChannelData { return (cached.activeCall, peerViewMainPeer(peerView)?.isChannel == true) }
            if let cached = peerView.cachedData as? CachedGroupData { return (cached.activeCall, false) }
            return (nil, false)
        }
        |> mapToSignal { activeCall, isChannel -> Signal<GroupCallPanelData?, NoError> in
            guard let activeCall else { return .single(nil) }
            return CallsUIHooks.groupCallContext(context.sharedContext) |> mapToSignal { groupCall in
                if let groupCall, groupCall.call.peerId == peerId && groupCall.call.account.id == account.id {
                    return groupCall.call.summaryState |> map { summary in
                        GroupCallPanelData(peerId: peerId, isChannel: isChannel, info: summary?.info, topParticipants: summary?.topParticipants ?? [], participantCount: summary?.participantCount ?? 0, activeSpeakers: summary?.activeSpeakers ?? [], groupCall: groupCall)
                    }
                }
                return Signal { subscriber in
                    let disposable = MetaDisposable()
                    AccountGroupCallContextCacheImpl.shared.impl.syncWith { impl in
                        let cached = impl.get(account: context.account, engine: context.engine, peerId: peerId, call: .init(activeCall), isMuted: true, e2eContext: nil)
                        disposable.set((cached.context.panelData |> deliverOnMainQueue).start(next: { panelData in
                            cached.keep()
                            subscriber.putNext(panelData)
                        }))
                    }
                    return disposable
                } |> runOn(.mainQueue())
            }
        }
}

private func leaveCurrentCall(context: any AccountContextProtocol, for peerId: EnginePeer.Id?, agreed: CallSessionInternalId?) -> Signal<Void, NoError> {
    let current = CallsUIHooks.currentCall(context.sharedContext)
    switch GroupCallEntry(current: current, agreedToLeave: agreed) {
    case .join: return .single(())
    case .leaveCurrentCall: return context.sharedContext.endCurrentCall() |> map { _ in }
    case .askToLeaveCurrentCall: return CallsUIHooks.makeNewVoiceChatConfirmation(context, peerId) |> mapToSignal { _ in leaveCurrentCall(context: context, for: peerId, agreed: current) }
    }
}

private func joinGroupCall(context: any AccountContextProtocol, peerId: EnginePeer.Id?, joinAs: EnginePeer.Id, initialCall: CachedChannelData.ActiveCall?, initialInfo: GroupCallInfo?, joinHash: String?, isConference: Bool, isChannel: Bool, reference: InternalGroupCallReference?, agreedToLeave: CallSessionInternalId?) -> Signal<GroupCallContext, NoError> {
    let host = context.sharedContext as? any CallScreenHost
    if let existing = host?.getCrossAccountGroupCall(), existing.call.account.id == context.account.id,
       isConference ? existing.call.callId == initialInfo?.id : existing.call.peerId == peerId {
        if let joinHash { existing.call.joinAsSpeakerIfNeeded(joinHash) }
        return .single(existing)
    }
    return leaveCurrentCall(context: context, for: isConference ? nil : peerId, agreed: agreedToLeave) |> map { _ in
        let initial: (description: EngineGroupCallDescription, reference: InternalGroupCallReference)? = initialCall.map { call in
            (EngineGroupCallDescription(id: call.id, accessHash: call.accessHash, title: call.title, scheduleTimestamp: call.scheduleTimestamp, subscribedToScheduled: call.subscribedToScheduled, isStream: call.isStream), reference ?? .id(id: call.id, accessHash: call.accessHash))
        }
        return GroupCallContext(
            call: PresentationGroupCall(accountContext: context, initialCall: initial, internalId: CallSessionInternalId(), peerId: peerId, isChannel: isChannel, invite: joinHash, joinAsPeerId: joinAs, initialInfo: initialInfo, isStream: initialInfo?.isStream ?? initialCall?.isStream ?? false, streamPeerId: peerId, keyPair: isConference ? makeCallKeyPair() : nil, conferenceSourceId: nil, isConference: isConference, initialOutput: .init(isMuted: true), isLiveStream: false),
            window: makeGroupWindow(isStream: false)
        )
    }
}

public func requestOrJoinGroupCall(context: any AccountContextProtocol, peerId: EnginePeer.Id?, joinAs: EnginePeer.Id, initialCall: CachedChannelData.ActiveCall?, initialInfo: GroupCallInfo? = nil, joinHash: String? = nil, reference: InternalGroupCallReference?, agreedToLeave: CallSessionInternalId? = nil) -> Signal<GroupCallContext, NoError> {
    guard let peerId else { return .complete() }
    let loadedPeer = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)) |> mapToSignal { $0.map(Signal.single) ?? .never() }
    return combineLatest(queue: .mainQueue(), context.sharedContext.activeAccounts |> take(1), loadedPeer) |> mapToSignal { _, peer in
        joinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: initialInfo.map(activeCall) ?? initialCall, initialInfo: initialInfo, joinHash: joinHash, isConference: false, isChannel: peer._asPeer().isChannel, reference: reference, agreedToLeave: agreedToLeave)
    } |> deliverOnMainQueue |> beforeNext(applyGroupCallResult)
}

public func requestOrJoinConferenceCall(context: any AccountContextProtocol, initialInfo: GroupCallInfo, reference: InternalGroupCallReference) -> Signal<GroupCallContext, NoError> {
    (context.sharedContext.activeAccounts |> take(1)) |> mapToSignal { _ in
        joinGroupCall(context: context, peerId: nil, joinAs: context.peerId, initialCall: activeCall(from: initialInfo), initialInfo: initialInfo, joinHash: nil, isConference: true, isChannel: false, reference: reference, agreedToLeave: nil)
    } |> deliverOnMainQueue |> beforeNext(applyGroupCallResult)
}

public func createVoiceChat(context: any AccountContextProtocol, peerId: EnginePeer.Id, canBeScheduled: Bool = false) {
    let current = CallsUIHooks.currentCall(context.sharedContext)
    let confirmation = CallsUIHooks.makeNewVoiceChatConfirmation(context, peerId) |> deliverOnMainQueue |> mapToSignalPromotingError { _ in
        Signal<(GroupCallInfo?, EnginePeer.Id), CreateGroupCallError> { subscriber in
            let disposable = MetaDisposable()
            CallsUIHooks.selectGroupCallJoiner(context, peerId, { joinAs, schedule, isStream in
                disposable.set(context.engine.calls.createGroupCall(peerId: peerId, title: nil, scheduleDate: schedule.map { Int32($0.timeIntervalSince1970) }, isExternalStream: isStream).start(next: { info in
                    subscriber.putNext((info, joinAs))
                    subscriber.putCompletion()
                }, error: subscriber.putError))
            }, canBeScheduled)
            return ActionDisposable { disposable.dispose() }
        } |> runOn(.mainQueue())
    }
    let requestCall = confirmation |> mapToSignal { call, joinAs in
        requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: call.map(activeCall), reference: nil, agreedToLeave: current) |> castError(CreateGroupCallError.self)
    } |> deliverOnMainQueue
    _ = requestCall.start(error: { error in
        let kind: Value = if case .anonymousNotAllowed = error { "anonymousNotAllowed" } else { .null }
        CallNotices.show("createFailed", [kind], id: "calls.groupcall.notices", for: context.window)
    })
}
