import Foundation
import TelegramCore
import TextDetection

private let identifierDelimiterSet: CharacterSet = {
    var set = CharacterSet.punctuationCharacters
    set.formUnion(CharacterSet.whitespacesAndNewlines)
    return set
}()

private let timecodeDelimiterSet: CharacterSet = {
    var set = identifierDelimiterSet
    set.remove(":")
    return set
}()

private let validTimecodePreviousSet: CharacterSet = {
    var set = CharacterSet.whitespacesAndNewlines
    set.insert("(")
    set.insert("[")
    return set
}()

public struct ApplicationSpecificEntityType {
    package static let Timecode: Int32 = 1
}

@inline(__always)
private func isAsciiDigit(_ codeUnit: UInt16) -> Bool {
    codeUnit >= 0x30 && codeUnit <= 0x39
}

@inline(__always)
private func isValidIdentifierCodeUnit(_ codeUnit: UInt16) -> Bool {
    (codeUnit >= 0x61 && codeUnit <= 0x7A)
        || (codeUnit >= 0x41 && codeUnit <= 0x5A)
        || isAsciiDigit(codeUnit)
        || codeUnit == 0x5F
}

private func parseTimecodeCodeUnits<S: Sequence>(_ codeUnits: S) -> Double? where S.Element: FixedWidthInteger {
    var prefix = 0
    var separators = 0
    var component = 0
    var hasDigits = false

    for unit in codeUnits {
        if unit == 0x3A {
            guard hasDigits, separators < 2, separators == 0 || prefix < 48 else {
                return nil
            }
            prefix = prefix * 60 + component
            separators += 1
            component = 0
            hasDigits = false
        } else {
            guard unit >= 0x30, unit <= 0x39 else { return nil }
            component = component * 10 + Int(unit - 0x30)
            guard component < 60 else { return nil }
            hasDigits = true
        }
    }

    guard hasDigits, separators != 0 else { return nil }
    return Double(prefix * 60 + component)
}

public func linkEntities(in text: String) -> [MessageTextEntity] {
    let utf16 = text.utf16
    return TextDetector.links(in: text).compactMap { link in
        let lowerIndex = utf16.index(utf16.startIndex, offsetBy: link.range.lowerBound)
        let upperIndex = utf16.index(lowerIndex, offsetBy: link.range.count)
        guard lowerIndex.samePosition(in: text) != nil, upperIndex.samePosition(in: text) != nil else { return nil }
        return MessageTextEntity(range: link.range, type: .Url)
    }
}

public func mentionEntities(in text: String) -> [MessageTextEntity] {
    var entities: [MessageTextEntity] = []
    var mention: Range<Int>?
    var isInCommand = false
    var previousScalar: UnicodeScalar?

    func endMention() {
        if let range = mention { entities.append(MessageTextEntity(range: range, type: .Mention)) }
        mention = nil
    }

    for (offset, codeUnit) in text.utf16.enumerated() {
        let scalar = UnicodeScalar(codeUnit)
        defer { previousScalar = scalar }
        guard let scalar else { continue }
        switch scalar {
        case "/":
            isInCommand = previousScalar.map(identifierDelimiterSet.contains) ?? true
            if isInCommand { endMention() }
            mention = nil
        case "@":
            guard !isInCommand else { continue }
            endMention()
            mention = offset ..< offset
        case "#":
            endMention()
            isInCommand = false
        default:
            if isValidIdentifierCodeUnit(codeUnit) {
                mention = mention.map { $0.lowerBound ..< offset + 1 }
            } else if identifierDelimiterSet.contains(scalar) {
                endMention()
                isInCommand = false
            }
        }
    }
    endMention()
    return entities
}

public func addTimecodeEntities(_ text: String, entities: [MessageTextEntity], mediaDuration: Double?) -> [MessageTextEntity]? {
    let utf16 = text.utf16
    guard let mediaDuration, utf16.contains(0x3A), utf16.contains(where: isAsciiDigit) else { return nil }

    var resultEntities = entities
    var active: (indices: Range<String.Index>, range: Range<Int>)?
    var previousScalar: UnicodeScalar?

    func endTimecode() {
        if let active, let timecode = parseTimecodeCodeUnits(utf16[active.indices]), timecode <= mediaDuration,
           !resultEntities.contains(where: { $0.range.overlaps(active.range) }) {
            resultEntities.append(MessageTextEntity(range: active.range, type: .Custom(type: ApplicationSpecificEntityType.Timecode)))
        }
        active = nil
    }

    for (offset, index) in utf16.indices.enumerated() {
        let codeUnit = utf16[index]
        let scalar = UnicodeScalar(codeUnit)
        defer { previousScalar = scalar }
        guard let scalar else { continue }
        if isAsciiDigit(codeUnit) || codeUnit == 0x3A {
            let nextIndex = utf16.index(after: index)
            if let started = active {
                active = (started.indices.lowerBound ..< nextIndex, started.range.lowerBound ..< offset + 1)
            } else if previousScalar.map(validTimecodePreviousSet.contains) ?? true {
                active = (index ..< index, offset ..< offset)
            }
        } else if timecodeDelimiterSet.contains(scalar) {
            endTimecode()
        }
    }
    endTimecode()
    return resultEntities.count != entities.count ? resultEntities : nil
}

public func parseTimecodeString(_ string: String?) -> Double? {
    guard let string, !string.isEmpty else {
        return nil
    }
    return parseTimecodeCodeUnits(string.utf8)
}
