import CodeHighlightCore

struct HighlightSpans {
    private static let deepest = 64
    private static let inside = UInt32.max
    private static let mostNodes = 65536

    private(set) var words: [UInt32] = []
    private let tokens: HighlightTokens
    private let offsets: [UInt32]
    private let capacity: Int
    private var position = 0
    private var nodes = 0

    init?(_ tokens: HighlightTokens, _ list: Int, _ text: [UInt8]) {
        self.tokens = tokens
        capacity = min(CodeHighlightLimits.maximumSpans, max(1, text.count)) * 3
        var offset: UInt32 = 0, offsets: [UInt32] = []
        offsets.reserveCapacity(text.count + 1)
        for byte in text {
            let isInside = byte & 0xc0 == 0x80
            offsets.append(isInside ? Self.inside : offset)
            if !isInside { offset += byte < 0xf0 ? 1 : 2 }
        }
        offsets.append(offset)
        self.offsets = offsets
        guard visit(list, 0, 0), position == text.count else { return nil }
    }

    private mutating func visit(_ list: Int, _ kind: UInt32, _ depth: Int) -> Bool {
        guard depth <= Self.deepest else { return false }
        var node = tokens.first(in: list)
        while node != list {
            let item = tokens[node]
            nodes += 1
            guard nodes <= Self.mostNodes, item.isToken ? visit(item.children, item.kind == 0 ? kind : item.kind, depth + 1) : add(item.length, kind) else { return false }
            node = item.next
        }
        return true
    }

    private mutating func add(_ length: Int, _ kind: UInt32) -> Bool {
        guard length <= offsets.count - 1 - position else { return false }
        let start = offsets[position], end = offsets[position + length]
        guard start != Self.inside, end != Self.inside else { return false }
        position += length
        guard kind != 0, start < end else { return true }
        if words.count >= 3, words[words.count - 1] == kind, words[words.count - 3] + words[words.count - 2] == start {
            words[words.count - 2] += end - start
            return true
        }
        guard words.count < capacity else { return false }
        words.append(start)
        words.append(end - start)
        words.append(kind)
        return true
    }
}
