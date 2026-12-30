import Foundation
import TelegramRust

public extension String {
    var sortedMarks: String {
        var run = 0
        let hasLongRun = unicodeScalars.contains { scalar in
            run = scalar.value < 0x300 || scalar.properties.canonicalCombiningClass.rawValue == 0 ? 0 : run + 1
            return run == 5
        }
        return hasLongRun ? readable(hiding: []) : self
    }

    func concealingSpoilers(_ ranges: [Range<Int>]) -> String {
        guard !ranges.isEmpty, !isEmpty else { return self }
        return readable(hiding: ranges)
    }

    private func readable(hiding ranges: [Range<Int>]) -> String {
        var input: [UInt8] = []
        input.reserveCapacity(ranges.count * 16 + utf8.count)
        for range in ranges {
            input.append(littleEndian: Int64(range.lowerBound))
            input.append(littleEndian: Int64(range.upperBound))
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
