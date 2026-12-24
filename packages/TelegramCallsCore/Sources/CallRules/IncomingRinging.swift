import Postbox
import SwiftSignalKit
import TelegramCore

public enum IncomingRingingAction: Equatable {
    case present
    case dropAsMissed
    case ignore
}

let incomingConferenceRingingTimeout: Double = 90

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

package func incomingRingingTimeout(isIncomingConference: Bool) -> Double? {
    isIncomingConference ? incomingConferenceRingingTimeout : nil
}

package enum ConferenceInvitationStatus: Equatable {
    case ringing
    case accepted
    case ended

    package init(media: [Media]) {
        guard let action = media.lazy.compactMap({ $0 as? TelegramMediaAction }).first,
              case let .conferenceCall(invite) = action.action,
              !invite.flags.contains(.isMissed), invite.duration == nil else {
            self = .ended
            return
        }
        self = invite.flags.contains(.isActive) ? .accepted : .ringing
    }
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
