import Foundation
import Postbox
import TelegramCore
import TelegramRust

extension String {
    func replacingUnits(in range: Range<Int>, with text: String) -> String {
        #if canImport(ObjectiveC)
        return (self as NSString).replacingCharacters(in: NSRange(range), with: text)
        #else
        let start = utf16.index(startIndex, offsetBy: range.lowerBound), end = utf16.index(start, offsetBy: range.count)
        guard start.samePosition(in: unicodeScalars) != nil, end.samePosition(in: unicodeScalars) != nil else {
            return String(decoding: Array(utf16[..<start]) + Array(text.utf16) + Array(utf16[end...]), as: UTF16.self)
        }
        return String(self[..<start]) + text + String(self[end...])
        #endif
    }
}

public struct Updated_ChatTextInputState: Equatable {
    public private(set) var string: String
    public private(set) var attributes: [ChatTextInputAttribute]
    public var selectionRange: Range<Int>

    public init() {
        self.string = ""
        self.attributes = []
        self.selectionRange = 0 ..< 0
    }

    public init(string: String, attributes: [ChatTextInputAttribute] = [], selectionRange: Range<Int>? = nil) {
        let length = string.utf16.count
        self.string = string
        self.attributes = chatTextInputNormalizedAttributes(attributes, length: length)
        self.selectionRange = selectionRange ?? length ..< length
    }

    public var length: Int {
        string.utf16.count
    }

    public static func == (lhs: Updated_ChatTextInputState, rhs: Updated_ChatTextInputState) -> Bool {
        lhs.selectionRange == rhs.selectionRange && lhs.attributes == rhs.attributes && lhs.string.utf8.elementsEqual(rhs.string.utf8)
    }

    public func textInputState() -> ChatTextInputState {
        ChatTextInputState(inputText: string, selectionRange: selectionRange, attributes: attributes)
    }

    public var hasExcludedAnalytics: Bool {
        attributes.contains { attribute in
            if case .analyticsExcluded = attribute { return true }
            return false
        }
    }

    public var excludingAnalytics: Updated_ChatTextInputState {
        guard length > 0 else { return self }
        return Updated_ChatTextInputState(string: string, attributes: attributes + [.analyticsExcluded(0 ..< length)], selectionRange: selectionRange)
    }

    public var trimmed: Updated_ChatTextInputState {
        var text = string
        if text.unicodeScalars.contains(where: { $0 == "\u{2028}" || $0 == "\u{fffc}" }) {
            text = String(String.UnicodeScalarView(text.unicodeScalars.map { $0 == "\u{2028}" || $0 == "\u{fffc}" ? "\n" : $0 }))
        }
        let units = text as NSString
        let whitespace = CharacterSet.whitespacesAndNewlines
        var lower = 0
        while lower < units.length, let scalar = Unicode.Scalar(units.character(at: lower)), whitespace.contains(scalar) {
            lower += 1
        }
        var upper = units.length
        while upper > lower {
            let composed = units.rangeOfComposedCharacterSequence(at: upper - 1)
            let start = max(composed.location, lower)
            guard units.rangeOfCharacter(from: whitespace, options: [], range: NSMakeRange(start, upper - start)).location != NSNotFound else { break }
            upper -= 1
        }
        let replaced = Updated_ChatTextInputState(string: text, attributes: attributes, selectionRange: 0 ..< 0)
        guard lower > 0 || upper < units.length else { return replaced }
        return replaced.fragment(in: lower ..< upper)
    }

    public func fragment(in range: Range<Int>) -> Updated_ChatTextInputState {
        let range = range.clamped(to: 0 ..< length)
        let text = (string as NSString).substring(with: NSRange(range))
        let attributes: [ChatTextInputAttribute] = self.attributes.compactMap { attribute in
            let lower = max(attribute.range.lowerBound, range.lowerBound)
            let upper = min(attribute.range.upperBound, range.upperBound)
            guard lower < upper else { return nil }
            return attribute.updateRange(lower - range.lowerBound ..< upper - range.lowerBound)
        }
        return Updated_ChatTextInputState(string: text, attributes: attributes, selectionRange: 0 ..< 0)
    }

    public func replacing(_ range: Range<Int>, with fragment: Updated_ChatTextInputState) -> Updated_ChatTextInputState {
        replace(range, with: fragment, inheritingAt: nil, where: { _ in false })
    }

    public func replacingCharacters(in range: Range<Int>, with text: String) -> Updated_ChatTextInputState {
        let range = range.clamped(to: 0 ..< length)
        guard !text.isEmpty else { return replacing(range, with: Updated_ChatTextInputState()) }
        let source = !range.isEmpty || range.lowerBound == 0 ? range.lowerBound : range.lowerBound - 1
        return replacing(range, with: Updated_ChatTextInputState(string: text), inheritingAt: source) { _ in true }
    }

    public func replacing(_ range: Range<Int>, with fragment: Updated_ChatTextInputState, inheritingAt source: Int, where inherits: (ChatTextInputAttribute) -> Bool) -> Updated_ChatTextInputState {
        replace(range, with: fragment, inheritingAt: fragment.length > 0 ? source : nil, where: inherits)
    }

    private func replace(_ range: Range<Int>, with fragment: Updated_ChatTextInputState, inheritingAt source: Int?, where inherits: (ChatTextInputAttribute) -> Bool) -> Updated_ChatTextInputState {
        let range = range.clamped(to: 0 ..< length)
        let inserted = fragment.length
        let delta = inserted - range.count
        var result: [ChatTextInputAttribute] = []
        result.reserveCapacity(attributes.count + fragment.attributes.count)
        for attribute in attributes {
            let bounds = attribute.range
            if let source, bounds.contains(source), inherits(attribute) {
                let upper = bounds.upperBound > range.upperBound ? bounds.upperBound + delta : range.lowerBound + inserted
                result.append(attribute.updateRange(min(bounds.lowerBound, range.lowerBound) ..< upper))
            } else if bounds.upperBound <= range.lowerBound {
                result.append(attribute)
            } else if bounds.lowerBound >= range.upperBound {
                result.append(attribute.updateRange(bounds.lowerBound + delta ..< bounds.upperBound + delta))
            } else {
                let hasLeft = bounds.lowerBound < range.lowerBound
                let hasRight = bounds.upperBound > range.upperBound
                if hasLeft && hasRight && inserted == 0 {
                    result.append(attribute.updateRange(bounds.lowerBound ..< bounds.upperBound + delta))
                } else {
                    if hasLeft {
                        result.append(attribute.updateRange(bounds.lowerBound ..< range.lowerBound))
                    }
                    if hasRight {
                        result.append(attribute.updateRange(range.upperBound + delta ..< bounds.upperBound + delta))
                    }
                }
            }
        }
        for attribute in fragment.attributes {
            result.append(attribute.updateRange(attribute.range.lowerBound + range.lowerBound ..< attribute.range.upperBound + range.lowerBound))
        }
        let updated = string.replacingUnits(in: range, with: fragment.string)
        let end = range.lowerBound + inserted
        return Updated_ChatTextInputState(string: updated, attributes: result, selectionRange: end ..< end)
    }

    init(normalized string: String, attributes: [ChatTextInputAttribute], selectionRange: Range<Int>) { (self.string, self.attributes, self.selectionRange) = (string, attributes, selectionRange) }

    public var fencingPreBlocks: Updated_ChatTextInputState {
        let input = draftEditsInput(string, attributes)
        guard let bytes = telegram_draft_fence(0, input, input.count).bytes, let decoded = draftEditsDecode(bytes, attributes: attributes) else { return self }
        return Updated_ChatTextInputState(normalized: decoded.text, attributes: decoded.attributes, selectionRange: decoded.selection)
    }

    public func inserting(_ text: Updated_ChatTextInputState, replacing range: Range<Int>) -> Updated_ChatTextInputState {
        let inherits = range.lowerBound - 1 >= 0 && text.attributes.allSatisfy { attribute in
            switch attribute {
            case .animated, .uid, .url, .date: return true
            default: return false
            }
        }
        guard inherits else { return replacing(range, with: text) }
        return replacing(range, with: text, inheritingAt: range.lowerBound - 1) { attribute in
            switch attribute {
            case .animated:
                return false
            case .uid, .url, .date:
                let insertedHasKind = text.attributes.contains { candidate in
                    guard candidate.range.contains(0) else { return false }
                    switch (attribute, candidate) {
                    case (.uid, .uid), (.url, .url), (.date, .date): return true
                    default: return false
                    }
                }
                return range.lowerBound > attribute.range.lowerBound && range.lowerBound < attribute.range.upperBound && range.upperBound <= attribute.range.upperBound && !insertedHasKind
            default:
                return true
            }
        }
    }

    public func replacingSelection(with fragment: Updated_ChatTextInputState, range: Range<Int>? = nil) -> Updated_ChatTextInputState {
        replacing(range ?? selectionRange, with: fragment)
    }

    public func removing(_ style: ChatTextInputStyle, in range: Range<Int>) -> Updated_ChatTextInputState {
        removing(range) { style.matches($0) }
    }

    func removing(_ range: Range<Int>, where matches: (ChatTextInputAttribute) -> Bool) -> Updated_ChatTextInputState {
        guard !range.isEmpty else { return self }
        var result: [ChatTextInputAttribute] = []
        result.reserveCapacity(attributes.count)
        for attribute in attributes {
            let bounds = attribute.range
            guard matches(attribute), bounds.overlaps(range) else {
                result.append(attribute)
                continue
            }
            if bounds.lowerBound < range.lowerBound {
                result.append(attribute.updateRange(bounds.lowerBound ..< range.lowerBound))
            }
            if bounds.upperBound > range.upperBound {
                result.append(attribute.updateRange(range.upperBound ..< bounds.upperBound))
            }
        }
        return Updated_ChatTextInputState(string: string, attributes: result, selectionRange: selectionRange)
    }

    public func adding(_ attribute: ChatTextInputAttribute) -> Updated_ChatTextInputState {
        Updated_ChatTextInputState(string: string, attributes: attributes + [attribute], selectionRange: selectionRange)
    }
}

extension Updated_ChatTextInputState {
    public static func animated(_ file: TelegramMediaFile, text: String, info: ItemCollectionId? = nil) -> Updated_ChatTextInputState {
        Updated_ChatTextInputState(string: text, attributes: [.animated(0 ..< text.utf16.count, text, file.fileId.id, file, info)])
    }

    public static func animated(_ fileId: Int64, text: String, info: ItemCollectionId? = nil) -> Updated_ChatTextInputState {
        Updated_ChatTextInputState(string: text, attributes: [.animated(0 ..< text.utf16.count, text, fileId, nil, info)])
    }

    public func appending(_ other: Updated_ChatTextInputState) -> Updated_ChatTextInputState {
        replacing(length ..< length, with: other)
    }
}

public enum ChatTextInputStyle: Equatable {
    case bold
    case italic
    case code
    case pre
    case strikethrough
    case underline
    case spoiler
    case quote
    case url
    case mention
    case date

    public func matches(_ attribute: ChatTextInputAttribute) -> Bool {
        switch (self, attribute) {
        case (.bold, .bold), (.italic, .italic), (.code, .code), (.pre, .pre), (.strikethrough, .strikethrough),
             (.underline, .underline), (.spoiler, .spoiler), (.quote, .quote), (.url, .url), (.mention, .uid), (.date, .date):
            return true
        default:
            return false
        }
    }

    func attribute(_ range: Range<Int>) -> ChatTextInputAttribute? {
        switch self {
        case .bold: return .bold(range)
        case .italic: return .italic(range)
        case .code: return .code(range)
        case .strikethrough: return .strikethrough(range)
        case .underline: return .underline(range)
        case .spoiler: return .spoiler(range)
        case .quote: return .quote(range, false)
        case .pre, .url, .mention, .date: return nil
        }
    }
}

private func chatTextInputValueKey(_ attribute: ChatTextInputAttribute) -> Int? {
    switch attribute {
    case .url: return 0
    case .uid: return 1
    case .date: return 2
    case .pre: return 3
    case .quote: return 4
    case .animated: return 5
    default: return nil
    }
}

private func chatTextInputOverlappingValues(_ attributes: [ChatTextInputAttribute]) -> Set<Int> {
    var values: [(key: Int, range: Range<Int>, index: Int)] = []
    for (index, attribute) in attributes.enumerated() {
        if let key = chatTextInputValueKey(attribute) { values.append((key, attribute.range, index)) }
    }
    values.sort { $0.key != $1.key ? $0.key < $1.key : $0.range.lowerBound < $1.range.lowerBound }
    var overlapping: Set<Int> = []
    var end = 0
    for (previous, value) in zip(values, values.dropFirst()) {
        guard previous.key == value.key else {
            end = 0
            continue
        }
        end = max(end, previous.range.upperBound)
        if previous.range.upperBound > value.range.lowerBound { overlapping.insert(previous.index) }
        if end > value.range.lowerBound { overlapping.insert(value.index) }
    }
    return overlapping
}

private func chatTextInputResolvedOverlaps(_ attributes: [ChatTextInputAttribute]) -> [ChatTextInputAttribute] {
    let overlapping = chatTextInputOverlappingValues(attributes)
    guard !overlapping.isEmpty else { return attributes }
    var resolved: [ChatTextInputAttribute] = []
    resolved.reserveCapacity(attributes.count)
    for (index, attribute) in attributes.enumerated() {
        if overlapping.contains(index), let key = chatTextInputValueKey(attribute), resolved.contains(where: { chatTextInputValueKey($0) == key && $0.range.overlaps(attribute.range) && !$0.isSameAttribute(attribute) }) {
            let range = attribute.range
            resolved = resolved.flatMap { earlier -> [ChatTextInputAttribute] in
                guard chatTextInputValueKey(earlier) == key, earlier.range.overlaps(range), !earlier.isSameAttribute(attribute) else { return [earlier] }
                var pieces: [ChatTextInputAttribute] = []
                if earlier.range.lowerBound < range.lowerBound { pieces.append(earlier.updateRange(earlier.range.lowerBound ..< range.lowerBound)) }
                if earlier.range.upperBound > range.upperBound { pieces.append(earlier.updateRange(range.upperBound ..< earlier.range.upperBound)) }
                return pieces
            }
        }
        resolved.append(attribute)
    }
    return resolved
}

private func chatTextInputJoinedRanges(_ ranges: [Range<Int>]) -> [Range<Int>] {
    var joined: [Range<Int>] = []
    for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
        if let last = joined.last, last.upperBound >= range.lowerBound {
            joined[joined.count - 1] = last.lowerBound ..< max(last.upperBound, range.upperBound)
        } else {
            joined.append(range)
        }
    }
    return joined
}

private func chatTextInputPieces(of range: Range<Int>, outside blocks: [Range<Int>]) -> [Range<Int>] {
    var low = 0, high = blocks.count
    while low < high {
        let middle = (low + high) / 2
        if blocks[middle].upperBound <= range.lowerBound { low = middle + 1 } else { high = middle }
    }
    var pieces: [Range<Int>] = []
    var start = range.lowerBound
    for block in blocks[low...] {
        guard block.lowerBound < range.upperBound else { break }
        if start < block.lowerBound { pieces.append(start ..< block.lowerBound) }
        start = block.upperBound
    }
    if start < range.upperBound { pieces.append(start ..< range.upperBound) }
    return pieces
}

package func chatTextInputNormalizedAttributes(_ attributes: [ChatTextInputAttribute], length: Int) -> [ChatTextInputAttribute] {
    guard !attributes.isEmpty else { return [] }
    var clipped: [ChatTextInputAttribute] = []
    clipped.reserveCapacity(attributes.count)
    var pres: [Range<Int>] = []
    for attribute in attributes {
        let lower = max(0, attribute.range.lowerBound)
        let upper = min(length, attribute.range.upperBound)
        guard lower < upper else { continue }
        var attribute = lower == attribute.range.lowerBound && upper == attribute.range.upperBound ? attribute : attribute.updateRange(lower ..< upper)
        if case let .pre(range, language) = attribute {
            if language == nil {
                attribute = .pre(range, "")
            }
            pres.append(range)
        }
        clipped.append(attribute)
    }
    clipped = chatTextInputResolvedOverlaps(clipped)
    if !pres.isEmpty {
        let blocks = chatTextInputJoinedRanges(pres)
        clipped = clipped.flatMap { attribute -> [ChatTextInputAttribute] in
            guard case .code = attribute else { return [attribute] }
            return chatTextInputPieces(of: attribute.range, outside: blocks).map { attribute.updateRange($0) }
        }
    }
    clipped.sort { lhs, rhs in
        if lhs.weight != rhs.weight { return lhs.weight < rhs.weight }
        if lhs.range.lowerBound != rhs.range.lowerBound { return lhs.range.lowerBound < rhs.range.lowerBound }
        return lhs.range.upperBound < rhs.range.upperBound
    }
    var merged: [ChatTextInputAttribute] = []
    merged.reserveCapacity(clipped.count)
    for attribute in clipped {
        if var last = merged.last, last.isSameAttribute(attribute), last.intersectsOrAdjacent(with: attribute) {
            last.merge(with: attribute)
            merged[merged.count - 1] = last
        } else {
            merged.append(attribute)
        }
    }
    return merged
}

func draftEditsPut(_ value: UInt64, _ out: inout [UInt8]) { for s in stride(from: 0, to: 64, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> s)) } }
func draftEditsPut(_ value: String, _ out: inout [UInt8]) { draftEditsPut(UInt64(value.utf8.count), &out); out.append(contentsOf: value.utf8) }
func draftEditsInput(_ text: String, _ attributes: [ChatTextInputAttribute]) -> [UInt8] {
    var input = [UInt8]()
    input.reserveCapacity(text.utf8.count + attributes.count * 25 + 24)
    draftEditsPut(text, &input)
    var languages = [String](), indices = [[UInt8]: Int]()
    for case let .pre(_, lang) in attributes {
        let language = lang ?? ""
        let key = Array(language.utf8)
        if indices[key] == nil {
            indices[key] = languages.count
            languages.append(language)
        }
    }
    draftEditsPut(UInt64(languages.count), &input)
    for language in languages { draftEditsPut(language, &input) }
    draftEditsPutMarks(attributes, languages: indices, &input)
    return input
}

func draftEditsPutMarks(_ attributes: [ChatTextInputAttribute], languages: [[UInt8]: Int]?, _ out: inout [UInt8]) {
    var pres: [String: Int] = [:], uids: [Int64: Int] = [:], urls: [[UInt8]: Int] = [:], dates: [Int64: Int] = [:]
    draftEditsPut(UInt64(attributes.count), &out)
    for (i, attr) in attributes.enumerated() {
        let payload: Int
        switch attr {
        case let .pre(_, lang): let k = lang ?? ""; payload = languages?[Array(k.utf8)] ?? pres[k] ?? { pres[k] = i; return i }()
        case let .uid(_, uid): payload = uids[uid] ?? { uids[uid] = i; return i }()
        case let .url(_, url): let k = Array(url.utf8); payload = urls[k] ?? { urls[k] = i; return i }()
        case let .date(_, d, f): let k = Int64(d) << 32 | Int64(UInt32(bitPattern: f?.rawValue ?? -1)); payload = dates[k] ?? { dates[k] = i; return i }()
        case .quote, .animated: payload = i
        default: payload = 0
        }
        out.append(UInt8(attr.weight)); draftEditsPut(UInt64(bitPattern: Int64(attr.range.lowerBound)), &out); draftEditsPut(UInt64(bitPattern: Int64(attr.range.upperBound)), &out); draftEditsPut(UInt64(payload), &out)
    }
}
func draftEditsDecode(_ bytes: [UInt8], attributes: [ChatTextInputAttribute]) -> (text: String, selection: Range<Int>, attributes: [ChatTextInputAttribute])? {
    var c = 0
    func nextU64() -> UInt64? { guard bytes.count - c >= 8 else { return nil }; let v = (0 ..< 8).reduce(UInt64(0)) { $0 | UInt64(bytes[c + $1]) << ($1 * 8) }; c += 8; return v }
    guard let len = nextU64().flatMap(Int.init(exactly:)), len >= 0, len <= bytes.count - c else { return nil }
    let text = String(decoding: bytes[c ..< c + len], as: UTF8.self); c += len
    guard let s0 = nextU64().flatMap(Int.init(exactly:)), let s1 = nextU64().flatMap(Int.init(exactly:)), s0 <= s1, let n = nextU64().flatMap(Int.init(exactly:)) else { return nil }
    var out: [ChatTextInputAttribute] = []; out.reserveCapacity(n)
    for _ in 0 ..< n {
        guard c < bytes.count else { return nil }
        let kind = bytes[c]; c += 1
        guard let lo = nextU64().map({ Int(Int64(bitPattern: $0)) }), let hi = nextU64().map({ Int(Int64(bitPattern: $0)) }), let p = nextU64().flatMap(Int.init(exactly:)), lo <= hi else { return nil }
        let r = lo ..< hi
        switch kind {
        case 0: out.append(.bold(r)); case 1: out.append(.italic(r)); case 3: out.append(.code(r)); case 4: out.append(.strikethrough(r))
        case 7: out.append(.spoiler(r)); case 8: out.append(.underline(r)); case 12: out.append(.analyticsExcluded(r))
        case 2, 5, 6, 9, 10, 11: guard p < attributes.count else { return nil }; out.append(attributes[p].updateRange(r))
        default: return nil
        }
    }
    return c == bytes.count ? (text, s0 ..< s1, out) : nil
}
