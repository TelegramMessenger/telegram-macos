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
        guard text.utf8.count <= DocumentTextPolicy.maximumInputBytes, entities.count <= DocumentTextPolicy.maximumRuns,
              let utf16 = DocumentUTF16(text, maximum: DocumentTextPolicy.maximumTextUnits, inline: true) else { return false }
        var end = 0
        for entity in entities {
            let range = entity.range
            guard !range.isEmpty, range.lowerBound >= end, range.upperBound <= utf16.count, utf16.boundary(range.lowerBound), utf16.boundary(range.upperBound) else { return false }
            end = range.upperBound
            switch entity.type {
            case let .TextUrl(url): guard DocumentTextPolicy.safeLink(url) != nil else { return false }
            case let .Pre(language): guard (language?.utf8.count ?? 0) <= 256 else { return false }
            default: break
            }
        }
        return true
    }
}
