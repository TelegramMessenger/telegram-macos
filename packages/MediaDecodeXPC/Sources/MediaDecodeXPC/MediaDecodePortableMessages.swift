import Foundation
import MediaDecodeValidation
import PlatformServices

public extension MediaDecodeNeed {
    func fits(_ size: Int64) -> Bool {
        size > 0 && size <= MediaDecodeLimits.maximumInputBytes && offset >= 0 && offset < size
            && (1 ... Self.maximumBytes).contains(count) && count <= size - offset
    }
}

public struct MediaDecodePlanes {
    public struct Color: Equatable {
        public let matrix: Int64
        public let primaries: Int64
        public let transfer: Int64
        public let fullRange: Bool

        public init?(matrix: Int64, primaries: Int64, transfer: Int64, fullRange: Bool) {
            guard (0 ... 3).contains(matrix), (0 ... 3).contains(primaries), (0 ... 4).contains(transfer) else { return nil }
            self.matrix = matrix
            self.primaries = primaries
            self.transfer = transfer
            self.fullRange = fullRange
        }
    }

    public let color: Color
    public let layout: [MediaDecodePlane]
    public let bytes: [Data]

    private static func layout(width: Int, height: Int, alpha: Bool, tenBit: Bool) -> [MediaDecodePlane]? {
        guard MediaDecodeLimits.validDimensions(width: width, height: height), !(tenBit && alpha) else { return nil }
        let sample = tenBit ? 2 : 1
        var planes: [MediaDecodePlane] = []
        var offset = 0
        for index in 0 ..< (alpha ? 3 : 2) {
            let columns = index == 1 ? (width + 1) / 2 : width
            let rows = index == 1 ? (height + 1) / 2 : height
            let element = index == 1 ? sample * 2 : sample
            let stride = columns * element
            planes.append(MediaDecodePlane(width: columns, height: rows, bytesPerRow: stride, bytesPerElement: element, offset: offset))
            offset += rows * stride
        }
        guard offset <= IsolatedFrame.maximumPayloadBytes - 512,
              MediaDecodeLimits.validPlanes(planes, width: width, height: height, alpha: alpha, bytesPerSample: sample, allocationSize: offset) else { return nil }
        return planes
    }

    public init?(width: Int, height: Int, alpha: Bool, tenBit: Bool, color: Color, copy: (Int, MediaDecodePlane) -> Data?) {
        guard let layout = Self.layout(width: width, height: height, alpha: alpha, tenBit: tenBit) else { return nil }
        var bytes: [Data] = []
        for (index, plane) in layout.enumerated() {
            guard let part = copy(index, plane), part.count == plane.bytesPerRow * plane.height else { return nil }
            bytes.append(part)
        }
        self.color = color
        self.layout = layout
        self.bytes = bytes
    }

    fileprivate func write(to writer: inout IsolatedWriter, picture: Bool) {
        if picture {
            writer.put(UInt8(color.matrix))
            writer.put(UInt8(color.primaries))
            writer.put(UInt8(color.transfer))
            writer.put(color.fullRange)
        }
        writer.put(UInt32(layout[0].width))
        writer.put(UInt32(layout[0].height))
        writer.put(layout.count == 3)
        writer.put(layout[0].bytesPerElement == 2)
        for plane in bytes { writer.put(plane) }
    }

    fileprivate static func read(_ reader: inout IsolatedReader, reply: MediaDecodeReply) throws -> MediaDecodePlanes {
        let color: Color?
        if reply.status == .picture {
            color = try Color(matrix: Int64(reader.integer(in: UInt8(0) ... 3)), primaries: Int64(reader.integer(in: UInt8(0) ... 3)),
                              transfer: Int64(reader.integer(in: UInt8(0) ... 4)), fullRange: reader.bool())
        } else {
            let words = reply.values
            color = Color(matrix: words[4], primaries: words[5], transfer: words[6], fullRange: words[7] == 1)
        }
        guard let color else { throw IsolatedFailureCode.malformedInput }
        let side = UInt32(1) ... UInt32(MediaDecodeLimits.maximumSide)
        let width = try Int(reader.integer(in: side)), height = try Int(reader.integer(in: side))
        guard let planes = try MediaDecodePlanes(width: width, height: height, alpha: reader.bool(), tenBit: reader.bool(), color: color, copy: { _, plane in
            try? reader.slice(maximum: plane.bytesPerRow * plane.height)
        }) else { throw IsolatedFailureCode.malformedInput }
        return planes
    }
}

public struct MediaDecodePortableReply {
    public let reply: MediaDecodeReply
    public let pixels: MediaDecodePlanes?

    public init(_ reply: MediaDecodeReply, pixels: MediaDecodePlanes? = nil) {
        self.reply = reply
        self.pixels = pixels
    }

    public var data: Data {
        var writer = IsolatedWriter(capacity: (pixels?.bytes.reduce(0) { $0 + $1.count } ?? 0) + reply.bytes.count + 512)
        writer.put(reply.data)
        pixels?.write(to: &writer, picture: reply.status == .picture)
        return writer.data
    }

    public init?(_ data: Data, for kind: MediaDecodeCommand.Kind) {
        guard let answer = IsolatedReader.read(data, { reader -> Self in
            guard let reply = try MediaDecodeReply(reader.slice(maximum: MediaDecodeReply.maximumBytes)),
                  reply.answersPortable(kind) else { throw IsolatedFailureCode.malformedInput }
            let words = reply.values
            switch reply.status {
            case .facts:
                if words.count == 7 {
                    try reader.check(MediaDecodeTiming(values: words) != nil
                        && [1, 2, 4, 5].allSatisfy { abs(MediaDecodeWire.double(words[$0])) <= Double(MediaDecodeLimits.maximumTimeSeconds) }
                        && (words[0] == 1 || (words[1] == 0 && words[2] == 0))
                        && (words[3] == 1 || (words[4] == 0 && words[5] == 0 && words[6] == 0)))
                } else {
                    try reader.check(MediaDecodeMetadata(values: words, title: reply.title, performer: reply.performer) != nil
                        && words[6] == 0 && words[7] + words[8] > 0
                        && (words[7] == 1 || (words[3] == 0 && words[4] == 0 && words[5] == 0))
                        && (words[8] == 1 || (words[1] == 0 && words[2] == 0)))
                }
            case .opened:
                try reader.check(words.isEmpty && MediaDecodeInfo(wire: MediaDecodeWire.encode(reply.info)) != nil)
            case .frame:
                try reader.check(MediaDecodeLimits.acceptsTime(value: words[0], timescale: words[2]) && words[1] >= 0
                    && MediaDecodeLimits.acceptsTime(value: words[1], timescale: words[2]) && words[3] > 0 && words[3] < Int64.max
                    && (0 ... 1).contains(words[7]) && words[8] == 0)
            case .picture:
                let width = MediaDecodeWire.double(words[1]), height = MediaDecodeWire.double(words[2])
                try reader.check(words[0] == 0 && width > 0 && width <= 131072 && height > 0 && height <= 131072)
            case .audio:
                try reader.check(reply.need == nil && (1 ... Int64(MediaDecodeAudioBatch.maximumCount)).contains(words[0]) && (0 ... 1).contains(words[1]))
            default: break
            }
            return try Self(reply, pixels: reply.carriesSurface ? MediaDecodePlanes.read(&reader, reply: reply) : nil)
        }) else { return nil }
        self = answer
    }
}

private extension MediaDecodeReply {
    func answersPortable(_ kind: MediaDecodeCommand.Kind) -> Bool {
        if kind.takesFile && (status == .waiting || status == .busy) { return answers(.open, surfaces: 0) }
        if kind == .supply && status == .facts { return answers(.timing, surfaces: 0) || answers(.metadata, surfaces: 0) }
        return answers(kind, surfaces: carriesSurface ? 1 : 0)
    }
}

public enum MediaDecodePortableCommand {
    case session(MediaDecodeCommand)
    case probe(stream: Int64, size: Int64, timing: Bool)

    public var kind: MediaDecodeCommand.Kind {
        switch self {
        case let .session(command): return command.kind
        case let .probe(_, _, timing): return timing ? .timing : .metadata
        }
    }

    public var data: Data {
        switch self {
        case let .session(command): return command.data
        case let .probe(stream, size, _):
            var writer = IsolatedWriter()
            writer.put(stream)
            writer.put(size)
            return writer.data
        }
    }

    public init?(_ kind: MediaDecodeCommand.Kind, _ data: Data) {
        if kind.takesFile {
            guard let result = IsolatedReader.read(data, { reader in
                try Self.probe(stream: reader.integer(in: 1 ... Int64.max), size: reader.integer(in: 1 ... MediaDecodeLimits.maximumInputBytes), timing: kind == .timing)
            }) else { return nil }
            self = result
            return
        }
        guard let command = MediaDecodeCommand(kind, data) else { return nil }
        switch command {
        case .timing, .metadata: return nil
        case let .supply(_, offset, bytes?) where !bytes.isEmpty:
            guard MediaDecodeNeed(offset: offset, count: bytes.count).fits(MediaDecodeLimits.maximumInputBytes) else { return nil }
        case let .seek(_, value, timescale, _):
            guard MediaDecodeLimits.acceptsTime(value: value, timescale: Int64(timescale)) else { return nil }
        default: break
        }
        self = .session(command)
    }
}

#if !os(macOS)
public extension IsolatedHelper {
    static let portableMediaDecode = portableMedia(named: "MediaDecodeService")
    static let portableMediaDecodeStandby = portableMedia(named: "MediaDecodeStandbyService")

    private static func portableMedia(named name: String) -> IsolatedHelper {
        let operations = MediaDecodeCommand.Kind.allCases.map { kind in
            IsolatedOperation(id: kind.id, maximumRequestBytes: MediaDecodeCommand.maximumBytes,
                              maximumReplyBytes: [.read, .supply, .firstFrame].contains(kind) ? IsolatedFrame.maximumPayloadBytes : 2 * MediaDecodeLimits.maximumMetadataStringBytes + 512,
                              timeLimit: MediaDecodeLimits.watchdog,
                              validateRequest: { MediaDecodePortableCommand(kind, $0) != nil },
                              validateReply: { data, _ in MediaDecodePortableReply(data, for: kind) != nil })
        }
        var limits = IsolatedLimits()
        limits.maximumRequests = 1024
        limits.startupTime = MediaDecodeLimits.timeout
        return IsolatedHelper(name: name, operations: operations, limits: limits, blamesCrashes: true, completesInOrder: true)
    }
}
#endif
