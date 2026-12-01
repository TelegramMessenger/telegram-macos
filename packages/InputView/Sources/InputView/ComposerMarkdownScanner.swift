import Foundation

struct ComposerMarkdownMatch {
    let range: NSRange
    let groups: [NSRange]

    func range(at index: Int) -> NSRange {
        return index == 0 ? range : groups[index - 1]
    }
}

struct ComposerMarkdownScanner {
    private static let backtick: UInt16 = 0x60
    private static let entities: [[UInt16]] = [[0x60], [0x2A, 0x2A], [0x5F, 0x5F], [0x7E, 0x7E], [0x7C, 0x7C]]
    private static let missing = NSRange(location: NSNotFound, length: 0)

    private let units: [UInt16]
    private let length: Int
    private let fenceClosers: [Int]
    private let inlineClosers: [[Int]]
    private let newlines: [Int]

    init(_ string: NSString) {
        let length = string.length
        var units = [UInt16](repeating: 0, count: length)
        if length > 0 {
            string.getCharacters(&units, range: NSRange(location: 0, length: length))
        }
        self.length = length
        self.units = units

        var fenceClosers = [Int](repeating: length, count: length + 1)
        var newlines = [Int](repeating: length, count: length + 1)
        var inlineClosers = Array(repeating: [Int](repeating: length, count: length + 1), count: Self.entities.count)
        var index = length - 1
        while index >= 0 {
            fenceClosers[index] = Self.fenceCloser(units, length, at: index) != nil ? index : fenceClosers[index + 1]
            newlines[index] = units[index] == 0x0A ? index : newlines[index + 1]
            for entity in 0 ..< Self.entities.count {
                inlineClosers[entity][index] = Self.inlineCloser(units, length, entity: entity, at: index) != nil ? index : inlineClosers[entity][index + 1]
            }
            index -= 1
        }
        self.fenceClosers = fenceClosers
        self.newlines = newlines
        self.inlineClosers = inlineClosers
    }

    static func isSpace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09 ... 0x0D, 0x20, 0x85, 0xA0, 0x1680, 0x2000 ... 0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000:
            return true
        default:
            return false
        }
    }

    static func isLineTerminator(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x0A ... 0x0D, 0x85, 0x2028, 0x2029:
            return true
        default:
            return false
        }
    }

    private static func isTrailing(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x2E, 0x2C, 0x3A, 0x3F, 0x21, 0x3B:
            return true
        default:
            return isSpace(unit)
        }
    }

    private static func trailing(_ units: [UInt16], _ length: Int, at index: Int) -> NSRange? {
        if index >= length {
            return NSRange(location: length, length: 0)
        }
        if isTrailing(units[index]) {
            return NSRange(location: index, length: 1)
        }
        if isLineTerminator(units[index]) {
            return NSRange(location: index, length: 0)
        }
        return nil
    }

    private static func backticks(_ units: [UInt16], _ length: Int, at index: Int, count: Int) -> Bool {
        guard index + count <= length else {
            return false
        }
        for offset in 0 ..< count where units[index + offset] != backtick {
            return false
        }
        return true
    }

    private static func fenceCloser(_ units: [UInt16], _ length: Int, at index: Int) -> (closing: NSRange, trailing: NSRange)? {
        for count in [4, 3] where backticks(units, length, at: index, count: count) {
            if let trailing = trailing(units, length, at: index + count) {
                return (NSRange(location: index, length: count), trailing)
            }
        }
        return nil
    }

    private static func entityMatches(_ units: [UInt16], _ length: Int, entity: Int, at index: Int) -> Bool {
        let symbols = entities[entity]
        guard index + symbols.count <= length else {
            return false
        }
        for offset in 0 ..< symbols.count where units[index + offset] != symbols[offset] {
            return false
        }
        return true
    }

    private static func inlineCloser(_ units: [UInt16], _ length: Int, entity: Int, at index: Int) -> NSRange? {
        guard entityMatches(units, length, entity: entity, at: index) else {
            return nil
        }
        return trailing(units, length, at: index + entities[entity].count)
    }

    func firstMatch(anchorStart: Int, from start: Int) -> ComposerMarkdownMatch? {
        var position = start
        while position < length {
            let atLineStart = position == anchorStart || (position > 0 && Self.isLineTerminator(units[position - 1]))
            if let match = fence(at: position, atLineStart: atLineStart) ?? inline(at: position, atLineStart: atLineStart) {
                return match
            }
            position += 1
        }
        return nil
    }

    private func leads(at position: Int, atLineStart: Bool) -> [NSRange] {
        var result: [NSRange] = []
        if atLineStart {
            result.append(NSRange(location: position, length: 0))
        }
        if Self.isSpace(units[position]) {
            result.append(NSRange(location: position, length: 1))
        }
        return result
    }

    private func fence(at position: Int, atLineStart: Bool) -> ComposerMarkdownMatch? {
        for lead in leads(at: position, atLineStart: atLineStart) {
            let opening = NSMaxRange(lead)
            for count in [4, 3] where Self.backticks(units, length, at: opening, count: count) {
                let body = opening + count
                guard body + 1 <= length else {
                    continue
                }
                let closingIndex = fenceClosers[body + 1]
                guard closingIndex < length, let closer = Self.fenceCloser(units, length, at: closingIndex) else {
                    continue
                }
                let groups = [lead, NSRange(location: opening, length: count), NSRange(location: body, length: closingIndex - body), closer.closing, closer.trailing, Self.missing, Self.missing, Self.missing, Self.missing]
                return ComposerMarkdownMatch(range: NSRange(location: lead.location, length: NSMaxRange(closer.trailing) - lead.location), groups: groups)
            }
        }
        return nil
    }

    private func inline(at position: Int, atLineStart: Bool) -> ComposerMarkdownMatch? {
        for lead in leads(at: position, atLineStart: atLineStart) {
            let opening = NSMaxRange(lead)
            for entity in 0 ..< Self.entities.count where Self.entityMatches(units, length, entity: entity, at: opening) {
                let body = opening + Self.entities[entity].count
                guard body + 1 <= length else {
                    continue
                }
                let closingIndex = inlineClosers[entity][body + 1]
                guard closingIndex < length, newlines[body] > closingIndex, let trailing = Self.inlineCloser(units, length, entity: entity, at: closingIndex) else {
                    continue
                }
                let groups = [Self.missing, Self.missing, Self.missing, Self.missing, Self.missing, lead, NSRange(location: opening, length: Self.entities[entity].count), NSRange(location: body, length: closingIndex - body), trailing]
                return ComposerMarkdownMatch(range: NSRange(location: lead.location, length: NSMaxRange(trailing) - lead.location), groups: groups)
            }
        }
        return nil
    }
}
