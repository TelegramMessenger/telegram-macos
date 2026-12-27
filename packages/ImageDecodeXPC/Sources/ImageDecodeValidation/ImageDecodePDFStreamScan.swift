import Foundation
import TelegramRust

public struct ImageDecodePDFStreamScan {
    public enum Filter: Equatable { case none, flate, other }
    public struct Structure: Equatable { public let start: Int, filter: Filter, length: Int? }

    public static let hiddenFilter = "FilteX"

    public private(set) var hidden: Data
    public private(set) var structures: [Structure] = []
    private var filterNames: [Int] = []

    public static func hidesFilter(in data: Data) -> Bool {
        let input = Array(data)
        var none: [UInt8] = []
        return telegram_images_pdf_hides_filter(0, input, input.count, &none, 0) == TELEGRAM_RUST_DONE
    }

    public static func encodedBytes(_ structure: Structure, in data: Data) -> Int {
        let rest = data.count - structure.start
        guard let length = structure.length, let end = data.range(of: Data("endstream".utf8), in: structure.start ..< data.count) else { return rest }
        return min(rest, max(length, end.lowerBound - structure.start))
    }

    public func hides(within range: Range<Int>) -> Bool {
        var low = 0, high = filterNames.count
        while low < high {
            let middle = (low + high) / 2
            if filterNames[middle] < range.lowerBound { low = middle + 1 } else { high = middle }
        }
        return low < filterNames.count && filterNames[low] < range.upperBound
    }

    public init?(_ data: Data) {
        var bytes = Array(data)
        guard let raw = telegram_images_pdf_stream_scan(0, bytes, bytes.count).bytes, raw.count >= 16 else { return nil }
        let structureCount = Int(ImageDecodeBytes.u64(raw, 0))
        let nameCount = Int(ImageDecodeBytes.u64(raw, 8))
        guard structureCount >= 0, nameCount >= 0, raw.count == 16 + structureCount * 24 + nameCount * 8 else { return nil }
        var offset = 16
        structures.reserveCapacity(structureCount)
        for _ in 0 ..< structureCount {
            let start = Int(ImageDecodeBytes.u64(raw, offset))
            let flags = ImageDecodeBytes.u64(raw, offset + 8)
            let rawLength = ImageDecodeBytes.i64(raw, offset + 16)
            let filter: Filter
            switch flags & 3 {
            case 0: filter = .none
            case 1: filter = .flate
            case 2: filter = .other
            default: return nil
            }
            structures.append(Structure(start: start, filter: filter, length: flags & (1 << 8) != 0 ? rawLength : nil))
            offset += 24
        }
        filterNames.reserveCapacity(nameCount)
        for _ in 0 ..< nameCount {
            let name = Int(ImageDecodeBytes.u64(raw, offset))
            guard name >= 0, name + 5 < bytes.count else { return nil }
            filterNames.append(name)
            bytes[name + 5] = UInt8(ascii: "X")
            offset += 8
        }
        hidden = Data(bytes)
    }
}
