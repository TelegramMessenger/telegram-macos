import Foundation

public enum ChatTextSelectionGranularity: Equatable {
    case character
    case word
    case paragraph

    public init(clickCount: Int) {
        if clickCount >= 3 {
            self = .paragraph
        } else if clickCount == 2 {
            self = .word
        } else {
            self = .character
        }
    }
}

public struct SelectionUnits {
    private let text: NSString
    private let link: (Int) -> NSRange?
    private let quote: (Int) -> NSRange?
    private let doubleClick: (Int) -> NSRange

    public init(_ text: String, link: @escaping (Int) -> NSRange?, quote: @escaping (Int) -> NSRange?, doubleClick: @escaping (Int) -> NSRange) {
        self.text = text as NSString
        self.link = link
        self.quote = quote
        self.doubleClick = doubleClick
    }

    public func unit(_ granularity: ChatTextSelectionGranularity, at index: Int) -> NSRange {
        let index = min(max(0, index), text.length - 1)
        switch granularity {
        case .character: return NSRange(location: index, length: 1)
        case .word: return doubleClick(index)
        case .paragraph: return paragraphRange(at: index)
        }
    }

    public func extended(_ range: NSRange, by granularity: ChatTextSelectionGranularity, anchor: () -> Int?) -> NSRange {
        guard granularity != .character, text.length > 0 else { return range }
        var lower: Int?
        var upper: Int?
        func include(_ index: Int) {
            let unit = unit(granularity, at: index)
            guard unit.location != NSNotFound else { return }
            lower = min(lower ?? unit.location, unit.location)
            upper = max(upper ?? NSMaxRange(unit), NSMaxRange(unit))
        }
        if range.location != NSNotFound, range.length > 0 {
            include(range.location)
            include(NSMaxRange(range) - 1)
        }
        if let index = anchor(), index >= 0, index < text.length { include(index) }
        guard let lower, let upper, upper > lower else { return range }
        return NSRange(location: lower, length: min(upper, text.length) - lower)
    }

    public func paragraphRange(at index: Int) -> NSRange {
        let length = text.length
        var first = index, last = index
        var firstFound = false, lastFound = false
        if let block = quote(index) {
            first = block.location - 1
            last = NSMaxRange(block) + 1
            firstFound = true
            lastFound = true
        }
        while (first > 0 && !firstFound) || (last < length - 1 && !lastFound) {
            firstFound = text.character(at: first) == 0x0A
            lastFound = text.character(at: last) == 0x0A
            if first > 0, !firstFound { first -= 1 }
            if last < length - 1, !lastFound { last += 1 }
        }
        if lastFound { last = max(min(last, length - 1) - 1, 0) }
        if firstFound { first = min(first + 1, length - 1) }
        let location = max(0, min(first, length))
        return NSRange(location: location, length: max(0, min(last + 1 - first, length - location)))
    }

    public func wordRange(at start: Int) -> NSRange {
        if let link = link(start), link.location != NSNotFound { return link }
        let length = text.length
        var range = NSRange(location: start, length: 1)
        if let block = quote(start) {
            range = block
        } else if isWord(start) {
            var previous = start
            var next = start
            while true {
                var continuesBack = isWord(previous) && quote(previous) == nil
                var continuesForward = isWord(next) && quote(next) == nil
                if continuesBack && previous > 0 { previous -= 1 }
                if continuesForward && next < length - 1 { next += 1 }
                range.location = continuesBack ? previous : previous + 1
                range.length = next - range.location
                if previous == 0 { continuesBack = false }
                if next == length - 1 {
                    continuesForward = false
                    if isWord(next) { range.length += 1 }
                }
                if !continuesBack && !continuesForward { break }
            }
        }
        return NSRange(location: max(range.location, 0), length: min(max(range.length, 0), length))
    }

    private func isWord(_ index: Int) -> Bool {
        let rest = text.substring(with: NSRange(location: index, length: 1)).trimmingCharacters(in: .alphanumerics)
        return rest == "" || rest == "_" || rest == "\u{FFFD}"
    }
}
