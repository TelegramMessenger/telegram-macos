import AppKit
import InlineStickerLayer
import LoomCore
import LoomAppKit; import ColorEquality
import LoomUI
import Postbox
import TelegramCore

public final class ChatTextComposer {
    struct Cell {
        var font: NSFont
        var color: NSColor?
        var link: Int?
        var sticker: Int?

        func sameRun(_ other: Cell) -> Bool {
            font == other.font && color == other.color && sticker == other.sticker
        }
    }

    private let storage = NSMutableString()
    private var cells: [Cell] = []
    private var linkValues: [Any] = []
    private var stickers: [InlineStickerItem] = []

    public init() {}

    public convenience init(_ string: String, color: NSColor? = nil, font: NSFont = .normal(.text)) {
        self.init()
        append(string: string, color: color, font: font)
    }

    public convenience init(boldMarked text: String, color: NSColor? = nil, font: NSFont, bold: NSFont) {
        self.init(text, color: color, font: font)
        detectBoldColorInString(with: bold)
    }

    public static func sticker(_ item: InlineStickerItem, text: String = ChatListPreviewText.clown, color: NSColor? = nil, font: NSFont = .normal(.text)) -> ChatTextComposer {
        let result = ChatTextComposer(text, color: color, font: font)
        result.stickers = [item]
        for index in result.cells.indices { result.cells[index].sticker = 0 }
        return result
    }

    public var string: String { storage as String }
    public var length: Int { storage.length }
    public var range: NSRange { NSRange(location: 0, length: storage.length) }

    @discardableResult
    public func append(string: String?, color: NSColor? = nil, font: NSFont = .normal(.text)) -> NSRange {
        guard let string else { return NSRange(location: 0, length: 0) }
        let location = storage.length
        storage.append(string)
        let count = storage.length - location
        cells.append(contentsOf: repeatElement(Cell(font: font, color: color), count: count))
        return NSRange(location: location, length: count)
    }

    public func append(_ other: ChatTextComposer) {
        replaceCharacters(in: NSRange(location: length, length: 0), with: other)
    }

    public func insert(_ other: ChatTextComposer, at location: Int) {
        replaceCharacters(in: NSRange(location: location, length: 0), with: other)
    }

    public func replaceCharacters(in range: NSRange, with other: ChatTextComposer) {
        guard range.location >= 0, NSMaxRange(range) <= length else { return }
        let linkOffset = linkValues.count
        let stickerOffset = stickers.count
        linkValues.append(contentsOf: other.linkValues)
        stickers.append(contentsOf: other.stickers)
        let inserted = other.cells.map { cell -> Cell in
            var shifted = cell
            shifted.link = cell.link.map { $0 + linkOffset }
            shifted.sticker = cell.sticker.map { $0 + stickerOffset }
            return shifted
        }
        storage.replaceCharacters(in: range, with: other.string)
        cells.replaceSubrange(range.location ..< NSMaxRange(range), with: inserted)
    }

    public func add(link: Any, for range: NSRange, color: NSColor?) {
        guard let range = clamped(range) else { return }
        let id = linkValues.count
        linkValues.append(link)
        for index in range.location ..< NSMaxRange(range) {
            cells[index].link = id
            if let color { cells[index].color = color }
        }
    }

    public func setColor(_ color: NSColor, range: NSRange) {
        guard let range = clamped(range) else { return }
        for index in range.location ..< NSMaxRange(range) { cells[index].color = color }
    }

    public func setFont(_ font: NSFont, range: NSRange) {
        guard let range = clamped(range) else { return }
        for index in range.location ..< NSMaxRange(range) { cells[index].font = font }
    }

    private func clamped(_ range: NSRange) -> NSRange? {
        guard range.location != NSNotFound, range.location >= 0, range.length > 0, NSMaxRange(range) <= length else { return nil }
        return range
    }

    public func detectBoldColorInString(with font: NSFont) {
        let source = storage.copy() as! NSString
        var offset = 0
        while offset < source.length {
            let start = source.range(of: "**", options: [], range: NSRange(location: offset, length: source.length - offset))
            guard start.location != NSNotFound else { break }
            offset = NSMaxRange(start)
            let from = min(offset, source.length)
            let end = source.range(of: "**", options: [], range: NSRange(location: from, length: source.length - from))
            if end.location != NSNotFound {
                setFont(font, range: NSRange(location: offset, length: end.location - offset))
                offset = NSMaxRange(end)
            }
        }
        removeBoldMarkers()
    }

    private func removeBoldMarkers() {
        var markers: [NSRange] = []
        var cursor = 0
        while cursor < storage.length {
            let marker = storage.range(of: "**", options: [], range: NSRange(location: cursor, length: storage.length - cursor))
            guard marker.location != NSNotFound, marker.length > 0 else { break }
            markers.append(marker)
            cursor = NSMaxRange(marker)
        }
        for marker in markers.reversed() {
            replaceCharacters(in: marker, with: ChatTextComposer())
        }
    }

    public func insertEmbedded(_ item: InlineStickerItem, for symbol: String) {
        let range = storage.range(of: symbol)
        guard range.location != NSNotFound else { return }
        replaceCharacters(in: range, with: .sticker(item))
    }

    public func embedCustomEmoji(_ entities: [MessageTextEntity], associatedMedia: [MediaId: Media]) {
        for entity in entities.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            guard case let .CustomEmoji(_, fileId) = entity.type,
                  let range = self.range.intersection(NSRange(location: entity.range.lowerBound, length: entity.range.upperBound - entity.range.lowerBound)),
                  range.length > 0 else { continue }
            let cell = cells[range.location]
            let file = associatedMedia[MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)] as? TelegramMediaFile
            let item = InlineStickerItem(source: .attribute(.init(fileId: fileId, file: file, emoji: storage.substring(with: range))))
            let replacement = ChatTextComposer.sticker(item, color: cell.color, font: cell.font)
            if let link = cell.link {
                replacement.linkValues = [linkValues[link]]
                for index in replacement.cells.indices { replacement.cells[index].link = 0 }
            }
            replaceCharacters(in: range, with: replacement)
        }
    }

    public func unembed(_ replacement: (InlineStickerItem) -> String?) {
        var index = cells.count - 1
        while index >= 0 {
            guard let sticker = cells[index].sticker else {
                index -= 1
                continue
            }
            var start = index
            while start > 0, cells[start - 1].sticker == sticker { start -= 1 }
            if let text = replacement(stickers[sticker]) {
                var cell = cells[start]
                cell.sticker = nil
                let piece = ChatTextComposer(text, color: cell.color, font: cell.font)
                if let link = cell.link {
                    piece.linkValues = [linkValues[link]]
                    for position in piece.cells.indices { piece.cells[position].link = 0 }
                }
                replaceCharacters(in: NSRange(location: start, length: index - start + 1), with: piece)
            }
            index = start - 1
        }
    }

    public func appendMarkdown(_ template: String, values: LoomMarkdownTemplate, body: (font: NSFont, color: NSColor),
                               link: (font: NSFont, color: NSColor), linkValue: () -> Any) {
        LoomMarkdown.forEachLinkRun(template, keepUnmatchedBrackets: false) { text, target in
            let piece = values.substituted(text)
            if target == nil {
                append(string: piece, color: body.color, font: body.font)
            } else {
                let range = append(string: piece, color: link.color, font: link.font)
                add(link: linkValue(), for: range, color: link.color)
            }
        }
    }

    public func substitute(_ values: LoomMarkdownTemplate) {
        var end = cells.count
        while end > 0 {
            let cell = cells[end - 1]
            var start = end - 1
            while start > 0, cells[start - 1].sameRun(cell), cells[start - 1].link == cell.link { start -= 1 }
            let range = NSRange(location: start, length: end - start)
            let text = storage.substring(with: range)
            let replaced = values.substituted(text)
            if cell.sticker == nil, replaced != text {
                let piece = ChatTextComposer(replaced, color: cell.color, font: cell.font)
                if let link = cell.link {
                    piece.linkValues = [linkValues[link]]
                    for position in piece.cells.indices { piece.cells[position].link = 0 }
                }
                replaceCharacters(in: range, with: piece)
            }
            end = start
        }
    }

    public var label: LoomCoreTextBackend.Label {
        var spans: [LoomCoreTextBackend.Label.Span] = []
        var index = 0
        while index < cells.count {
            let cell = cells[index]
            var end = index + 1
            while end < cells.count, cells[end].sameRun(cell), cells[end].link == cell.link { end += 1 }
            var span = LoomCoreTextBackend.Label.Span(storage.substring(with: NSRange(location: index, length: end - index)), font: cell.font, color: cell.color)
            span.linkValue = cell.link.map { linkValues[$0] }
            spans.append(span)
            index = end
        }
        return LoomCoreTextBackend.Label(spans: spans, color: nil)
    }

    public func spans(color: NSColor) -> ChatTextSpans {
        let base = cells.first?.font ?? .normal(.text)
        var fonts: [NSFont] = []
        var inks: [NSColor] = []
        var runs: [LoomRun] = []
        var emojis: [ChatTextSpans.Emoji] = []
        var index = 0
        while index < cells.count {
            let cell = cells[index]
            var end = index + 1
            while end < cells.count, cells[end].sameRun(cell) { end += 1 }
            var run = LoomRun(location: index, length: end - index)
            if cell.font != base {
                if !fonts.contains(cell.font) { fonts.append(cell.font) }
                run.fontName = "f\(fonts.firstIndex(of: cell.font) ?? 0)"
            }
            let ink = cell.color ?? color
            if ink != color {
                if !inks.contains(ink) { inks.append(ink) }
                run.color = .token("c\(inks.firstIndex(of: ink) ?? 0)")
            }
            if let sticker = cell.sticker {
                run.emoji = "\(emojis.count)"
                emojis.append(ChatTextSpans.Emoji(range: run.range, sticker: stickers[sticker], text: storage.substring(with: run.range)))
            }
            if run.fontName != nil || run.color != nil || run.emoji != nil { runs.append(run) }
            index = end
        }
        let text = string
        let named = Dictionary(uniqueKeysWithValues: fonts.enumerated().map { ("f\($0.offset)", $0.element) })
        let tokens = Dictionary(uniqueKeysWithValues: inks.enumerated().map { ("c\($0.offset)", $0.element) })
        var result = ChatTextSpans(runs.isEmpty ? LoomParsedSpans(plain: text) : LoomParsedSpans(LoomRichText(string: text, runs: runs)), color: color, font: base,
                                   faces: LoomCoreTextBackend.NativeFaces(bold: base, italic: base, boldItalic: base, mono: base, inks: tokens, named: named))
        result.emojis = emojis
        result.links = linkRanges()
        return result
    }

    private func linkRanges() -> [ChatTextSpans.Link] {
        var result: [ChatTextSpans.Link] = []
        var index = 0
        while index < cells.count {
            guard let link = cells[index].link else {
                index += 1
                continue
            }
            var end = index + 1
            while end < cells.count, cells[end].link == link { end += 1 }
            result.append(ChatTextSpans.Link(range: NSRange(location: index, length: end - index), value: linkValues[link]))
            index = end
        }
        return result
    }
}
