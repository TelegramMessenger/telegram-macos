import PlatformServices

public enum AudioDecodeFailure: Error {
    case unsupported
    case malformed
    case tooLarge
    case tooLong

    public var code: IsolatedFailureCode {
        switch self {
        case .unsupported: return .unsupportedInput
        case .malformed: return .malformedInput
        case .tooLarge, .tooLong: return .resourceLimit
        }
    }
}
