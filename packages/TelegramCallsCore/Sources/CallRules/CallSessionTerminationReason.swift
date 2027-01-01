import TelegramCore

extension CallSessionTerminationReason {
    public var recall: Bool {
        switch self {
        case .ended(.busy), .error(.disconnected): return true
        default: return false
        }
    }
}
