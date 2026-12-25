enum PhoneNumberScanner {
    private struct Candidate {
        var hasPlus = false
        var parenthesized: Int?
        var groups: [Range<Int>] = []
        var separators: [UInt16] = []
        var end = 0
    }

    private static let maximumGroups = 9
    private static let countryCodes = Set("""
    1 7 20 27 30 31 32 33 34 36 39 40 41 43 44 45 46 47 48 49 51 52 53 54 55 56 57 58 60 61 62 63 64 65 66 81 82 84 86 90 91 92 93 94 95 98 \
    211 212 213 216 218 220 221 222 223 224 225 226 227 228 229 230 231 232 233 234 235 236 237 238 239 240 241 242 243 244 245 246 247 248 249 \
    250 251 252 253 254 255 256 257 258 260 261 262 263 264 265 266 267 268 269 290 291 297 298 299 350 351 352 353 354 355 356 357 358 359 \
    370 371 372 373 374 375 376 377 378 380 381 382 383 385 386 387 389 420 421 423 500 501 502 503 504 505 506 507 508 509 590 591 592 593 594 \
    595 596 597 598 599 670 672 673 674 675 676 677 678 679 680 681 682 683 685 686 687 688 689 690 691 692 800 808 850 852 853 855 856 870 878 \
    880 881 882 883 886 888 960 961 962 963 964 965 966 967 968 970 971 972 973 974 975 976 977 979 992 993 994 995 996 998
    """.split(separator: " ").compactMap { Int($0) })
    private static let nationalLengths = [
        1: 10 ... 10, 7: 10 ... 10, 33: 9 ... 9, 34: 9 ... 9, 48: 9 ... 9, 86: 10 ... 11, 90: 10 ... 10, 91: 10 ... 10,
        374: 8 ... 8, 375: 9 ... 9, 380: 9 ... 9, 992: 9 ... 9, 993: 8 ... 8, 994: 9 ... 9, 995: 9 ... 9, 996: 9 ... 9, 998: 9 ... 9,
    ]

    static func ranges(in text: String) -> [Range<Int>] {
        let units = Array(text.utf16)
        var found: [Range<Int>] = []
        var cursor = 0
        while cursor < units.count {
            guard isDigit(units[cursor]) || units[cursor] == 0x2B || units[cursor] == 0x28,
                  let candidate = candidate(units, from: cursor), candidate.groups.count > 1 || candidate.parenthesized == nil else {
                cursor += 1
                continue
            }
            if startsCleanly(units, at: cursor), let end = numberEnd(units, candidate) {
                found.append(cursor ..< end)
                cursor = end
            } else {
                cursor = candidate.end
            }
        }
        return found
    }

    private static func candidate(_ units: [UInt16], from start: Int) -> Candidate? {
        var candidate = Candidate()
        var cursor = start
        if units[cursor] == 0x2B {
            candidate.hasPlus = true
            cursor += 1
            if cursor < units.count, isSpace(units[cursor]) { cursor += 1 }
        }
        while cursor < units.count {
            var separator: UInt16 = 0
            var next = cursor
            if !candidate.groups.isEmpty, isSeparator(units[next]) {
                separator = units[next]
                next += 1
            }
            let opens = next < units.count && units[next] == 0x28
            if opens {
                guard candidate.parenthesized == nil else { break }
                next += 1
            }
            let digits = next
            while next < units.count, isDigit(units[next]) { next += 1 }
            guard next > digits else { break }
            if opens {
                guard next < units.count, units[next] == 0x29 else { break }
                candidate.parenthesized = candidate.groups.count
                next += 1
            }
            if !candidate.groups.isEmpty { candidate.separators.append(separator) }
            candidate.groups.append(digits ..< (opens ? next - 1 : next))
            cursor = next
            candidate.end = next
        }
        return candidate.groups.isEmpty ? nil : candidate
    }

    private static func numberEnd(_ units: [UInt16], _ candidate: Candidate) -> Int? {
        let count = candidate.groups.count
        if candidate.hasPlus {
            let hasTrunkZero = candidate.parenthesized == 1 && units[candidate.groups[1]].elementsEqual([0x30])
            for kept in stride(from: min(count, maximumGroups), to: 0, by: -1) {
                let isWhole = kept == count
                guard isWhole || isSpace(candidate.separators[kept - 1]) else { continue }
                let end = isWhole ? candidate.end : candidate.groups[kept - 1].upperBound + (candidate.parenthesized == kept - 1 ? 1 : 0)
                var number = digits(units, candidate.groups[..<kept])
                if hasTrunkZero, kept > 1 { number.remove(at: candidate.groups[0].count) }
                if isInternational(number), !isWhole || endsCleanly(units, at: end) { return end }
            }
            return nil
        }
        guard count <= maximumGroups, endsCleanly(units, at: candidate.end), isNational(units, candidate) else { return nil }
        return candidate.end
    }

    private static func isInternational(_ digits: [Int]) -> Bool {
        guard (8 ... 15).contains(digits.count) else { return false }
        var code = 0
        for length in 1 ... 3 {
            code = code * 10 + digits[length - 1]
            guard countryCodes.contains(code) else { continue }
            let national = digits.count - length
            guard code != 1 || (digits[1] >= 2 && digits.count > 4 && digits[4] >= 2) else { return false }
            return nationalLengths[code].map { $0.contains(national) } ?? (national >= 5)
        }
        return false
    }

    private static func isNational(_ units: [UInt16], _ candidate: Candidate) -> Bool {
        let digits = digits(units, candidate.groups[...])
        let sizes = candidate.groups.map(\.count)
        guard sizes.count > 1 else { return digits.count == 11 && digits[0] == 8 && (digits[1] == 9 || digits[1 ... 3] == [8, 0, 0]) }
        guard Set(candidate.separators.dropFirst(sizes[0] == 1 ? 1 : 0).filter { $0 != 0 }).count < 3 else { return false }
        if digits[0] == 0, digits[1 ..< min(3, digits.count)].first == 0 {
            return sizes[0] > 1 && sizes != [4, 4, 4, 4] && isInternational(Array(digits.dropFirst(2)))
        }
        let area = candidate.parenthesized
        if Array(sizes.suffix(3)) == [3, 3, 4], sizes.count == 3 || (sizes.count == 4 && sizes[0] == 1 && digits[0] == 1) {
            let first = sizes.count - 3
            return (area ?? first) == first && digits[first] >= 2 && digits[first + 3] >= 2
        }
        if digits[0] == 8, sizes[0] == 1, digits.count == 11, sizes[1] >= 3, (area ?? 1) == 1 {
            return [3, 4, 8, 9].contains(digits[1]) && sizes.dropFirst(2).allSatisfy { $0 > 1 }
        }
        guard (area ?? 0) == 0 else { return false }
        if digits[0] == 0 {
            guard (10 ... 11).contains(digits.count), sizes[0] <= 5, sizes[0] > 1, sizes.dropFirst().allSatisfy({ $0 > 1 }) else { return false }
            return sizes.count > 2 ? Array(sizes.prefix(3)) != [2, 2, 4] : area == 0
        }
        return area == 0 && (2 ... 3).contains(sizes[0]) && Array(sizes.dropFirst()) == [3, 2, 2]
    }

    private static func digits(_ units: [UInt16], _ groups: ArraySlice<Range<Int>>) -> [Int] {
        groups.flatMap { units[$0].map { Int($0) - 0x30 } }
    }

    private static func startsCleanly(_ units: [UInt16], at start: Int) -> Bool {
        guard start > 0 else { return true }
        let previous = units[start - 1]
        if previous == 0x3A || previous == 0x2C || previous == 0x2E {
            return start < 2 || !isDigit(units[start - 2])
        }
        return !isAttached(units, at: start - 1, backwards: true)
    }

    private static func endsCleanly(_ units: [UInt16], at end: Int) -> Bool {
        guard end < units.count else { return true }
        if units[end] == 0x3A || units[end] == 0x2C || isSeparator(units[end]) {
            return isSpace(units[end]) || end + 1 == units.count || !isDigit(units[end + 1])
        }
        return units[end] == 0x2F || !isAttached(units, at: end, backwards: false)
    }

    private static func isAttached(_ units: [UInt16], at index: Int, backwards: Bool) -> Bool {
        let unit = units[index]
        if unit < 0x80 {
            return isDigit(unit) || (unit | 0x20 >= 0x61 && unit | 0x20 <= 0x7A) || "#$%&*+-/=@\\_^~".utf16.contains(unit)
        }
        let decoded = UTF16.isLeadSurrogate(unit) && index + 1 < units.count ? [unit, units[index + 1]]
            : backwards && UTF16.isTrailSurrogate(unit) && index > 0 ? [units[index - 1], unit] : [unit]
        guard let scalar = String(decoding: decoded, as: UTF16.self).unicodeScalars.first else { return false }
        let category = scalar.properties.generalCategory
        return category == .currencySymbol || category == .decimalNumber || (scalar.properties.isAlphabetic && !scalar.properties.isIdeographic)
    }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 0x30 && unit <= 0x39 }

    private static func isSpace(_ unit: UInt16) -> Bool { unit == 0x20 || unit == 0xA0 || unit == 0x2009 || unit == 0x202F }

    private static func isSeparator(_ unit: UInt16) -> Bool {
        isSpace(unit) || unit == 0x2D || unit == 0x2E || (unit >= 0x2010 && unit <= 0x2013)
    }
}
