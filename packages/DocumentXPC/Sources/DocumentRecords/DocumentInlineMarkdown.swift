import Foundation

public struct DocumentInlineMarkdown: Codable {
    public struct Entity: Codable {
        public enum Kind: Codable, Equatable {
            case Bold, Italic, Code, Strikethrough, Spoiler
            case Pre(language: String?)
            case BlockQuote(isCollapsed: Bool)
            case TextUrl(url: String)
        }

        public let range: Range<Int>
        public let type: Kind

        public init(range: Range<Int>, type: Kind) {
            self.range = range
            self.type = type
        }
    }

    public let text: String
    public let entities: [Entity]
    public let wantsPage: Bool

    public init(text: String, entities: [Entity], wantsPage: Bool) {
        self.text = text
        self.entities = entities
        self.wantsPage = wantsPage
    }

    public var isLockedDown: Bool {
        !wantsPage && !entities.contains {
            if case .TextUrl = $0.type { return true }
            return false
        }
    }

    public var isValid: Bool {
        let bytes = Array(text.utf8)
        guard bytes.count <= DocumentTextPolicy.maximumInputBytes, entities.count <= DocumentTextPolicy.maximumRuns else { return false }
        var place = 0
        var units = 0
        var hasAttachment = false
        func reaches(_ index: Int) -> Bool {
            var cursor = place
            var count = units
            while count < index, cursor < bytes.count {
                let byte = bytes[cursor]
                if byte & 0xc0 != 0x80 {
                    count += byte < 0xf0 ? 1 : 2
                } else if byte == 0xbc, bytes[cursor - 1] == 0xbf, bytes[cursor - 2] == 0xef {
                    hasAttachment = true
                }
                cursor += 1
            }
            (place, units) = (cursor, count)
            return count == index
        }
        for entity in entities {
            guard !entity.range.isEmpty, reaches(entity.range.lowerBound), reaches(entity.range.upperBound) else { return false }
            switch entity.type {
            case let .TextUrl(url): guard DocumentTextPolicy.safeLink(url) != nil else { return false }
            case let .Pre(language): guard (language?.utf8.count ?? 0) <= 256 else { return false }
            default: break
            }
        }
        _ = reaches(.max)
        return units <= DocumentTextPolicy.maximumTextUnits && !hasAttachment
    }
}
