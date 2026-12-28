import Foundation
import TelegramRust

private func styleKind(_ style: ChatTextInputStyle) -> UInt8 {
    switch style {
    case .bold: return 0
    case .italic: return 1
    case .pre: return 2
    case .code: return 3
    case .strikethrough: return 4
    case .mention: return 5
    case .url: return 6
    case .spoiler: return 7
    case .underline: return 8
    case .date: return 10
    case .quote: return 11
    }
}

private func runDraftFormat(_ state: Updated_ChatTextInputState, op: [UInt8]) -> Updated_ChatTextInputState {
    var input = op
    input.reserveCapacity(op.count + 32 + state.string.utf8.count + state.attributes.count * 25)
    draftEditsPut(UInt64(bitPattern: Int64(state.selectionRange.lowerBound)), &input)
    draftEditsPut(UInt64(bitPattern: Int64(state.selectionRange.upperBound)), &input)
    draftEditsPut(state.string, &input)
    var pres: [String: Int] = [:], uids: [Int64: Int] = [:], urls: [[UInt8]: Int] = [:], dates: [Int64: Int] = [:]
    draftEditsPut(UInt64(state.attributes.count), &input)
    for (i, attr) in state.attributes.enumerated() {
        let payload: Int
        switch attr {
        case let .pre(_, lang): let k = lang ?? ""; payload = pres[k] ?? { pres[k] = i; return i }()
        case let .uid(_, uid): payload = uids[uid] ?? { uids[uid] = i; return i }()
        case let .url(_, url): let k = Array(url.utf8); payload = urls[k] ?? { urls[k] = i; return i }()
        case let .date(_, d, f): let k = Int64(d) << 32 | Int64(UInt32(bitPattern: f?.rawValue ?? -1)); payload = dates[k] ?? { dates[k] = i; return i }()
        case let .quote(_, collapsed): payload = collapsed ? 1 : 0
        case .animated: payload = i
        default: payload = 0
        }
        input.append(UInt8(attr.weight))
        draftEditsPut(UInt64(bitPattern: Int64(attr.range.lowerBound)), &input)
        draftEditsPut(UInt64(bitPattern: Int64(attr.range.upperBound)), &input)
        draftEditsPut(UInt64(payload), &input)
    }
    guard let bytes = telegram_draft_format(0, input, input.count).bytes else { return state }
    var c = 0
    func nextU64() -> UInt64? {
        guard bytes.count - c >= 8 else { return nil }
        let v = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[c + $1]) << ($1 * 8) }
        c += 8; return v
    }
    guard let len = nextU64().flatMap(Int.init(exactly:)), len >= 0, len <= bytes.count - c else { return state }
    let text = String(decoding: bytes[c ..< c + len], as: UTF8.self); c += len
    guard let s0 = nextU64().map({ Int(Int64(bitPattern: $0)) }), let s1 = nextU64().map({ Int(Int64(bitPattern: $0)) }), s0 <= s1,
          let n = nextU64().flatMap(Int.init(exactly:)) else { return state }
    var out: [ChatTextInputAttribute] = []; out.reserveCapacity(n)
    for _ in 0 ..< n {
        guard c < bytes.count else { return state }
        let kind = bytes[c]; c += 1
        guard let lo = nextU64().map({ Int(Int64(bitPattern: $0)) }), let hi = nextU64().map({ Int(Int64(bitPattern: $0)) }),
              let p = nextU64().flatMap(Int.init(exactly:)), lo <= hi else { return state }
        let r = lo ..< hi
        switch kind {
        case 0: out.append(.bold(r)); case 1: out.append(.italic(r)); case 3: out.append(.code(r)); case 4: out.append(.strikethrough(r))
        case 7: out.append(.spoiler(r)); case 8: out.append(.underline(r)); case 11: out.append(.quote(r, p != 0)); case 12: out.append(.analyticsExcluded(r))
        case 2, 5, 6, 9, 10: guard p < state.attributes.count else { return state }; out.append(state.attributes[p].updateRange(r))
        default: return state
        }
    }
    guard c == bytes.count else { return state }
    return Updated_ChatTextInputState(normalized: text, attributes: out, selectionRange: s0 ..< s1)
}

public func chatTextInputAddFormattingAttribute(_ state: Updated_ChatTextInputState, style: ChatTextInputStyle) -> Updated_ChatTextInputState {
    guard !state.selectionRange.isEmpty else { return state }
    return runDraftFormat(state, op: [0, styleKind(style)])
}

public func chatTextInputClearFormattingAttributes(_ state: Updated_ChatTextInputState, style: ChatTextInputStyle? = nil) -> Updated_ChatTextInputState {
    guard !state.selectionRange.isEmpty else { return state }
    return runDraftFormat(state, op: [1, style.map(styleKind) ?? 255])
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
    draftEditsPut(UInt64(bitPattern: Int64(selectionRange.lowerBound)), &op)
    draftEditsPut(UInt64(bitPattern: Int64(selectionRange.upperBound)), &op)
    op.append((collapsed ? 1 : 0) | (doNotUpdateSelection ? 2 : 0))
    return runDraftFormat(state, op: op)
}

public func chatTextInputReplaceSelectedText(_ state: Updated_ChatTextInputState, selectionRange: Range<Int>, text: Updated_ChatTextInputState, inheritedAnalyticsExclusion: Bool = false) -> Updated_ChatTextInputState {
    guard selectionRange.lowerBound >= 0, selectionRange.upperBound <= state.length else { return state }
    var hasExcludedAnalytics = inheritedAnalyticsExclusion
    if !hasExcludedAnalytics && !selectionRange.isEmpty {
        hasExcludedAnalytics = state.attributes.contains { attribute in
            if case let .analyticsExcluded(range) = attribute { return range.overlaps(selectionRange) }
            return false
        }
    }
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
