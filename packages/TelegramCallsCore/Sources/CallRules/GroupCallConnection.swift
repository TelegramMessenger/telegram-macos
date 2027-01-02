import SwiftSignalKit
import TelegramCore

package enum GroupCallJoinConnectionAction: Equatable {
    case rtc
    case streamPlayerBroadcast(isExternalStream: Bool)
    case callContextBroadcast(isExternalStream: Bool)
    case remove

    package static func resolve(connectionMode: JoinGroupCallResult.ConnectionMode, hasStreamPlayer: Bool) -> GroupCallJoinConnectionAction {
        let (mode, isExternal): (UInt8, Bool) = switch connectionMode {
        case .rtc: (0, false)
        case let .broadcast(isExternalStream): (isExternalStream ? 1 : 2, isExternalStream)
        }
        switch callRule(80, [mode, hasStreamPlayer ? 1 : 0])[0] {
        case 0: return .rtc
        case 1: return .streamPlayerBroadcast(isExternalStream: isExternal)
        case 2: return .callContextBroadcast(isExternalStream: isExternal)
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
    package enum CheckCallAction: UInt8 {
        case none
        case start
        case stop
    }

    package let mappedState: PresentationGroupCallState.NetworkState
    package let nextIsCurrentlyConnecting: Bool
    package let checkCallAction: CheckCallAction

    package init(isConnected: Bool, isCurrentlyConnecting: Bool?) {
        self.mappedState = isConnected ? .connected : .connecting
        self.nextIsCurrentlyConnecting = !isConnected
        let answer = callRule(81, [isConnected ? 1 : 0, isCurrentlyConnecting.map { $0 ? 2 : 1 } ?? 0])
        self.checkCallAction = CheckCallAction(rawValue: answer[0])!
    }
}

package func groupCallToLeave(active: GroupCallInfo?, known: EngineGroupCallDescription?) -> (id: Int64, accessHash: Int64)? {
    active.map { ($0.id, $0.accessHash) } ?? known.map { ($0.id, $0.accessHash) }
}

package func answeredEvenIfItFails<T, E>(_ request: Signal<T, E>, with fallback: T, after delay: Double = 1) -> Signal<T, NoError> {
    request |> deliverOnMainQueue |> `catch` { _ in .single(fallback) |> SwiftSignalKit.delay(delay, queue: .mainQueue()) }
}
