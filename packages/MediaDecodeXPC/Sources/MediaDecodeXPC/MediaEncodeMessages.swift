import Foundation
import MediaDecodeValidation
import PlatformServices

public enum MediaEncodeFormat: Equatable {
    public struct Pictures: Equatable {
        public let width, height, thousandthsOfFrameRate, keyFrameInterval, timescale, bitRate: Int32
        public let isBT601, isFullRange: Bool

        public var byteCount: Int { PlatformVideoFrame.bytes(width: Int(width), height: Int(height)) }
    }

    public struct Sounds: Equatable {
        public let inputRate, inputChannels, rate, channels, bitRate: Int32
    }

    case pictures(Pictures)
    case sounds(Sounds)

    static let longestEdge: Int32 = 3840
    static let shortEdges: ClosedRange<Int32> = 16 ... 2160
    static let soundRates: ClosedRange<Int32> = 8000 ... 192_000
    public static let maximumBytes = PlatformVideoFrame.bytes(width: 3840, height: 2160)

    func write(to writer: inout IsolatedWriter) {
        switch self {
        case let .pictures(format):
            writer.put(true)
            for value in [format.width, format.height, format.thousandthsOfFrameRate, format.keyFrameInterval, format.timescale, format.bitRate] { writer.put(value) }
            for value in [format.isBT601, format.isFullRange] { writer.put(value) }
        case let .sounds(format):
            writer.put(false)
            for value in [format.inputRate, format.inputChannels, format.rate, format.channels, format.bitRate] { writer.put(value) }
        }
    }

    init(_ reader: inout IsolatedReader) throws {
        func positive(_ reader: inout IsolatedReader) throws -> Int32 { try reader.integer(in: 1 ... Int32.max) }
        guard try reader.bool() else {
            self = try .sounds(Sounds(inputRate: reader.integer(in: Self.soundRates), inputChannels: reader.integer(in: 1 ... 2), rate: reader.integer(in: Self.soundRates),
                                      channels: reader.integer(in: 1 ... 2), bitRate: positive(&reader)))
            return
        }
        let format = try Pictures(width: positive(&reader), height: positive(&reader), thousandthsOfFrameRate: reader.integer(in: 1000 ... 240_000), keyFrameInterval: positive(&reader),
                                  timescale: positive(&reader), bitRate: positive(&reader), isBT601: reader.bool(), isFullRange: reader.bool())
        try reader.check(Self.fits(format.width, format.height))
        self = .pictures(format)
    }

    static func fits(_ width: Int32, _ height: Int32) -> Bool {
        width % 2 == 0 && height % 2 == 0 && shortEdges.contains(min(width, height)) && max(width, height) <= longestEdge
    }
}

public struct MediaEncodePacket: Equatable {
    public let data: Data
    public let time: Int64
    public let isKeyFrame: Bool

    public init(data: Data, time: Int64 = 0, isKeyFrame: Bool = false) { (self.data, self.time, self.isKeyFrame) = (data, time, isKeyFrame) }
}

public extension MediaDecodeReply {
    private static let maximumPackets = 4096

    init(packets: [MediaEncodePacket]) {
        var writer = IsolatedWriter(capacity: packets.reduce(8) { $0 + $1.data.count + 16 })
        writer.put(packets) { writer, packet in
            writer.put(packet.time)
            writer.put(packet.isKeyFrame)
            writer.put(packet.data)
        }
        self.init(.encoded, bytes: writer.data)
    }

    var packets: [MediaEncodePacket]? {
        guard status == .encoded else { return nil }
        return IsolatedReader.read(bytes) { reader in
            try reader.array(maximum: Self.maximumPackets) { reader in
                let time: Int64 = try reader.integer(), isKeyFrame = try reader.bool()
                return MediaEncodePacket(data: try reader.bytes(maximum: MediaDecodeLimits.maximumArtworkBytes), time: time, isKeyFrame: isKeyFrame)
            }
        }
    }
}
