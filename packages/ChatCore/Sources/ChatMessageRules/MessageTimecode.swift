import Foundation
import TelegramCore
import TextDetection

import TelegramRust

private let punctuationVersion: UInt64 = CharacterSet.punctuationCharacters.contains(UnicodeScalar(0x1B4E)!) ? 1 : 0

public struct ApplicationSpecificEntityType {
    package static let Timecode: Int32 = 1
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
    guard text.utf8.contains(64) else { return [] }
    let input = Array(text.utf16)
    var output = [UInt32](repeating: 0, count: 1 + input.count * 2)
    guard telegram_message_mentions(punctuationVersion, input, input.count * 2, &output, output.count * 4) == TELEGRAM_RUST_DONE else { return [] }
    return (0 ..< Int(output[0])).map { i in
        let at = 1 + i * 2
        return MessageTextEntity(range: Int(output[at]) ..< Int(output[at + 1]), type: .Mention)
    }
}

public func addTimecodeEntities(_ text: String, entities: [MessageTextEntity], mediaDuration: Double?) -> [MessageTextEntity]? {
    guard let mediaDuration, text.utf8.contains(58) else { return nil }
    let bits = mediaDuration.bitPattern
    var input = [UInt32(truncatingIfNeeded: bits), UInt32(bits >> 32), UInt32(entities.count)]
    input += entities.flatMap { [UInt32(clamping: $0.range.lowerBound), UInt32(clamping: $0.range.upperBound)] }
    input += text.utf16.map(UInt32.init)
    var output = [UInt32](repeating: 0, count: 1 + text.utf16.count * 2)
    guard telegram_message_timecodes(punctuationVersion, input, input.count * 4, &output, output.count * 4) == TELEGRAM_RUST_DONE, output[0] > 0 else { return nil }
    return entities + (0 ..< Int(output[0])).map { i in
        let at = 1 + i * 2
        return MessageTextEntity(range: Int(output[at]) ..< Int(output[at + 1]), type: .Custom(type: ApplicationSpecificEntityType.Timecode))
    }
}

public func parseTimecodeString(_ string: String?) -> Double? {
    guard let string, !string.isEmpty else {
        return nil
    }
    return parseTimecodeCodeUnits(string.utf8)
}
