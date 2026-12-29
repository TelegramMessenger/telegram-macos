import SwiftSignalKit
import TelegramCore

public enum IncomingRingingAction: Equatable {
    case present
    case dropAsMissed
    case ignore
}

public func incomingRingingAction(_ id: CallSessionInternalId, hasActiveCall: Bool, activeCallId: CallSessionInternalId?, activeConferenceSourceId: CallSessionInternalId?, presentingId: CallSessionInternalId?, acceptedOnThisDevice: Bool = true) -> IncomingRingingAction {
    if activeCallId == id || activeConferenceSourceId == id || presentingId == id {
        return .ignore
    }
    if !acceptedOnThisDevice {
        return .ignore
    }
    if hasActiveCall || presentingId != nil {
        return .dropAsMissed
    }
    return .present
}

package enum ConferenceInvitationStatus: Equatable {
    case ringing
    case accepted
    case ended

    package init(media: [EngineRawMedia]) {
        guard let action = media.lazy.compactMap({ $0 as? TelegramMediaAction }).first,
              case let .conferenceCall(invite) = action.action,
              !invite.flags.contains(.isMissed), invite.duration == nil else {
            self = .ended
            return
        }
        self = invite.flags.contains(.isActive) ? .accepted : .ringing
    }
}

package func conferenceInvitationHasExpired(sentAt: Int32, timeout: Int32, now: Int32) -> Bool {
    Int(sentAt) + Int(timeout) <= Int(now)
}

public func conferenceInvitationStates(_ engine: TelegramEngine, _ source: EngineMessage.Id, ringing: Double = 90) -> Signal<CallSessionState, NoError> {
    conferenceInvitationStates(engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: source)) |> map { $0?.media ?? [] }, ringing: ringing)
}

func conferenceInvitationStates(_ media: Signal<[EngineRawMedia], NoError>, ringing: Double) -> Signal<CallSessionState, NoError> {
    let isMissed: Signal<Bool, NoError> = .single(false) |> then(.single(true) |> delay(ringing, queue: .mainQueue()))
    return combineLatest(queue: .mainQueue(), media, isMissed) |> map { media, isMissed -> CallSessionState in
        if ConferenceInvitationStatus(media: media) == .ended { return .terminated(id: nil, reason: .ended(.hungUp), options: []) }
        return isMissed ? .terminated(id: nil, reason: .ended(.missed), options: []) : .ringing
    } |> take(until: { state in
        if case .terminated = state { SignalTakeAction(passthrough: true, complete: true) } else { SignalTakeAction(passthrough: true, complete: false) }
    })
}

func sessionAcceptsIncomingCalls(_ flags: AccountSessionFlags?) -> Bool {
    flags?.contains(.acceptsIncomingCalls) ?? true
}

public func currentSessionAcceptsIncomingCalls(_ engine: TelegramEngine, waitingAtMost limit: Double = 5) -> Signal<Bool, NoError> {
    Signal { subscriber in
        let context = engine.privacy.activeSessions()
        let disposable = (context.state
        |> filter { !$0.isLoadingMore && !$0.sessions.isEmpty }
        |> map { state in sessionAcceptsIncomingCalls(state.sessions.first(where: { $0.isCurrent })?.flags) }
        |> take(1)
        |> timeout(limit, queue: Queue.mainQueue(), alternate: .single(true))).start(next: { accepts in
            subscriber.putNext(accepts)
        }, completed: {
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            withExtendedLifetime(context) {}
        }
    }
}
