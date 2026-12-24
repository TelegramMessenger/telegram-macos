import DocumentRecords
import Foundation

@available(macOS 12.0, *)
public enum DocumentMarkdownReader {
    public static func read(_ source: String) -> DocumentMarkdownText? { measured(source).markdown }

    static func measured(_ source: String) -> (markdown: DocumentMarkdownText?, steps: Int) {
        let bytes = normalized(source)
        var budget = DocumentMarkdownBudget(bytes: bytes.count)
        guard !source.isEmpty, bytes.count <= DocumentTextPolicy.maximumInputBytes * 3, let markdown = try? read(bytes, &budget) else { return (nil, budget.steps) }
        return (markdown.isSanitized ? markdown : nil, budget.steps)
    }

    private static let thematicBreakBytes = Array("\u{2e3b}".utf8)

    private static func normalized(_ source: String) -> [UInt8] {
        var raw = Array(source.utf8)
        var needsRewrite = false
        for byte in raw where byte == 0 || byte == 0x0d {
            needsRewrite = true
            break
        }
        if !needsRewrite {
            if raw.count >= 3, raw[0] == 0xef, raw[1] == 0xbb, raw[2] == 0xbf { raw.removeFirst(3) }
            return raw
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(raw.count)
        var previous: UInt8 = 0
        for byte in raw {
            switch byte {
            case 0: bytes.append(contentsOf: [0xef, 0xbf, 0xbd])
            case 0x0a where previous == 0x0d: break
            case 0x0d: bytes.append(0x0a)
            default: bytes.append(byte)
            }
            previous = byte
        }
        if bytes.count >= 3, bytes[0] == 0xef, bytes[1] == 0xbb, bytes[2] == 0xbf { bytes.removeFirst(3) }
        return bytes
    }

    private static func read(_ bytes: [UInt8], _ budget: inout DocumentMarkdownBudget) throws -> DocumentMarkdownText {
        let document = try DocumentMarkdownBlocks(bytes, &budget)
        var references = document.references
        var output = DocumentMarkdownOutput(capacity: bytes.count)
        for block in document.blocks {
            output.begin(block)
            guard !block.isRemoved else { continue }
            switch block.kind {
            case .thematicBreak: try output.add(Self.thematicBreakBytes[...])
            case .fencedCode: try output.add(block.content[...])
            case .html: try output.add(block.content[...], style: DocumentMarkdownText.blockHTMLIntent)
            case .indentedCode: try output.add(DocumentMarkdownLine.withoutBlankEnd(block.content))
            case .paragraph, .heading, .cell:
                for piece in try DocumentMarkdownInlines.pieces(block.content, &references, &budget) {
                    try output.add(piece.text[...], style: piece.style, target: piece.target)
                }
            case .document, .quote, .list, .item, .table, .row: break
            }
        }
        return output.markdown
    }
}
