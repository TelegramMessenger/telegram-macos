import DocumentRecords
import Foundation

@available(macOS 12.0, *)
struct DocumentMarkdownOutput {
    private typealias Component = DocumentMarkdownText.Component

    private var textBytes: [UInt8] = []
    private var length = 0
    private var runs: [DocumentMarkdownText.Run] = []
    private var blocks: [(component: Component?, parent: Int)] = []
    private var path: [Component] = []
    private var identity = 0
    private var address: (written: [UInt8], value: String?) = ([], nil)

    init(capacity: Int = 0) {
        if capacity > 0 { textBytes.reserveCapacity(capacity) }
    }

    mutating func begin(_ block: DocumentMarkdownBlock) {
        let described: (kind: Int, value: Int)?
        switch block.kind {
        case .document, .html: described = nil
        case .paragraph: described = (0, 0)
        case let .heading(level): described = (1, level)
        case let .list(marker): described = (marker == 0x2d || marker == 0x2b || marker == 0x2a ? 3 : 2, 0)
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

    private static func utf16Count(_ bytes: ArraySlice<UInt8>) -> Int {
        var units = 0
        for b in bytes {
            if b < 0x80 { units += 1 } else if b >= 0xf0 { units += 2 } else if b >= 0xc0 { units += 1 }
        }
        return units
    }

    mutating func add(_ part: ArraySlice<UInt8>, style: UInt = 0, target: DocumentMarkdownPiece.Target? = nil) throws {
        guard !part.isEmpty else { return }
        let count = Self.utf16Count(part)
        guard count > 0 else { return }
        guard count <= DocumentTextPolicy.maximumTextUnits - length else { throw DocumentMarkdownRefusal.tooLarge }
        var link: String?
        if let target { link = address(of: target.destination) }
        let isImage = target?.isImage == true
        let title = target.flatMap { $0.title.isEmpty ? nil : String(decoding: $0.title, as: UTF8.self) }
        let runLink = isImage ? nil : link
        let runImage = isImage ? link : nil
        if let lastIndex = runs.indices.last {
            let last = runs[lastIndex]
            if last.inline == style, last.link == runLink, last.image == runImage, last.alternate == title, last.components == path {
                runs[lastIndex] = last.replacing(location: last.location, length: last.length + count)
                textBytes.append(contentsOf: part)
                length += count
                return
            }
        }
        guard runs.count < DocumentTextPolicy.maximumRuns else { throw DocumentMarkdownRefusal.tooLarge }
        runs.append(DocumentMarkdownText.Run(location: length, length: count, components: path, inline: style, link: runLink, image: runImage, alternate: title))
        textBytes.append(contentsOf: part)
        length += count
    }

    private mutating func address(of destination: [UInt8]) -> String? {
        if address.written != destination {
            if DocumentTextPolicy.isSimpleASCIIWebLink(destination) {
                address = (destination, String(decoding: destination, as: UTF8.self))
            } else {
                address = (destination, URL(string: DocumentMarkdownLinks.encoded(destination))?.absoluteString)
            }
        }
        return address.value
    }

    var markdown: DocumentMarkdownText {
        DocumentMarkdownText.withoutRawHTML(text: String(decoding: textBytes, as: UTF8.self), runs: runs.map(\.sanitized))
    }
}

@available(macOS 12.0, *)
private extension DocumentMarkdownText.Run {
    func replacing(location: Int, length: Int) -> Self {
        Self(location: location, length: length, components: components, inline: inline, link: link, image: image, alternate: alternate)
    }

    var sanitized: Self {
        guard link != nil || image != nil else { return self }
        return Self(location: location, length: length, components: components, inline: inline, link: link.flatMap(DocumentTextPolicy.safeLink), image: nil, alternate: alternate)
    }
}
