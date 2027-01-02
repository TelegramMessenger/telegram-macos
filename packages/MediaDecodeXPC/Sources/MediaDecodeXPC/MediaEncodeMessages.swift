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

    public static let maximumBytes = PlatformVideoFrame.bytes(width: 3840, height: 2160)

    static func fits(_ width: Int32, _ height: Int32) -> Bool {
        width > 0 && height > 0 && PlatformH264EncoderConfiguration.size(nearest: Int(width), Int(height)) == (Int(width), Int(height))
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
