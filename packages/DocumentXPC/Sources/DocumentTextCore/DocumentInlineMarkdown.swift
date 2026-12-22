import Foundation
import DocumentRecords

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

    public var isValid: Bool {
        guard text.utf8.count <= DocumentTextPolicy.maximumInputBytes, text.utf16.count <= DocumentTextPolicy.maximumTextUnits,
              entities.count <= DocumentTextPolicy.maximumRuns, !text.utf16.contains(0xfffc) else { return false }
        let units = Array(text.utf16)
        var end = 0
        func boundary(_ index: Int) -> Bool {
            index == 0 || index == units.count || !(0xdc00...0xdfff).contains(units[index]) || !(0xd800...0xdbff).contains(units[index - 1])
        }
        for entity in entities {
            guard entity.range.lowerBound >= end, entity.range.upperBound <= units.count, !entity.range.isEmpty,
                  boundary(entity.range.lowerBound), boundary(entity.range.upperBound) else { return false }
            switch entity.type {
            case let .TextUrl(url): guard DocumentTextPolicy.safeLink(url) != nil else { return false }
            case let .Pre(language): guard (language?.utf8.count ?? 0) <= 256 else { return false }
            default: break
            }
            end = entity.range.upperBound
        }
        return true
    }
}
