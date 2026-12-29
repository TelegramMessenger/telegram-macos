import Foundation
import PlatformServices
import TelegramRust

public struct CallSound: Equatable {
    public struct Voice: Equatable {
        public let source: UInt32
        public let start: Int
        public let samples: Data
    }

    static let longest = 48_000
    public let milliseconds: Int
    public let videoChannels: [String: Int32]
    public let voices: [Voice]

    public init?(_ answer: Data) {
        guard let sound = IsolatedReader.read(answer, { reader in
            (try Int(reader.integer(in: 0 ... 60_000) as UInt32),
             try reader.array(maximum: 32) { (try $0.string(maximum: 255), try $0.integer(in: 1 ... 32) as Int32) },
             try reader.array(maximum: 256) { reader -> Voice in
                 let source: UInt32 = try reader.integer(), start = Int(try reader.integer(in: 0 ... UInt32(Self.longest)) as UInt32)
                 let samples = try reader.bytes(maximum: (Self.longest - start) * 2)
                 try reader.check(samples.count % 2 == 0)
                 return Voice(source: source, start: start, samples: samples)
             })
        }) else { return nil }
        (milliseconds, voices) = (sound.0, sound.2)
        videoChannels = Dictionary(sound.1, uniquingKeysWith: { first, _ in first })
    }
}

public struct CallFilm: Equatable {
    public enum Codec: UInt8 { case h264 = 1, hevc, vp8, vp9, av1 }

    public struct Frame: Equatable {
        public let microseconds: UInt32
        public let isKey: Bool
        public let bytes: Data
    }

    public let codec: Codec
    public let width, height: Int
    public let rotation: Int32
    public let frames: [Frame]

    public init?(_ answer: Data, rotation: Int32 = 0) {
        guard let film = IsolatedReader.read(answer, { reader in
            (Codec(rawValue: try reader.integer()), try Int(reader.integer(in: 1 ... 4096) as UInt16), try Int(reader.integer(in: 1 ... 4096) as UInt16),
             try reader.array(maximum: 512) { Frame(microseconds: try $0.integer(in: 0 ... 60_000_000), isKey: try $0.bool(), bytes: try $0.bytes(maximum: 8 << 20)) })
        }), let codec = film.0, !film.3.isEmpty else { return nil }
        (self.codec, width, height, frames, self.rotation) = (codec, film.1, film.2, film.3, rotation)
    }
}

public struct CallPartHeader: Equatable {
    public let container: String
    public let rotation: Int32
    public let slice: Data

    public init?(_ part: Data) {
        let start = part.startIndex, end = part.endIndex
        func field(_ i: Int) -> (text: Range<Int>, next: Int)? {
            guard i < end else { return nil }
            let head = part[i] == 254 ? 4 : 1
            guard end - i >= head else { return nil }
            let count = head == 1 ? Int(part[i]) : Int(part[i+1]) | Int(part[i+2]) << 8 | Int(part[i+3]) << 16
            let length = (head + count + 3) & ~3
            return length <= end - i ? (i+head..<i+head+count, i+length) : nil
        }
        guard let name = field(start+4), name.text.count <= 35, let label = field(name.next+12),
              end - label.next >= 8 else { return nil }
        let labelValid = if #available(macOS 15, *) { String(validating: part[label.text], as: UTF8.self) != nil } else { String(data: part[label.text], encoding: .utf8) != nil }
        let bytes = Array(part[start..<name.next+12]) + part[label.next..<label.next+8]
        let media = label.next+8
        var result = [UInt8](repeating: 0, count: 41)
        guard labelValid, telegram_call_part_header(UInt64(end-media), bytes, bytes.count, &result, result.count) == TELEGRAM_RUST_DONE, result[8] <= 32 else { return nil }
        let offset = result.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        (container, rotation, slice) = (String(decoding: result[9..<9+Int(result[8])], as: UTF8.self),
                                        Int32(bitPattern: result[4..<8].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }),
                                        part.dropFirst(media-start+offset))
    }
}

public extension IsolatedOperationID {
    static let callSound = IsolatedOperationID(rawValue: 1)
    static let callFilm = IsolatedOperationID(rawValue: 2)
}

public extension IsolatedHelper {
    static let callParts = IsolatedHelper(name: "CallPartsService", operations: [
        IsolatedOperation(id: .callSound, maximumRequestBytes: 4 << 20, maximumReplyBytes: 8 << 20, timeLimit: 2, validateRequest: { !$0.isEmpty }, validateReply: { reply, _ in if reply.count > 1 << 20 { return CallSound(reply) != nil }; var unused: UInt8 = 0; return telegram_call_sound_validate(0, Array(reply), reply.count, &unused, 0) == TELEGRAM_RUST_DONE }),
        IsolatedOperation(id: .callFilm, maximumRequestBytes: 32 << 20, maximumReplyBytes: 40 << 20, timeLimit: 2, validateRequest: { CallPartHeader($0) != nil }, validateReply: { reply, _ in if reply.count > 2 << 20 || (reply.count > 64 << 10 && reply[reply.startIndex+5] == 0 && reply[reply.startIndex+6] == 0 && reply[reply.startIndex+7] == 0 && reply[reply.startIndex+8] <= 2) { return CallFilm(reply) != nil }; var unused: UInt8 = 0; return telegram_call_film_validate(0, Array(reply), reply.count, &unused, 0) == TELEGRAM_RUST_DONE }),
    ], maximumConcurrentRequests: 2)
}

public enum CallPart: Equatable {
    case sound(CallSound), film(CallFilm)

    public static func read(_ part: Data, isSound: Bool, service: IsolatedService = Platform.current.isolatedService(.callParts), completion: @escaping (CallPart?) -> Void) {
        service.submit(isSound ? .callSound : .callFilm, payload: part, timeout: 5) { result in
            let answer = try? result.get()
            completion(isSound ? answer.flatMap { CallSound($0) }.map(CallPart.sound) : answer.flatMap { CallFilm($0, rotation: CallPartHeader(part)?.rotation ?? 0) }.map(CallPart.film))
        }
    }
}
