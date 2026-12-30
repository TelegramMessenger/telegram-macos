import Foundation
import Strings
import TelegramRust

public struct PossibleContextQueryTypes: OptionSet {
    public var rawValue: Int32

    public init() {
        self.rawValue = 0
    }

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    public static let hashtag = PossibleContextQueryTypes(rawValue: (1 << 0))
    public static let mention = PossibleContextQueryTypes(rawValue: (1 << 1))
    public static let command = PossibleContextQueryTypes(rawValue: (1 << 2))
    public static let contextRequest = PossibleContextQueryTypes(rawValue: (1 << 3))
    public static let stickers = PossibleContextQueryTypes(rawValue: (1 << 4))
    public static let emoji = PossibleContextQueryTypes(rawValue: (1 << 5))
    public static let emojiFast = PossibleContextQueryTypes(rawValue: (1 << 6))
    public static let swapEmoji = PossibleContextQueryTypes(rawValue: (1 << 7))
}

private func runQuery(
    bytes: [UInt8],
    selection: Range<Int>,
    byteOffsets: Range<Int>? = nil,
    includeContext: Bool,
    in inputText: String,
    base: String.Index,
    pad: Int = 0
) -> (Range<String.Index>, PossibleContextQueryTypes, Range<String.Index>?)? {
    let offsets = byteOffsets ?? selection
    let fallbackId = UInt64(min(max(0, offsets.lowerBound), 0x3FFF_FFFF))
        | (UInt64(min(max(0, offsets.upperBound), 0x3FFF_FFFF)) << 30)
        | (includeContext ? 1 << 60 : 0)
        | (byteOffsets != nil ? 1 << 62 : 0)
    var id = fallbackId | (1 << 61)
    var result = TelegramInputContextResult()
    while true {
        guard telegram_input_context_query(id, bytes, bytes.count, &result, MemoryLayout<TelegramInputContextResult>.size) == TELEGRAM_RUST_DONE,
              result.has_result != 0 else { return nil }
        let kinds = PossibleContextQueryTypes(rawValue: Int32(result.kinds))
        let start = inputText.utf8.index(base, offsetBy: Int(result.range_start) - pad)
        let end = inputText.utf8.index(base, offsetBy: Int(result.range_end) - pad)
        if !selection.isEmpty, kinds.contains(.swapEmoji) {
            guard id != fallbackId, result.needs_single_emoji != 0 else { return nil }
            if !String(inputText[start ..< end]).isSingleEmoji {
                id = fallbackId
                continue
            }
            guard inputText.utf16.distance(from: inputText.startIndex, to: end) == selection.upperBound else { return nil }
        }
        let query: Range<String.Index>? = result.has_query != 0
            ? inputText.utf8.index(base, offsetBy: Int(result.query_start) - pad) ..< inputText.utf8.index(base, offsetBy: Int(result.query_end) - pad)
            : nil
        return (start ..< end, kinds, query)
    }
}

package func hasNonLetterCharacter(_ text: String) -> Bool {
    let bytes = Array(text.utf8)
    var flag: UInt8 = 0
    return telegram_input_context_has_non_letter(0, bytes, bytes.count, &flag, 1) == TELEGRAM_RUST_DONE && flag != 0
}

public func textInputContextQueryRangeAndType(
    in inputText: String,
    selection: Range<Int>,
    includeContext: Bool = true
) -> (Range<String.Index>, PossibleContextQueryTypes, Range<String.Index>?)? {
    let utf8Count = inputText.utf8.count
    guard utf8Count > 0 else { return nil }
    if utf8Count <= 1024 {
        return runQuery(bytes: Array(inputText.utf8), selection: selection, includeContext: includeContext, in: inputText, base: inputText.startIndex)
    }
    if includeContext, inputText.utf8.first == 0x40, let space = inputText.utf8.firstIndex(of: 0x20) {
        let afterSpace = inputText.utf8.index(after: space)
        let prefixEnd = afterSpace < inputText.endIndex ? inputText.index(after: afterSpace) : afterSpace
        if let found = runQuery(bytes: Array(inputText[..<prefixEnd].utf8), selection: selection, byteOffsets: 0 ..< 0, includeContext: true, in: inputText, base: inputText.startIndex),
           found.1 == .contextRequest, let queryStart = found.2?.lowerBound {
            return (found.0, .contextRequest, queryStart ..< inputText.endIndex)
        }
    }
    let lowerIndex: String.Index
    let upperIndex: String.Index
    if selection.lowerBound >= utf8Count {
        lowerIndex = inputText.endIndex
        upperIndex = inputText.endIndex
    } else {
        let utf16 = inputText.utf16, utf16Count = utf16.count
        let lower = min(max(0, selection.lowerBound), utf16Count), upper = min(max(0, selection.upperBound), utf16Count)
        guard let resolved = utf16.index(utf16.startIndex, offsetBy: lower).samePosition(in: inputText), resolved != inputText.startIndex else {
            return nil
        }
        lowerIndex = resolved
        upperIndex = upper > lower ? (utf16.index(resolved, offsetBy: upper - lower).samePosition(in: inputText) ?? resolved) : resolved
    }
    if inputText.utf8.first == 0x2F, inputText.utf8.distance(from: inputText.startIndex, to: lowerIndex) > 1024 {
        let offsets = inputText.utf8.distance(from: inputText.startIndex, to: lowerIndex) ..< inputText.utf8.distance(from: inputText.startIndex, to: upperIndex)
        return runQuery(bytes: Array(inputText.utf8), selection: selection, byteOffsets: offsets, includeContext: false, in: inputText, base: inputText.startIndex)
    }
    if lowerIndex == upperIndex, inputText.utf8.first != 0x2F {
        let lastPos = inputText.utf8.index(before: lowerIndex)
        let lastByte = inputText.utf8[lastPos]
        let prevASCII = lastPos == inputText.startIndex || inputText.utf8[inputText.utf8.index(before: lastPos)] < 0x80
        let isQueryByte = (lastByte >= 0x41 && lastByte <= 0x5A) || (lastByte >= 0x61 && lastByte <= 0x7A)
            || (lastByte >= 0x30 && lastByte <= 0x39) || lastByte == 0x5F
            || lastByte == 0x23 || lastByte == 0x40 || lastByte == 0x2F || lastByte == 0x3A
        if lastByte < 0x80, prevASCII, !isQueryByte { return nil }
    }
    let windowStart = inputText.utf8.first == 0x2F ? inputText.startIndex : (inputText.index(lowerIndex, offsetBy: -22, limitedBy: inputText.startIndex) ?? inputText.startIndex)
    let effectiveUpper = inputText.utf8.distance(from: lowerIndex, to: upperIndex) <= 128 ? upperIndex : lowerIndex
    let windowEnd = effectiveUpper < inputText.endIndex ? inputText.index(after: effectiveUpper) : effectiveUpper
    let pad = windowStart > inputText.startIndex ? 1 : 0
    var bytes: [UInt8] = []
    bytes.reserveCapacity(pad + inputText.utf8.distance(from: windowStart, to: windowEnd))
    if pad == 1 { bytes.append(0x61) }
    bytes.append(contentsOf: inputText[windowStart ..< windowEnd].utf8)
    let lower = pad + inputText.utf8.distance(from: windowStart, to: lowerIndex)
    let upper = pad + inputText.utf8.distance(from: windowStart, to: effectiveUpper)
    let found = runQuery(bytes: bytes, selection: selection, byteOffsets: lower ..< upper, includeContext: false, in: inputText, base: windowStart, pad: pad)
    if found?.1 == .emojiFast, windowStart > inputText.startIndex || windowEnd < inputText.endIndex, hasNonLetterCharacter(inputText) {
        return nil
    }
    return found
}
