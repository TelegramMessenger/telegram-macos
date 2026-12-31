import PlatformServices

public enum AudioDecodeFailure: UInt8, Error {
    case noAnswer
    case unsupported
    case malformed
    case tooLarge
    case tooLong

    public var code: IsolatedFailureCode {
        switch self {
        case .noAnswer: return .internalError
        case .unsupported: return .unsupportedInput
        case .malformed: return .malformedInput
        case .tooLarge, .tooLong: return .resourceLimit
        }
    }
}
