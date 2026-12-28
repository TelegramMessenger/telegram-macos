import Foundation
import TelegramRust

public extension String {
    func concealingSpoilers(_ ranges: [Range<Int>]) -> String {
        guard !ranges.isEmpty, !isEmpty else { return self }
        var input: [UInt8] = []
        input.reserveCapacity(ranges.count * 16 + utf8.count)
        for range in ranges {
            let lo = UInt64(bitPattern: Int64(range.lowerBound)), hi = UInt64(bitPattern: Int64(range.upperBound))
            for s in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: lo >> s)) }
            for s in stride(from: 0, to: 64, by: 8) { input.append(UInt8(truncatingIfNeeded: hi >> s)) }
        }
        input.append(contentsOf: utf8)
        var units = [UInt16](repeating: 0, count: utf16.count)
        guard telegram_message_preview_conceal(UInt64(ranges.count), input, input.count, &units, units.count * 2) == TELEGRAM_RUST_DONE else { return self }
        return String(decoding: units, as: UTF16.self)
    }

    func spoiler(_ range: NSRange) -> String {
        guard range.location >= 0, range.location != NSNotFound, range.length > 0 else { return self }
        return concealingSpoilers([range.location ..< NSMaxRange(range)])
    }
}

public extension String {
    var fixed: String {
        let str: String = self
        return str
    }
}
