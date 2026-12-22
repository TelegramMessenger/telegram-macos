import Foundation
import LoomAudioPayload
import PlatformServices

public struct AudioDecodeRequest {
    static let maximumExtensionBytes = 8
    public static let limits = LoomAudioLimits.plugin

    public let data: Data
    public let fileExtension: String

    public init?(_ data: Data, fileExtension: String) {
        let fileExtension = fileExtension.lowercased()
        guard fileExtension.utf8.count <= Self.maximumExtensionBytes, LoomAudioContainer(fileExtension: fileExtension) != nil,
              !data.isEmpty, data.count <= Self.limits.maxFileBytes else { return nil }
        self.data = data
        self.fileExtension = fileExtension
    }

    public init?(payload: Data) {
        guard let count = payload.first, count <= Self.maximumExtensionBytes, payload.count > 1 + Int(count),
              let fileExtension = String(bytes: payload.dropFirst().prefix(Int(count)), encoding: .utf8) else { return nil }
        self.init(Data(payload.dropFirst(1 + Int(count))), fileExtension: fileExtension)
        guard self.fileExtension == fileExtension else { return nil }
    }

    public var payload: Data { Data([UInt8(fileExtension.utf8.count)] + fileExtension.utf8) + data }
}

public extension IsolatedHelper {
    static let audioDecode = IsolatedHelper(name: "AudioDecodeService", operations: [.audioDecode])
}

public extension IsolatedOperationID {
    static let audioDecode = IsolatedOperationID(rawValue: 1)
}

public extension IsolatedOperation {
    static let audioDecode = IsolatedOperation(
        id: .audioDecode, maximumRequestBytes: 1 + AudioDecodeRequest.maximumExtensionBytes + AudioDecodeRequest.limits.maxFileBytes,
        maximumReplyBytes: AudioDecodeRequest.limits.maxPayloadBytes, timeLimit: 10,
        validateRequest: { AudioDecodeRequest(payload: $0) != nil },
        validateReply: { reply, _ in (try? LoomAudioPayload.validateEncoded(reply, limits: AudioDecodeRequest.limits)) != nil })
}
