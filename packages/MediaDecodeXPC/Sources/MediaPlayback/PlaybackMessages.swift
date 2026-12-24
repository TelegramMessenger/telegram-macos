import Foundation
import PlatformServices

public struct PlaybackInfo: Equatable {
    public let width: Int
    public let height: Int
    public let duration: Int64
    public let hasAudio: Bool
    public let look: PlatformVideoFrame.Look?

    public var hasPicture: Bool { width > 0 }
    public var frameBytes: Int { look == nil ? width * height * 4 : PlatformVideoFrame.bytes(width: width, height: height) }
}

public struct PlaybackFrame {
    public let start: Int64
    public let pixels: [UInt8]

    public init(start: Int64, pixels: [UInt8]) { (self.start, self.pixels) = (start, pixels) }
}

public struct PlaybackSound {
    public let start: Int64
    public let ended: Bool
    public let rate: Int
    public let channels: Int
    public let samples: [Int16]

    public var end: Int64 { start + Int64(samples.count / channels) * 1_000_000 / Int64(rate) }
}

struct PlaybackRequest {
    enum Command: Int64 {
        case open = 1, provide, info, frames, sound, close, probe
    }

    static let maximumBytes = 2 << 20
    static let maximumEdge = 1280
    private static let headerBytes = 16

    let command: Command
    let body: Data

    init(_ command: Command, _ id: Int64, _ words: [Int64] = [], _ shorts: [Int32] = [], bytes: Data = Data()) {
        self.command = command
        var body = Data(capacity: Self.headerBytes + words.count * 8 + shorts.count * 4 + bytes.count)
        for word in [command.rawValue, id] + words { body.append(contentsOf: Self.bytes(UInt64(bitPattern: word), 8)) }
        for short in shorts { body.append(contentsOf: Self.bytes(UInt64(UInt32(bitPattern: short)), 4)) }
        body.append(bytes)
        self.body = body
    }

    private static func bytes(_ value: UInt64, _ count: Int) -> [UInt8] { (0 ..< count).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) } }

    static func isValid(_ body: Data, reply: Data? = nil) -> Bool {
        var reader = PlaybackReader(body.prefix(headerBytes + 8))
        guard let command = reader.word().flatMap(Command.init(rawValue:)), let id = reader.word() else { return false }
        guard command == .probe else { return reply.map { PlaybackReply($0) != nil } ?? true }
        guard id > 0, body.count == headerBytes + 8, let size = reader.word(), VideoProbe.fileSizes.contains(size) else { return false }
        guard let reply else { return true }
        guard reply.count <= VideoPreview.maximumReplyBytes, let result = PlaybackReply(reply) else { return false }
        switch result {
        case let .missing(range): return range.upperBound <= size
        case let .done(preview): return VideoPreview(preview) != nil
        }
    }
}

struct PlaybackReader {
    private(set) var rest: Data

    init(_ data: Data) { rest = data }

    mutating func word() -> Int64? {
        guard rest.count >= 8 else { return nil }
        let value = rest.prefix(8).reversed().reduce(UInt64.zero) { $0 << 8 | UInt64($1) }
        rest = rest.dropFirst(8)
        return Int64(exactly: value)
    }

    mutating func words(_ count: Int) -> [Int64]? {
        var words: [Int64] = []
        for _ in 0 ..< count {
            guard let word = word() else { return nil }
            words.append(word)
        }
        return words
    }
}

enum PlaybackReply {
    static let maximumBytes = 26 << 20

    case done(PlaybackReader)
    case missing(Range<Int64>)

    init?(_ data: Data) {
        var reader = PlaybackReader(data)
        switch reader.word() {
        case 0: self = .done(reader)
        case 1:
            guard let range = reader.words(2), range[1] > 0, range[1] <= PlaybackRequest.maximumBytes, reader.rest.isEmpty, range[0] <= Int64.max - range[1] else { return nil }
            self = .missing(range[0] ..< range[0] + range[1])
        default: return nil
        }
    }
}

extension PlaybackInfo {
    init?(_ reader: PlaybackReader, edge: Int) {
        var reader = reader
        guard let words = reader.words(5), reader.rest.isEmpty, (0 ... Int64(edge)).contains(words[0]), (0 ... Int64(edge)).contains(words[1]), (words[0] == 0) == (words[1] == 0),
              (0 ... 1).contains(words[3]), words[0] > 0 || words[3] == 1, words[2] <= 7 * 86_400_000_000,
              words[4] == 0 || (0 ..< 32).contains(words[4]) && words[4] & 1 == 1 && words[0] > 0 else { return nil }
        let look = PlatformVideoFrame.Look(matrix: words[4] & 2 == 0 ? .bt601 : .bt709, isFullRange: words[4] & 4 != 0, turn: PlatformVideoFrame.Turn(rawValue: UInt32(words[4] >> 3)) ?? .none)
        self.init(width: Int(words[0]), height: Int(words[1]), duration: words[2], hasAudio: words[3] == 1, look: words[4] == 0 ? nil : look)
    }

    func frames(_ reader: PlaybackReader) -> (frames: [PlaybackFrame], ended: Bool)? {
        var reader = reader
        let size = frameBytes
        guard let head = reader.words(2), (0 ... 1).contains(head[0]), (0 ... 32).contains(head[1]), let starts = reader.words(Int(head[1])), reader.rest.count == starts.count * size,
              zip(starts, starts.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        let pixels = reader.rest
        return (starts.enumerated().map { index, start in
            let from = pixels.startIndex + index * size
            return PlaybackFrame(start: start, pixels: Array(pixels[from ..< from + size]))
        }, head[0] == 1)
    }
}

extension PlaybackSound {
    init?(_ reader: PlaybackReader) {
        var reader = reader
        guard let head = reader.words(4), (0 ... 1).contains(head[1]), (4000 ... 192_000).contains(head[2]), (1 ... 2).contains(head[3]), reader.rest.count % Int(head[3] * 2) == 0 else { return nil }
        let bytes = Array(reader.rest)
        let samples = stride(from: 0, to: bytes.count, by: 2).map { Int16(bitPattern: UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8) }
        self.init(start: head[0], ended: head[1] == 1, rate: Int(head[2]), channels: Int(head[3]), samples: samples)
    }
}

public extension IsolatedOperationID {
    static let mediaPlayback = IsolatedOperationID(rawValue: 1)
}

public extension IsolatedOperation {
    static let mediaPlayback = IsolatedOperation(id: .mediaPlayback, maximumRequestBytes: PlaybackRequest.maximumBytes + 64, maximumReplyBytes: PlaybackReply.maximumBytes, timeLimit: 10,
                                                 validateRequest: { PlaybackRequest.isValid($0) }, validateReply: { PlaybackRequest.isValid($1, reply: $0) })
}

public extension IsolatedHelper {
    static let mediaPlayback = IsolatedHelper(name: "MediaPlaybackHelper", operations: [.mediaPlayback, .mediaFiles])
}
