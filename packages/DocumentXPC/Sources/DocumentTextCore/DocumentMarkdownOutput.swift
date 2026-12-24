import DocumentRecords
import Foundation

@available(macOS 12.0, *)
struct DocumentMarkdownOutput {
    private typealias Component = DocumentMarkdownText.Component

    private var text = ""
    private var length = 0
    private var runs: [DocumentMarkdownText.Run] = []
    private var blocks: [(component: Component?, parent: Int)] = []
    private var path: [Component] = []
    private var identity = 0
    private var address: (written: [UInt8], value: String?) = ([], nil)

    mutating func begin(_ block: DocumentMarkdownBlock) {
        let described: (kind: Int, value: Int)?
        switch block.kind {
        case .document, .html: described = nil
        case .paragraph: described = (0, 0)
        case let .heading(level): described = (1, level)
        case let .list(marker): described = ("-+*".utf8.contains(marker) ? 3 : 2, 0)
        case .item: described = (4, block.value)
        case .indentedCode, .fencedCode: described = (5, 0)
        case .quote: described = (6, 0)
        case .thematicBreak: described = (7, 0)
        case .table: described = (8, 0)
        case .row: described = block.value == 0 ? (9, 0) : (10, block.value)
        case .cell: described = (11, block.value)
        }
        guard !block.isRemoved, let described else {
            blocks.append((nil, block.parent))
            path = components(from: block.parent)
            return
        }
        identity += 1
        let hint = block.info.isEmpty ? nil : String(decoding: block.info, as: UTF8.self)
        blocks.append((Component(identity: identity, kind: described.kind, value: described.value, hint: hint, columns: block.columns), block.parent))
        path = components(from: blocks.count - 1)
    }

    private func components(from block: Int) -> [Component] {
        var result: [Component] = [], index = block
        while index > 0 {
            if let component = blocks[index].component { result.append(component) }
            index = blocks[index].parent
        }
        return result
    }

    mutating func add(_ part: String, style: UInt = 0, target: DocumentMarkdownPiece.Target? = nil) throws {
        let count = part.utf16.count
        guard count > 0 else { return }
        guard count <= DocumentTextPolicy.maximumTextUnits - length else { throw DocumentMarkdownRefusal.tooLarge }
        var link: String?
        if let target { link = address(of: target.destination) }
        let isImage = target?.isImage == true
        let title = target.flatMap { $0.title.isEmpty ? nil : String(decoding: $0.title, as: UTF8.self) }
        var run = DocumentMarkdownText.Run(location: length, length: count, components: path, inline: style, link: isImage ? nil : link, image: isImage ? link : nil, alternate: title)
        if let last = runs.last, last.inline == run.inline, last.link == run.link, last.image == run.image, last.alternate == run.alternate, last.components == run.components {
            runs.removeLast()
            run = run.replacing(location: last.location, length: last.length + count)
        }
        guard runs.count < DocumentTextPolicy.maximumRuns else { throw DocumentMarkdownRefusal.tooLarge }
        runs.append(run)
        text += part
        length += count
    }

    private mutating func address(of destination: [UInt8]) -> String? {
        if address.written != destination { address = (destination, URL(string: DocumentMarkdownLinks.encoded(destination))?.absoluteString) }
        return address.value
    }

    var markdown: DocumentMarkdownText { DocumentMarkdownText.withoutRawHTML(text: text, runs: runs.map(\.sanitized)) }
}

@available(macOS 12.0, *)
private extension DocumentMarkdownText.Run {
    func replacing(location: Int, length: Int) -> Self {
        Self(location: location, length: length, components: components, inline: inline, link: link, image: image, alternate: alternate)
    }

    var sanitized: Self {
        Self(location: location, length: length, components: components, inline: inline, link: DocumentTextPolicy.safeLink(link), image: nil, alternate: alternate)
    }
}
