import Foundation
import LoomAudioPayload
#if canImport(ObjectiveC)
import LoomPayloadTransport

@objc public protocol AudioDecodeServiceProtocol: LoomPayloadPagingProtocol {
    func ping(reply: @escaping () -> Void)
    func decodeAudio(_ data: Data, fileExtension: String, request: String, reply: @escaping (Data?, String?) -> Void)
}
#endif

public enum AudioDecodeServiceInterface {
    public static let bundleName = "AudioDecodeService.xpc"
    public static let serviceTimeout: TimeInterval = 10
    public static let clientTimeout: TimeInterval = 15
    public static let maximumQueuedRequests = 4
    public static let maximumConnections = 8
    public static let payloadKind: Int32 = 1
    public static let maximumReplyBytes = 48 << 20
    public static let maximumErrorBytes = 256
    public static let limits = LoomAudioLimits.plugin

    #if canImport(ObjectiveC)
    public static func make() -> NSXPCInterface {
        NSXPCInterface(with: AudioDecodeServiceProtocol.self)
    }
    #endif
}

public enum AudioDecodeFailure: String, Error, Equatable {
    case unsupported
    case malformed
    case tooLarge
    case tooLong
    case busy
    case notSandboxed
    case failed
}
