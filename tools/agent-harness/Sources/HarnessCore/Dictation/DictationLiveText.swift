import Foundation

public struct DictationLiveWord: Equatable, Sendable {
    public var id: Int
    public var text: String
    public var committed: Bool

    public init(id: Int, text: String, committed: Bool) {
        self.id = id
        self.text = text
        self.committed = committed
    }
}

public struct DictationLiveWords: Equatable, Sendable {
    public static let visibleCharacters = 52

    public private(set) var words: [DictationLiveWord] = []
    private var nextID = 1

    public init() {
    }

    public static func split(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    @discardableResult
    public mutating func update(committed: String, volatile: String) -> Set<Int> {
        let incoming = Self.split(committed).map { ($0, true) } + Self.split(volatile).map { ($0, false) }
        var next: [DictationLiveWord] = []
        var fresh = Set<Int>()
        for (index, word) in incoming.enumerated() {
            if index < words.count, words[index].text == word.0 {
                next.append(DictationLiveWord(id: words[index].id, text: word.0, committed: word.1))
            } else {
                next.append(DictationLiveWord(id: nextID, text: word.0, committed: word.1))
                fresh.insert(nextID)
                nextID += 1
            }
        }
        words = next
        return fresh
    }

    public mutating func reset() {
        words = []
    }

    public var visible: [DictationLiveWord] {
        var length = 0
        var start = words.count
        while start > 0 {
            let added = words[start - 1].text.count + (start == words.count ? 0 : 1)
            if length + added > Self.visibleCharacters, start < words.count {
                break
            }
            length += added
            start -= 1
        }
        return Array(words[start...])
    }

    public var clipped: Bool {
        visible.count < words.count
    }
}

extension DotScopePalette {
    public static func text(dark: Bool) -> DotScopePalette {
        DotScopePalette(dark: dark, pose: DotScopePose(width: 0, height: 0, opacity: 1, scale: 1, softness: 0, cool: 0, fail: 0, glow: 0, grid: 0, live: 0, reveal: 0), saturation: 1)
    }
}

public struct DictationStableWords: Equatable, Sendable {
    public static let confirmations = 2

    private var previous: [String] = []
    private var counts: [Int] = []

    public init() {
    }

    public mutating func typeable(committed: String, volatile: String) -> String {
        let words = DictationLiveWords.split(volatile)
        var next: [Int] = []
        for (index, word) in words.enumerated() {
            let unchanged = index < previous.count && previous[index] == word && (index == 0 || next[index - 1] > 0)
            next.append(unchanged ? (index < counts.count ? counts[index] : 0) + 1 : 0)
        }
        previous = words
        counts = next
        var stable: [String] = []
        for index in words.indices.dropLast() where next[index] >= Self.confirmations {
            guard stable.count == index else { break }
            stable.append(words[index])
        }
        let head = DictationText.clean(committed)
        guard !stable.isEmpty else {
            return head
        }
        return DictationText.clean(DictationLanguageText.join(head, stable.joined(separator: " ")))
    }
}
