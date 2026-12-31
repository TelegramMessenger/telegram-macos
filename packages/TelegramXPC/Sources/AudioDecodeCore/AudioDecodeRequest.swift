import Foundation
import PlatformServices
import TelegramRust

public struct AudioDecodeRequest {
    static let maximumExtensionBytes = 8
    static let extensions: Set<String> = ["wav", "caf", "m4a", "aac"]
    public static let maximumFileBytes = 2 << 20
    static let maximumReplyBytes = 24 << 20

    public let data: Data
    public let fileExtension: String

    public init?(_ data: Data, fileExtension: String) {
        let fileExtension = fileExtension.lowercased()
        guard Self.extensions.contains(fileExtension), !data.isEmpty, data.count <= Self.maximumFileBytes else { return nil }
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
        id: .audioDecode, maximumRequestBytes: 1 + AudioDecodeRequest.maximumExtensionBytes + AudioDecodeRequest.maximumFileBytes,
        maximumReplyBytes: AudioDecodeRequest.maximumReplyBytes, timeLimit: 10,
        validateRequest: { AudioDecodeRequest(payload: $0) != nil },
        validateReply: { reply, _ in
            var verdict: UInt8 = 1
            return telegram_sound_check(0, [UInt8](reply), reply.count, &verdict, 1) == TELEGRAM_RUST_DONE && verdict == 0
        })
}
