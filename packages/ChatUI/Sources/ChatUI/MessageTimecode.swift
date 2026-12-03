import Foundation
import TelegramCore

private let dataDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.link]).rawValue)
private let dataAndPhoneNumberDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.link, .phoneNumber]).rawValue)
private let phoneNumberDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType([.phoneNumber]).rawValue)

private let validHashtagSet: CharacterSet = {
    var set = CharacterSet.alphanumerics
    set.insert("_")
    return set
}()

private let identifierDelimiterSet: CharacterSet = {
    var set = CharacterSet.punctuationCharacters
    set.formUnion(CharacterSet.whitespacesAndNewlines)
    return set
}()

private let externalIdentifierDelimiterSet: CharacterSet = {
    var set = identifierDelimiterSet
    set.remove(".")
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
    public static let Timecode: Int32 = 1
}

private enum CurrentEntityType {
    case command
    case mention
    case hashtag
    case phoneNumber
    case timecode

    var enabledType: EnabledEntityTypes {
        switch self {
        case .command:
            return .command
        case .mention:
            return .mention
        case .hashtag:
            return .hashtag
        case .phoneNumber:
            return .phoneNumber
        case .timecode:
            return .timecode
        }
    }

    var messageEntityType: MessageTextEntityType {
        switch self {
        case .command:
            return .BotCommand
        case .mention:
            return .Mention
        case .hashtag:
            return .Hashtag
        case .phoneNumber:
            return .PhoneNumber
        case .timecode:
            return .Custom(type: ApplicationSpecificEntityType.Timecode)
        }
    }
}

public struct EnabledEntityTypes: OptionSet {
    public var rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let command = EnabledEntityTypes(rawValue: 1 << 0)
    public static let mention = EnabledEntityTypes(rawValue: 1 << 1)
    public static let hashtag = EnabledEntityTypes(rawValue: 1 << 2)
    public static let url = EnabledEntityTypes(rawValue: 1 << 3)
    public static let phoneNumber = EnabledEntityTypes(rawValue: 1 << 4)
    public static let timecode = EnabledEntityTypes(rawValue: 1 << 5)
    public static let external = EnabledEntityTypes(rawValue: 1 << 6)

    public static let all: EnabledEntityTypes = [.command, .mention, .hashtag, .url, .phoneNumber]
}

private struct ActiveEntity {
    var type: CurrentEntityType
    var lowerIndex: String.UTF16View.Index
    var upperIndex: String.UTF16View.Index
    var lowerOffset: Int
    var upperOffset: Int

    var utf16Range: Range<Int> {
        lowerOffset ..< upperOffset
    }

    mutating func extend(to index: String.UTF16View.Index, offset: Int) {
        upperIndex = index
        upperOffset = offset
    }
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

@inline(__always)
private func isValidTimecodeCodeUnit(_ codeUnit: UInt16) -> Bool {
    isAsciiDigit(codeUnit) || codeUnit == 0x3A
}

private func parseTimecodeCodeUnits<S: Sequence>(_ codeUnits: S) -> Double? where S.Element: FixedWidthInteger {
    var part0 = 0
    var part1 = 0
    var partIndex = 0
    var current = 0
    var hasDigitsInPart = false
    var exceededLimit = false

    for unit in codeUnits {
        if unit == 0x3A {
            guard hasDigitsInPart, partIndex < 2, !exceededLimit else {
                return nil
            }
            if partIndex == 0 {
                part0 = current
            } else {
                part1 = current
            }
            partIndex += 1
            current = 0
            hasDigitsInPart = false
        } else if unit >= 0x30 && unit <= 0x39 {
            hasDigitsInPart = true
            let digit = Int(unit - 0x30)
            if !exceededLimit {
                let next = current * 10 + digit
                if next >= 60 {
                    exceededLimit = true
                } else {
                    current = next
                }
            }
        } else {
            return nil
        }
    }

    guard hasDigitsInPart, !exceededLimit else {
        return nil
    }
    switch partIndex {
    case 1:
        guard part0 < 60, current < 60 else {
            return nil
        }
        return Double(current) + Double(part0) * 60.0
    case 2:
        guard part0 < 48, part1 < 60, current < 60 else {
            return nil
        }
        return Double(current) + Double(part1) * 60.0 + Double(part0) * 3600.0
    default:
        return nil
    }
}

private func dataDetector(for enabledTypes: EnabledEntityTypes) -> NSDataDetector? {
    switch (enabledTypes.contains(.url), enabledTypes.contains(.phoneNumber)) {
    case (true, true):
        return dataAndPhoneNumberDetector
    case (false, true):
        return phoneNumberDetector
    case (true, false):
        return dataDetector
    case (false, false):
        return nil
    }
}

private func enumerateDetectedMatches(
    in text: String,
    detector: NSDataDetector,
    body: (Range<Int>, NSTextCheckingResult.CheckingType) -> Void
) {
    let utf16 = text.utf16
    detector.enumerateMatches(in: text, options: [], range: NSRange(location: 0, length: utf16.count)) { result, _, _ in
        guard let result,
              result.resultType == .link || result.resultType == .phoneNumber else {
            return
        }
        let lowerOffset = result.range.location
        let upperOffset = lowerOffset + result.range.length
        let lowerIndex = utf16.index(utf16.startIndex, offsetBy: lowerOffset)
        let upperIndex = utf16.index(lowerIndex, offsetBy: result.range.length)
        guard lowerIndex.samePosition(in: text) != nil,
              upperIndex.samePosition(in: text) != nil else {
            return
        }
        body(lowerOffset ..< upperOffset, result.resultType)
    }
}

private func appendIfNonOverlapping(
    _ type: CurrentEntityType,
    range: Range<Int>,
    enabledTypes: EnabledEntityTypes,
    entities: inout [MessageTextEntity]
) {
    guard enabledTypes.contains(type.enabledType) else {
        return
    }
    guard !entities.contains(where: { $0.range.overlaps(range) }) else {
        return
    }
    entities.append(MessageTextEntity(range: range, type: type.messageEntityType))
}

private func commitEntity(
    _ utf16: String.UTF16View,
    _ active: ActiveEntity,
    _ enabledTypes: EnabledEntityTypes,
    _ entities: inout [MessageTextEntity],
    mediaDuration: Double? = nil
) {
    guard enabledTypes.contains(active.type.enabledType) else {
        return
    }
    let range = active.utf16Range
    guard !entities.contains(where: { $0.range.overlaps(range) }) else {
        return
    }
    if active.type == .timecode {
        guard let mediaDuration,
              let timecode = parseTimecodeCodeUnits(utf16[active.lowerIndex ..< active.upperIndex]),
              timecode <= mediaDuration else {
            return
        }
    }
    entities.append(MessageTextEntity(range: range, type: active.type.messageEntityType))
}

public func generateTextEntities(_ text: String, enabledTypes: EnabledEntityTypes, currentEntities: [MessageTextEntity] = []) -> [MessageTextEntity] {
    var entities = currentEntities

    if let detector = dataDetector(for: enabledTypes) {
        enumerateDetectedMatches(in: text, detector: detector) { range, resultType in
            let type: MessageTextEntityType = resultType == .link ? .Url : .PhoneNumber
            entities.append(MessageTextEntity(range: range, type: type))
        }
    }

    let utf16 = text.utf16
    let delimiterSet = enabledTypes.contains(.external) ? externalIdentifierDelimiterSet : identifierDelimiterSet
    var index = utf16.startIndex
    var offset = 0
    var activeEntity: ActiveEntity?
    var previousScalar: UnicodeScalar?

    while index != utf16.endIndex {
        let codeUnit = utf16[index]
        let nextIndex = utf16.index(after: index)
        let nextOffset = offset + 1
        let scalar = UnicodeScalar(codeUnit)

        if let scalar {
            switch scalar {
            case "/":
                if let previousScalar, !delimiterSet.contains(previousScalar) {
                    activeEntity = nil
                } else {
                    if let active = activeEntity {
                        commitEntity(utf16, active, enabledTypes, &entities)
                    }
                    activeEntity = ActiveEntity(type: .command, lowerIndex: index, upperIndex: index, lowerOffset: offset, upperOffset: offset)
                }
            case "@":
                if var active = activeEntity, active.type == .command {
                    active.extend(to: nextIndex, offset: nextOffset)
                    activeEntity = active
                } else {
                    if let active = activeEntity {
                        commitEntity(utf16, active, enabledTypes, &entities)
                    }
                    activeEntity = ActiveEntity(type: .mention, lowerIndex: index, upperIndex: index, lowerOffset: offset, upperOffset: offset)
                }
            case "#":
                if let active = activeEntity {
                    commitEntity(utf16, active, enabledTypes, &entities)
                }
                activeEntity = ActiveEntity(type: .hashtag, lowerIndex: index, upperIndex: index, lowerOffset: offset, upperOffset: offset)
            default:
                if var active = activeEntity {
                    switch active.type {
                    case .command, .mention:
                        if isValidIdentifierCodeUnit(codeUnit) {
                            active.extend(to: nextIndex, offset: nextOffset)
                            activeEntity = active
                        } else if delimiterSet.contains(scalar) {
                            commitEntity(utf16, active, enabledTypes, &entities)
                            activeEntity = nil
                        }
                    case .hashtag:
                        if isValidIdentifierCodeUnit(codeUnit) || validHashtagSet.contains(scalar) {
                            active.extend(to: nextIndex, offset: nextOffset)
                            activeEntity = active
                        } else if delimiterSet.contains(scalar) {
                            commitEntity(utf16, active, enabledTypes, &entities)
                            activeEntity = nil
                        }
                    case .phoneNumber, .timecode:
                        break
                    }
                }
            }
        }

        index = nextIndex
        offset = nextOffset
        previousScalar = scalar
    }

    if let active = activeEntity {
        commitEntity(utf16, active, enabledTypes, &entities)
    }

    return entities
}

private func scanTimecodeSignals(in utf16: String.UTF16View, detectTimecodes: Bool) -> (hasDigits: Bool, hasColons: Bool) {
    var hasDigits = false
    var hasColons = false
    for codeUnit in utf16 {
        if isAsciiDigit(codeUnit) {
            hasDigits = true
            if !detectTimecodes || hasColons {
                break
            }
        } else if codeUnit == 0x3A {
            hasColons = true
            if hasDigits {
                break
            }
        }
    }
    return (hasDigits, hasColons)
}

public func addLocallyGeneratedEntities(_ text: String, enabledTypes: EnabledEntityTypes, entities: [MessageTextEntity], mediaDuration: Double? = nil) -> [MessageTextEntity]? {
    let detectPhoneNumbers = enabledTypes.contains(.phoneNumber)
    let detectTimecodes = enabledTypes.contains(.timecode)
    guard detectPhoneNumbers || detectTimecodes else {
        return nil
    }

    let utf16 = text.utf16
    let signals = scanTimecodeSignals(in: utf16, detectTimecodes: detectTimecodes)
    guard signals.hasDigits else {
        return nil
    }

    var resultEntities = entities

    if detectPhoneNumbers, let phoneNumberDetector {
        enumerateDetectedMatches(in: text, detector: phoneNumberDetector) { range, resultType in
            if resultType == .phoneNumber {
                appendIfNonOverlapping(.phoneNumber, range: range, enabledTypes: enabledTypes, entities: &resultEntities)
            }
        }
    }

    if signals.hasColons && detectTimecodes {
        var index = utf16.startIndex
        var offset = 0
        var activeEntity: ActiveEntity?
        var previousScalar: UnicodeScalar?

        while index != utf16.endIndex {
            let codeUnit = utf16[index]
            let nextIndex = utf16.index(after: index)
            let nextOffset = offset + 1
            let scalar = UnicodeScalar(codeUnit)

            if let scalar {
                if isValidTimecodeCodeUnit(codeUnit) {
                    if var active = activeEntity, active.type == .timecode {
                        active.extend(to: nextIndex, offset: nextOffset)
                        activeEntity = active
                    } else if previousScalar.map({ validTimecodePreviousSet.contains($0) }) ?? true {
                        activeEntity = ActiveEntity(type: .timecode, lowerIndex: index, upperIndex: index, lowerOffset: offset, upperOffset: offset)
                    }
                } else if let active = activeEntity, active.type == .timecode, timecodeDelimiterSet.contains(scalar) {
                    commitEntity(utf16, active, enabledTypes, &resultEntities, mediaDuration: mediaDuration)
                    activeEntity = nil
                }
            }

            index = nextIndex
            offset = nextOffset
            previousScalar = scalar
        }

        if let active = activeEntity {
            commitEntity(utf16, active, enabledTypes, &resultEntities, mediaDuration: mediaDuration)
        }
    }

    return resultEntities.count != entities.count ? resultEntities : nil
}

public func parseTimecodeString(_ string: String?) -> Double? {
    guard let string, !string.isEmpty else {
        return nil
    }
    return parseTimecodeCodeUnits(string.utf8)
}
