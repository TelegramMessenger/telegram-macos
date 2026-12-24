import Foundation
import TelegramCore
import TextDetection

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
    package static let Timecode: Int32 = 1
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

    init(_ type: CurrentEntityType, at index: String.UTF16View.Index, offset: Int) {
        self.type = type
        self.lowerIndex = index
        self.upperIndex = index
        self.lowerOffset = offset
        self.upperOffset = offset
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

private func enumerateDetectedMatches(in text: String, links: Bool, phoneNumbers: Bool, body: (DetectedText) -> Void) {
    let utf16 = text.utf16
    for match in TextDetector.matches(in: text, links: links, phoneNumbers: phoneNumbers) {
        let lowerIndex = utf16.index(utf16.startIndex, offsetBy: match.range.lowerBound)
        let upperIndex = utf16.index(lowerIndex, offsetBy: match.range.count)
        guard lowerIndex.samePosition(in: text) != nil, upperIndex.samePosition(in: text) != nil else { continue }
        body(match)
    }
}

private func appendIfNonOverlapping(
    _ type: CurrentEntityType,
    range: Range<Int>,
    enabledTypes: EnabledEntityTypes,
    entities: inout [MessageTextEntity]
) {
    guard enabledTypes.contains(type.enabledType), !entities.contains(where: { $0.range.overlaps(range) }) else {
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
    if active.type == .timecode {
        guard let mediaDuration,
              let timecode = parseTimecodeCodeUnits(utf16[active.lowerIndex ..< active.upperIndex]),
              timecode <= mediaDuration else {
            return
        }
    }
    appendIfNonOverlapping(active.type, range: active.utf16Range, enabledTypes: enabledTypes, entities: &entities)
}

public func generateTextEntities(_ text: String, enabledTypes: EnabledEntityTypes, currentEntities: [MessageTextEntity] = []) -> [MessageTextEntity] {
    var entities = currentEntities

    enumerateDetectedMatches(in: text, links: enabledTypes.contains(.url), phoneNumbers: enabledTypes.contains(.phoneNumber)) { match in
        entities.append(MessageTextEntity(range: match.range, type: match.kind == .link ? .Url : .PhoneNumber))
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
                    activeEntity = ActiveEntity(.command, at: index, offset: offset)
                }
            case "@":
                if var active = activeEntity, active.type == .command {
                    active.extend(to: nextIndex, offset: nextOffset)
                    activeEntity = active
                } else {
                    if let active = activeEntity {
                        commitEntity(utf16, active, enabledTypes, &entities)
                    }
                    activeEntity = ActiveEntity(.mention, at: index, offset: offset)
                }
            case "#":
                if let active = activeEntity {
                    commitEntity(utf16, active, enabledTypes, &entities)
                }
                activeEntity = ActiveEntity(.hashtag, at: index, offset: offset)
            default:
                if var active = activeEntity {
                    switch active.type {
                    case .command, .mention, .hashtag:
                        if isValidIdentifierCodeUnit(codeUnit) || (active.type == .hashtag && validHashtagSet.contains(scalar)) {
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

public func addLocallyGeneratedEntities(_ text: String, enabledTypes: EnabledEntityTypes, entities: [MessageTextEntity], mediaDuration: Double? = nil) -> [MessageTextEntity]? {
    let detectPhoneNumbers = enabledTypes.contains(.phoneNumber)
    let detectTimecodes = mediaDuration != nil && enabledTypes.contains(.timecode)
    guard detectPhoneNumbers || detectTimecodes else { return nil }

    let utf16 = text.utf16
    var hasDigits = false
    var hasColons = false
    for unit in utf16 {
        if isAsciiDigit(unit) { hasDigits = true }
        if unit == 0x3A { hasColons = true }
        if hasDigits && (!detectTimecodes || hasColons) { break }
    }
    guard hasDigits else { return nil }

    var resultEntities = entities

    if detectPhoneNumbers {
        enumerateDetectedMatches(in: text, links: false, phoneNumbers: true) { match in
            appendIfNonOverlapping(.phoneNumber, range: match.range, enabledTypes: enabledTypes, entities: &resultEntities)
        }
    }

    if hasColons && detectTimecodes {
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
                        activeEntity = ActiveEntity(.timecode, at: index, offset: offset)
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
