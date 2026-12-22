public enum MediaDecodeError: Error, Equatable, CustomStringConvertible {
    case unavailable, rejected, interrupted, poisoned, invalidReply, busy, closed, missingTrack

    public var description: String {
        switch self {
        case .unavailable: return "unavailable"
        case .rejected: return "rejected"
        case .interrupted: return "interrupted"
        case .poisoned: return "poisoned"
        case .invalidReply: return "invalidReply"
        case .busy: return "busy"
        case .closed: return "closed"
        case .missingTrack: return "missingTrack"
        }
    }
}
