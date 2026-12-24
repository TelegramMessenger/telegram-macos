import Foundation
import PlatformServices

struct LinuxH264Stream {
    private static let baselineProfile: UInt8 = 66
    private static let maximumFrameBytes = 24 << 20
    private var configuration: Data?

    mutating func output(_ packet: LinuxH264Packet, at time: Int64) -> PlatformH264Output? {
        guard case let .nalUnits(units) = packet else { return .dropped }
        var sequence: Data?, picture: Data?, key: Bool?
        var video = Data()
        for unit in units {
            guard let first = unit.first, first & 0x80 == 0, unit.count > 1 else { return nil }
            let kind = first & 31
            switch kind {
            case 7:
                guard sequence == nil else { return nil }
                sequence = unit
            case 8:
                guard picture == nil else { return nil }
                picture = unit
            case 9: continue
            case 1, 5, 6:
                if kind != 6 {
                    guard key == nil || key == (kind == 5) else { return nil }
                    key = kind == 5
                }
                guard unit.count <= Self.maximumFrameBytes - 4 - video.count else { return nil }
                video.append(contentsOf: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: unit.count >> $0) })
                video.append(unit)
            default: return nil
            }
        }
        guard let key, configuration != nil || key else { return nil }
        if sequence != nil || picture != nil {
            guard let sequence, let picture, sequence.count > 4, sequence.count <= UInt16.max, picture.count <= UInt16.max,
                  sequence.dropFirst().first == Self.baselineProfile else { return nil }
            var header = Data([1])
            header.append(sequence.dropFirst().prefix(3))
            header.append(contentsOf: [0xff, 0xe1])
            func append(_ unit: Data) {
                header.append(UInt8(unit.count >> 8))
                header.append(UInt8(unit.count & 255))
                header.append(unit)
            }
            append(sequence)
            header.append(1)
            append(picture)
            guard configuration == nil || configuration == header else { return nil }
            configuration = header
        }
        guard let configuration else { return nil }
        return .frame(PlatformH264Frame(data: video, decoderConfiguration: configuration, presentationTime: time, duration: nil, isKeyFrame: key))
    }
}
