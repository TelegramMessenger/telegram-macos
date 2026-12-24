import Foundation
import PlatformServices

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
        var rest = part[...]
        func number() -> Int32? {
            guard rest.count >= 4 else { return nil }
            defer { rest = rest.dropFirst(4) }
            return Int32(bitPattern: rest.prefix(4).reversed().reduce(0) { $0 << 8 | UInt32($1) })
        }
        func text() -> String? {
            guard let first = rest.popFirst() else { return nil }
            var (count, head) = (Int(first), 1)
            if first == 254 {
                guard rest.count >= 3 else { return nil }
                (count, head) = (rest.prefix(3).reversed().reduce(0) { $0 << 8 | Int($1) }, 4)
                rest = rest.dropFirst(3)
            }
            guard rest.count >= count else { return nil }
            defer { rest = rest.dropFirst(count + (4 - (head + count) % 4) % 4) }
            return String(data: rest.prefix(count), encoding: .utf8)
        }
        guard number() == Int32(bitPattern: 0xa12e_810d), let container = text(), container.utf8.count <= 32, number() != nil, let events = number(), events > 0,
              let offset = number(), offset >= 0, text() != nil, let rotation = number(), number() != nil, rest.count > Int(offset) else { return nil }
        (self.container, self.rotation, slice) = (container, rotation, rest.dropFirst(Int(offset)))
    }
}

public extension IsolatedOperationID {
    static let callSound = IsolatedOperationID(rawValue: 1)
    static let callFilm = IsolatedOperationID(rawValue: 2)
}

public extension IsolatedHelper {
    static let callParts = IsolatedHelper(name: "CallPartsService", operations: [
        IsolatedOperation(id: .callSound, maximumRequestBytes: 4 << 20, maximumReplyBytes: 8 << 20, timeLimit: 2, validateRequest: { !$0.isEmpty }, validateReply: { reply, _ in CallSound(reply) != nil }),
        IsolatedOperation(id: .callFilm, maximumRequestBytes: 32 << 20, maximumReplyBytes: 40 << 20, timeLimit: 2, validateRequest: { CallPartHeader($0) != nil }, validateReply: { reply, _ in CallFilm(reply) != nil }),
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
