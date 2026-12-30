import Foundation
import TelegramRust

public extension String {
    var sortedMarks: String {
        guard utf8.count >= 10 else { return self }
        var text = self
        return text.withUTF8 { bytes in
            guard bytes.lazy.filter({ $0 >= 0xCC }).prefix(5).count == 5 else { return self }
            return withUnsafeTemporaryAllocation(of: UInt16.self, capacity: utf16.count) { units in
                guard telegram_message_preview_conceal(0, bytes.baseAddress!, bytes.count, units.baseAddress!, units.count * 2) == TELEGRAM_RUST_DONE else { return self }
                return String(decoding: units, as: UTF16.self)
            }
        }
    }

    func concealingSpoilers(_ ranges: [Range<Int>]) -> String {
        guard !ranges.isEmpty, !isEmpty else { return self }
        var input: [UInt8] = []
        input.reserveCapacity(ranges.count * 16 + utf8.count)
        for bound in ranges.flatMap({ [$0.lowerBound, $0.upperBound] }) { input.append(littleEndian: Int64(bound)) }
        input.append(contentsOf: utf8)
        var units = [UInt16](repeating: 0, count: utf16.count)
        guard telegram_message_preview_conceal(UInt64(ranges.count), input, input.count, &units, units.count * 2) == TELEGRAM_RUST_DONE else { return self }
        return String(decoding: units, as: UTF16.self)
    }

    func spoiler(_ range: NSRange) -> String {
        guard range.location >= 0, range.location != NSNotFound, range.length > 0 else { return self }
        return concealingSpoilers([range.location ..< NSMaxRange(range)])
    }

    var fixed: String { self }
}
