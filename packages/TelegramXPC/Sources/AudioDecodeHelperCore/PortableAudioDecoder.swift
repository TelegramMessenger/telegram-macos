import Foundation
import TelegramRust

public enum PortableAudioDecoder {
    public static func decode(_ data: Data, fileExtension: String) throws -> Data {
        let request = try request(data, fileExtension)
        guard let payload = telegram_sound_payload(0, request, request.count).bytes else { throw AudioDecodeFailure.noAnswer }
        if payload.count == 1 { throw AudioDecodeFailure(rawValue: payload[0]) ?? .noAnswer }
        return Data(payload)
    }

    private static func request(_ data: Data, _ fileExtension: String) throws -> [UInt8] {
        guard fileExtension.utf8.count <= 8 else { throw AudioDecodeFailure.unsupported }
        return [UInt8(fileExtension.utf8.count)] + fileExtension.utf8 + data
    }
}
