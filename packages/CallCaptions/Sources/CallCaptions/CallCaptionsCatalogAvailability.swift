enum CallCaptionsCatalogAvailability {
    enum Change: Equatable {
        case ready
        case lost
    }

    case waiting
    case available
    case ended

    mutating func receive(_ available: Bool) -> Change? {
        switch (self, available) {
        case (.waiting, true):
            self = .available
            return .ready
        case (.available, false):
            self = .ended
            return .lost
        default:
            return nil
        }
    }

    mutating func timeOut() -> Bool {
        guard self == .waiting else { return false }
        self = .ended
        return true
    }
}
