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

public enum PushToTalkEvent {
    case speaking
    case waiting
    case toggle
}

public struct PushToTalkTransition: Equatable {
    public let action: PresentationGroupCallMuteAction?
    public let isActive: Bool
}

public func pushToTalkTransition(_ event: PushToTalkEvent, isConnected: Bool, isMuted: Bool, canUnmute: Bool?, isActive: Bool) -> PushToTalkTransition {
    switch event {
    case .speaking:
        if isConnected, isMuted, canUnmute == true {
            return PushToTalkTransition(action: .muted(isPushToTalkActive: true), isActive: true)
        }
        return PushToTalkTransition(action: nil, isActive: isActive)
    case .waiting:
        if isActive, !isMuted {
            return PushToTalkTransition(action: .muted(isPushToTalkActive: false), isActive: false)
        }
        return PushToTalkTransition(action: nil, isActive: false)
    case .toggle:
        guard isConnected else {
            return PushToTalkTransition(action: nil, isActive: isActive)
        }
        if let canUnmute {
            return PushToTalkTransition(action: canUnmute ? .unmuted : nil, isActive: isActive)
        }
        return PushToTalkTransition(action: .muted(isPushToTalkActive: false), isActive: isActive)
    }
}
