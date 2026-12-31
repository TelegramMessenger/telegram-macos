import Foundation
import TelegramRust

private func runDraftFormat(_ state: Updated_ChatTextInputState, op: [UInt8]) -> Updated_ChatTextInputState {
    var input = op
    input.reserveCapacity(op.count + 32 + state.string.utf8.count + state.attributes.count * 25)
    draftEditsPut(state.selectionRange, &input)
    draftEditsPut(state.string, &input)
    draftEditsPutMarks(state.attributes, for: .format, &input)
    guard let bytes = telegram_draft_format(0, input, input.count).bytes,
          let decoded = draftEditsDecode(bytes, attributes: state.attributes, reply: .format) else { return state }
    return Updated_ChatTextInputState(normalized: decoded.text, attributes: decoded.attributes, selectionRange: decoded.selection)
}

public func chatTextInputAddFormattingAttribute(_ state: Updated_ChatTextInputState, style: ChatTextInputStyle) -> Updated_ChatTextInputState {
    guard !state.selectionRange.isEmpty else { return state }
    return runDraftFormat(state, op: [0, style.rawValue])
}

public func chatTextInputClearFormattingAttributes(_ state: Updated_ChatTextInputState, style: ChatTextInputStyle? = nil) -> Updated_ChatTextInputState {
    guard !state.selectionRange.isEmpty else { return state }
    return runDraftFormat(state, op: [1, style?.rawValue ?? 255])
}

public func chatTextInputAddLinkAttribute(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, url: String, text: String, inheritedAnalyticsExclusion: Bool = false) -> Updated_ChatTextInputState {
    guard !selectionRange.isEmpty, selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    let link = Updated_ChatTextInputState(string: text, attributes: [.url(0 ..< text.utf16.count, url)])
    var result = state.fragment(in: selectionRange).string.utf8.elementsEqual(text.utf8)
        ? [ChatTextInputStyle.mention, .date, .code, .pre].reduce(state) { $0.removing($1, in: selectionRange) }.adding(.url(selectionRange, url))
        : chatTextInputReplaceSelectedText(state, selectionRange: selectionRange, text: link, inheritedAnalyticsExclusion: inheritedAnalyticsExclusion)
    result.selectionRange = selectionRange.lowerBound ..< selectionRange.lowerBound + link.length
    return result
}

public func chatTextInputAddQuoteAttribute(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, collapsed: Bool = false, doNotUpdateSelection: Bool = false) -> Updated_ChatTextInputState {
    guard !selectionRange.isEmpty else { return state }
    var op: [UInt8] = [2]
    draftEditsPut(selectionRange, &op)
    op.append((collapsed ? 1 : 0) | (doNotUpdateSelection ? 2 : 0))
    return runDraftFormat(state, op: op)
}

public func chatTextInputReplaceSelectedText(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, text: Updated_ChatTextInputState, inheritedAnalyticsExclusion: Bool = false) -> Updated_ChatTextInputState {
    guard selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    let hasExcludedAnalytics = inheritedAnalyticsExclusion || state.attributes.contains { $0.isExcluded && $0.range.overlaps(selectionRange) }
    let replacement = hasExcludedAnalytics ? text.excludingAnalytics : text
    return state.replacing(selectionRange, with: replacement)
}

public func chatTextInputAddDateAttribute(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, date: Int32) -> Updated_ChatTextInputState {
    guard selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    guard !selectionRange.isEmpty else { return state }
    var result = state.removing(.date, in: selectionRange).adding(.date(selectionRange, date))
    result.selectionRange = selectionRange
    return result
}

package func draftRefreshQuotesAndMentions(text: NSString, quotes: [(NSRange, Int)], mentions: [(NSRange, Int)], peers: [Int64]) -> (quotes: [(NSRange, Int)], mentions: [(NSRange, Int)])? {
    let length = text.length
    let metaCount = 6 + (quotes.count + mentions.count) * 6 + peers.count * 4
    var input = [UInt16](repeating: 0, count: length + metaCount)
    if length > 0 { text.getCharacters(&input, range: NSRange(location: 0, length: length)) }
    var at = length
    func put32(_ v: Int) {
        let u = UInt32(v)
        input[at] = UInt16(truncatingIfNeeded: u); input[at + 1] = UInt16(truncatingIfNeeded: u >> 16); at += 2
    }
    put32(quotes.count)
    for (r, id) in quotes { put32(r.location); put32(NSMaxRange(r)); put32(id) }
    put32(mentions.count)
    for (r, id) in mentions { put32(r.location); put32(NSMaxRange(r)); put32(id) }
    put32(peers.count)
    for peer in peers {
        let u = UInt64(bitPattern: peer)
        input[at] = UInt16(truncatingIfNeeded: u); input[at + 1] = UInt16(truncatingIfNeeded: u >> 16)
        input[at + 2] = UInt16(truncatingIfNeeded: u >> 32); input[at + 3] = UInt16(truncatingIfNeeded: u >> 48)
        at += 4
    }
    var output = [UInt32](repeating: 0, count: 2 + (quotes.count + mentions.count) * 3)
    guard telegram_draft_refresh(UInt64(length), input, input.count * 2, &output, output.count * 4) == TELEGRAM_RUST_DONE else { return nil }
    var c = 0
    func readSpans() -> [(NSRange, Int)] {
        let count = Int(output[c]); c += 1
        var out: [(NSRange, Int)] = []; out.reserveCapacity(count)
        for _ in 0 ..< count {
            let lo = Int(output[c]), hi = Int(output[c + 1]), id = Int(output[c + 2]); c += 3
            out.append((NSRange(location: lo, length: hi - lo), id))
        }
        return out
    }
    return (readSpans(), readSpans())
}
