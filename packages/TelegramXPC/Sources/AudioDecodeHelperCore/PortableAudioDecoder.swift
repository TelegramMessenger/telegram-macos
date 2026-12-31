import Foundation
import TelegramRust

public enum PortableAudioDecoder {
    public static func decode(_ data: Data, fileExtension: String) throws -> Data {
        let request = try request(data, fileExtension)
        guard let payload = telegram_sound_payload(0, request, request.count).bytes else { throw AudioDecodeFailure.noAnswer }
        if payload.count == 1 { throw AudioDecodeFailure(rawValue: payload[0]) ?? .noAnswer }
        return Data(payload)
    }

    public static func join(_ planes: inout [[Float]], sampleRate: Double) throws -> Data {
        let frames = planes.first?.count ?? 0
        var payload = [UInt8]("TGA1".utf8) + [1, 0, UInt8(planes.count), 0]
        payload.reserveCapacity(16 + 4 * planes.count * frames)
        payload.append(littleEndian: UInt32(sampleRate))
        payload.append(littleEndian: UInt32(frames))
        while !planes.isEmpty {
            for sample in planes.removeFirst() { payload.append(littleEndian: (sample.isFinite ? min(4, max(-4, sample)) : 0).bitPattern) }
        }
        var verdict: UInt8 = 0
        guard telegram_sound_check(0, payload, payload.count, &verdict, 1) == TELEGRAM_RUST_DONE else { throw AudioDecodeFailure.noAnswer }
        if verdict > 0 { throw AudioDecodeFailure(rawValue: verdict) ?? .noAnswer }
        return Data(payload)
    }

    public static func container(_ data: Data, fileExtension: String) throws -> UInt8 {
        let request = try request(data, fileExtension)
        var kind: UInt8 = 0
        _ = telegram_sound_check(1, request, request.count, &kind, 1)
        if let failure = AudioDecodeFailure(rawValue: kind) { throw failure }
        return kind
    }

    private static func request(_ data: Data, _ fileExtension: String) throws -> [UInt8] {
        guard fileExtension.utf8.count <= 8 else { throw AudioDecodeFailure.unsupported }
        return [UInt8(fileExtension.utf8.count)] + fileExtension.utf8 + data
    }
}
