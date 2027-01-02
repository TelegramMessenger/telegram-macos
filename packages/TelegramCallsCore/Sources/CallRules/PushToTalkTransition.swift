public enum PresentationGroupCallMuteAction: Equatable {
    case muted(isPushToTalkActive: Bool)
    case unmuted
    
    public var isEffectivelyMuted: Bool {
       switch self {
           case let .muted(isPushToTalkActive): return !isPushToTalkActive
           case .unmuted: return false
       }
   }
}

public enum PushToTalkEvent: UInt8 {
    case speaking
    case waiting
    case toggle
}

public struct PushToTalkTransition: Equatable {
    public let action: PresentationGroupCallMuteAction?
    public let isActive: Bool
}

public func pushToTalkTransition(_ event: PushToTalkEvent, isConnected: Bool, isMuted: Bool, canUnmute: Bool?, isActive: Bool) -> PushToTalkTransition {
    let answer = callRule(85, [event.rawValue, isConnected ? 1 : 0, isMuted ? 1 : 0, canUnmute.map { $0 ? 2 : 1 } ?? 0, isActive ? 1 : 0])
    let action: PresentationGroupCallMuteAction? = switch answer[0] {
    case 1: .muted(isPushToTalkActive: true)
    case 2: .muted(isPushToTalkActive: false)
    case 3: .unmuted
    default: nil
    }
    return PushToTalkTransition(action: action, isActive: answer[1] == 1)
}
