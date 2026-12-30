public enum MediaDecodeError: String, Error, CustomStringConvertible {
    case unavailable, rejected, interrupted, poisoned, invalidReply, busy, closed, missingTrack

    public var description: String { rawValue }
}
