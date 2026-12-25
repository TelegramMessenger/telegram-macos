import Foundation

public struct DocumentMarkdownText: Codable {
    public struct Component: Codable, Equatable {
        public let identity: Int
        public let kind: Int
        public let value: Int
        public let hint: String?
        public let columns: [Int]

        public init(identity: Int, kind: Int, value: Int = 0, hint: String? = nil, columns: [Int] = []) {
            self.identity = identity
            self.kind = kind
            self.value = value
            self.hint = hint
            self.columns = columns
        }

        fileprivate var isValidBlock: Bool {
            guard identity > 0, identity <= 100_000, value >= 0, value <= 1_000_000_000, (hint?.utf8.count ?? 0) <= 32768, columns.count <= 32 else { return false }
            for column in columns where column < 0 || column > 2 { return false }
            switch kind {
            case 0, 2, 3, 4, 5, 6, 7, 8, 9, 10: return true
            case 1: return value >= 1 && value <= 6
            case 11: return value < 32
            default: return false
            }
        }

        public var block: Block? {
            guard identity > 0, identity <= 100_000, value >= 0, value <= 1_000_000_000, (hint?.utf8.count ?? 0) <= 32768, columns.count <= 32, columns.allSatisfy({ (0 ... 2).contains($0) }) else { return nil }
            switch kind {
            case 0: return .paragraph
            case 1: return (1 ... 6).contains(value) ? .header(level: value) : nil
            case 2: return .orderedList
            case 3: return .unorderedList
            case 4: return .listItem(ordinal: value)
            case 5: return .codeBlock(languageHint: hint)
            case 6: return .blockQuote
            case 7: return .thematicBreak
            case 8: return .table(columns: columns.compactMap(Alignment.init))
            case 9: return .tableHeaderRow
            case 10: return .tableRow(rowIndex: value)
            case 11: return value < 32 ? .tableCell(columnIndex: value) : nil
            default: return nil
            }
        }
    }

    public enum Alignment: Int { case left, center, right }

    public enum Block: Equatable {
        case paragraph, orderedList, unorderedList, blockQuote, thematicBreak, tableHeaderRow
        case header(level: Int), listItem(ordinal: Int), codeBlock(languageHint: String?), table(columns: [Alignment]), tableRow(rowIndex: Int), tableCell(columnIndex: Int)
    }

    public struct InlineStyle: OptionSet {
        public static let emphasized = InlineStyle(rawValue: 1 << 0), stronglyEmphasized = InlineStyle(rawValue: 1 << 1), code = InlineStyle(rawValue: 1 << 2)
        public static let strikethrough = InlineStyle(rawValue: 1 << 5), softBreak = InlineStyle(rawValue: 1 << 6), lineBreak = InlineStyle(rawValue: 1 << 7), inlineHTML = InlineStyle(rawValue: 1 << 8)
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
    }

    public struct Run: Codable {
        public let location: Int
        public let length: Int
        public let components: [Component]
        public let inline: UInt
        public let link: String?
        public let image: String?
        public let alternate: String?

        public init(location: Int, length: Int, components: [Component], inline: UInt, link: String?, image: String?, alternate: String?) {
            self.location = location
            self.length = length
            self.components = components
            self.inline = inline
            self.link = link
            self.image = image
            self.alternate = alternate
        }
    }

    public let text: String
    public let runs: [Run]
    public let isValid: Bool

    public var isSanitized: Bool {
        isValid && runs.allSatisfy { $0.image == nil && ($0.link == nil || DocumentTextPolicy.safeLink($0.link) != nil) }
    }

    private enum CodingKeys: String, CodingKey { case text, runs }

    public init(text: String, runs: [Run]) {
        self.text = text
        self.runs = runs
        self.isValid = Self.validate(text: text, runs: runs)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(text: try container.decode(String.self, forKey: .text), runs: try container.decode([Run].self, forKey: .runs))
    }

    private static func validate(text: String, runs: [Run]) -> Bool {
        guard runs.count <= 20_000 else { return false }
        guard let utf16 = DocumentUTF16(text, maximum: 400_000) else { return false }
        var end = 0
        var nodes: [Int: (component: Component, parent: Int)] = [:]
        var totalStrings = 0
        for run in runs {
            guard run.location == end, run.length > 0, run.length <= utf16.count - end, utf16.boundary(end), utf16.boundary(end + run.length), run.components.count <= 128, run.inline <= 0x1ff else { return false }
            var parent = 0
            for component in run.components.reversed() {
                guard component.isValidBlock else { return false }
                if let node = nodes[component.identity] {
                    guard node.parent == parent, node.component == component else { return false }
                } else {
                    guard nodes.count < 10_000 else { return false }
                    nodes[component.identity] = (component, parent)
                }
                parent = component.identity
            }
            if let link = run.link {
                let count = link.utf8.count
                guard count <= 2_097_152, count <= 16_777_216 - totalStrings else { return false }
                totalStrings += count
            }
            if let image = run.image {
                let count = image.utf8.count
                guard count <= 2_097_152, count <= 16_777_216 - totalStrings else { return false }
                totalStrings += count
            }
            if let alternate = run.alternate {
                let count = alternate.utf8.count
                guard count <= 2_097_152, count <= 16_777_216 - totalStrings else { return false }
                totalStrings += count
            }
            end += run.length
        }
        return end == utf16.count
    }
}
