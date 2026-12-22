import DocumentRecords
import Foundation

public enum DocumentInlineMarkdownWire {
    private static let magic = Data([68, 79, 67, 73, 78, 76, 78, 1])
    private static let maximumLinkBytes = 8192
    private static let maximumLanguageBytes = 256

    public static func encode(_ value: DocumentInlineMarkdown) -> Data? {
        guard value.isValid else { return nil }
        var writer = DocumentWireWriter(data: Data(capacity: 20 + value.text.utf8.count + value.entities.count * 12))
        writer.data.append(magic)
        writer.integer(value.wantsPage ? 1 : 0)
        writer.string(value.text)
        writer.integer(value.entities.count)
        for entity in value.entities {
            writer.integer(entity.range.lowerBound)
            writer.integer(entity.range.count)
            switch entity.type {
            case .Bold: writer.integer(0)
            case .Italic: writer.integer(1)
            case .Code: writer.integer(2)
            case .Strikethrough: writer.integer(3)
            case .Spoiler: writer.integer(4)
            case let .BlockQuote(isCollapsed): writer.integer(isCollapsed ? 6 : 5)
            case let .TextUrl(url):
                writer.integer(7)
                writer.string(url)
            case .Pre(language: nil): writer.integer(8)
            case let .Pre(language?):
                writer.integer(9)
                writer.string(language)
            }
        }
        return writer.data.count <= DocumentLimits.maximumReplyBytes ? writer.data : nil
    }

    public static func decode(_ data: Data) -> DocumentInlineMarkdown? {
        guard data.count <= DocumentLimits.maximumReplyBytes, data.starts(with: magic) else { return nil }
        do {
            var reader = DocumentWireReader(data: data)
            let wantsPage = try reader.integer()
            let text = try reader.string(limit: DocumentTextPolicy.maximumInputBytes)
            let count = try reader.integer()
            guard wantsPage <= 1, count <= DocumentTextPolicy.maximumRuns, count <= (data.count - reader.offset) / 12 else { throw DocumentWireError.invalid }
            var entities: [DocumentInlineMarkdown.Entity] = []
            entities.reserveCapacity(count)
            for _ in 0 ..< count {
                let location = try reader.integer()
                let length = try reader.integer()
                entities.append(.init(range: location ..< location + length, type: try kind(&reader)))
            }
            let value = DocumentInlineMarkdown(text: text, entities: entities, wantsPage: wantsPage == 1)
            guard reader.offset == data.count, value.isValid else { throw DocumentWireError.invalid }
            return value
        } catch { return nil }
    }

    private static func kind(_ reader: inout DocumentWireReader) throws -> DocumentInlineMarkdown.Entity.Kind {
        switch try reader.integer() {
        case 0: return .Bold
        case 1: return .Italic
        case 2: return .Code
        case 3: return .Strikethrough
        case 4: return .Spoiler
        case 5: return .BlockQuote(isCollapsed: false)
        case 6: return .BlockQuote(isCollapsed: true)
        case 7: return .TextUrl(url: try reader.string(limit: maximumLinkBytes))
        case 8: return .Pre(language: nil)
        case 9: return .Pre(language: try reader.string(limit: maximumLanguageBytes))
        default: throw DocumentWireError.invalid
        }
    }
}
