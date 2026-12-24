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

    private static func normalized(_ source: String) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(source.utf8.count)
        var previous: UInt8 = 0
        for byte in source.utf8 {
            switch byte {
            case 0: bytes.append(contentsOf: "\u{fffd}".utf8)
            case 0x0a where previous == 0x0d: break
            case 0x0d: bytes.append(0x0a)
            default: bytes.append(byte)
            }
            previous = byte
        }
        if bytes.starts(with: "\u{feff}".utf8) { bytes.removeFirst(3) }
        return bytes
    }

    private static func read(_ bytes: [UInt8], _ budget: inout DocumentMarkdownBudget) throws -> DocumentMarkdownText {
        let document = try DocumentMarkdownBlocks(bytes, &budget)
        var references = document.references
        var output = DocumentMarkdownOutput()
        for block in document.blocks {
            output.begin(block)
            guard !block.isRemoved else { continue }
            switch block.kind {
            case .thematicBreak: try output.add("\u{2e3b}")
            case .fencedCode: try output.add(String(decoding: block.content, as: UTF8.self))
            case .html: try output.add(String(decoding: block.content, as: UTF8.self), style: DocumentMarkdownText.blockHTMLIntent)
            case .indentedCode: try output.add(String(decoding: DocumentMarkdownLine.withoutBlankEnd(block.content), as: UTF8.self))
            case .paragraph, .heading, .cell:
                for piece in try DocumentMarkdownInlines.pieces(block.content, &references, &budget) {
                    try output.add(String(decoding: piece.text, as: UTF8.self), style: piece.style, target: piece.target)
                }
            case .document, .quote, .list, .item, .table, .row: break
            }
        }
        return output.markdown
    }
}
