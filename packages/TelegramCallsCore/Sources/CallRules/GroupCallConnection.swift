import SwiftSignalKit
import TelegramCore

package enum GroupCallJoinConnectionAction: Equatable {
    case rtc
    case streamPlayerBroadcast(isExternalStream: Bool)
    case callContextBroadcast(isExternalStream: Bool)
    case remove

    package static func resolve(connectionMode: JoinGroupCallResult.ConnectionMode, hasStreamPlayer: Bool) -> GroupCallJoinConnectionAction {
        switch (connectionMode, hasStreamPlayer) {
        case (.rtc, false): return .rtc
        case (.broadcast(isExternalStream: true), true): return .streamPlayerBroadcast(isExternalStream: true)
        case (.broadcast(isExternalStream: false), false): return .callContextBroadcast(isExternalStream: false)
        default: return .remove
        }
    }
}

package func groupCallJoinErrorCode(_ error: JoinGroupCallError) -> String? {
    switch error {
    case .anonymousNotAllowed: return "anonymousNotAllowed"
    case .tooManyParticipants: return "tooManyParticipants"
    default: return nil
    }
}

package struct GroupCallNetworkTransition: Equatable {
    package enum CheckCallAction: Equatable {
        case none
        case start
        case stop
    }

    package let mappedState: PresentationGroupCallState.NetworkState
    package let nextIsCurrentlyConnecting: Bool
    package let checkCallAction: CheckCallAction

    package init(isConnected: Bool, isCurrentlyConnecting: Bool?) {
        let isConnecting = !isConnected
        self.mappedState = isConnected ? .connected : .connecting
        self.nextIsCurrentlyConnecting = isConnecting
        if isCurrentlyConnecting != isConnecting {
            self.checkCallAction = isConnecting ? .start : .stop
        } else {
            self.checkCallAction = .none
        }
    }
}

package func groupCallToLeave(active: GroupCallInfo?, known: EngineGroupCallDescription?) -> (id: Int64, accessHash: Int64)? {
    active.map { ($0.id, $0.accessHash) } ?? known.map { ($0.id, $0.accessHash) }
}

package func answeredEvenIfItFails<T, E>(_ request: Signal<T, E>, with fallback: T, after delay: Double = 1) -> Signal<T, NoError> {
    request |> deliverOnMainQueue |> `catch` { _ in .single(fallback) |> SwiftSignalKit.delay(delay, queue: .mainQueue()) }
}
