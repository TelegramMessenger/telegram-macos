import DocumentXPC
import Foundation
import InstantPageCore
import TelegramCore

struct MarkdownArticle {
    let title: String?
    let firstWords: String?
    let page: InstantPage

    static func read(_ article: DocumentMarkdownArticle, documentURL: URL, link: ((String) -> String?)? = nil) -> Self? {
        var reader = MarkdownArticleReader(message: article.message, bytes: article.bytes)
        let title = reader.optional(), firstWords = reader.optional(), written = reader.many { $0.string() }
        reader.links = link.map(written.map) ?? written
        let refused = zip(written, reader.links).filter { $1 == nil }.map(\.0)
        guard refused.isEmpty else {
            return DocumentMarkdownArticle(message: article.message, refusing: refused).flatMap { read($0, documentURL: documentURL, link: link) }
        }
        reader.formulas = reader.many { $0.formula() }
        let blocks = reader.many { $0.block() }
        guard !blocks.isEmpty, reader.isAtEnd else { return nil }
        let media = reader.formulas.enumerated().map { (EngineMedia.Id(formula: $0), EngineMedia(InstantPageFormulaMedia(id: EngineMedia.Id(formula: $0), latex: $1.latex, raster: $1.raster))) }
        return Self(title: title, firstWords: firstWords, page: InstantPage(blocks: blocks, media: Dictionary(uniqueKeysWithValues: media), isComplete: true, rtl: false, url: documentURL.absoluteString, views: nil))
    }

    static func webpageId(fileId: EngineMedia.Id) -> EngineMedia.Id {
        EngineMedia.Id(namespace: Namespaces.Media.LocalWebpage, id: fileId.id)
    }

    func webpage(file: TelegramMediaFile, fileURL: URL) -> TelegramMediaWebpage {
        TelegramMediaWebpage(webpageId: Self.webpageId(fileId: file.fileId), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: fileURL.absoluteString, displayUrl: fileURL.absoluteString, hash: 0, type: "article", websiteName: nil, title: title ?? Self.name(of: file, at: fileURL), text: firstWords,
            embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)))
    }

    private static func name(of file: TelegramMediaFile, at fileURL: URL) -> String {
        let url = file.fileName.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) } ?? fileURL
        let name = url.deletingPathExtension().lastPathComponent
        return name.isEmpty ? url.lastPathComponent : name
    }
}

private extension EngineMedia.Id {
    init(formula index: Int) { self.init(namespace: Namespaces.Media.LocalImage, id: Int64(index + 1)) }
}

private struct MarkdownArticleReader {
    let message: Data
    let bytes: [UInt8]
    var links: [String?] = []
    var formulas: [(latex: String, raster: DocumentFormulaRaster)] = []
    private var place = 0
    private var isBroken = false
    var isAtEnd: Bool { !isBroken && place == bytes.count }

    init(message: Data, bytes: [UInt8]) { (self.message, self.bytes) = (message, bytes) }

    private mutating func skip(_ count: Int) -> Bool {
        guard count <= bytes.count - place else { isBroken = true; return false }
        place += count
        return true
    }

    private mutating func byte() -> UInt8 { skip(1) ? bytes[place - 1] : 0 }

    private mutating func integer() -> Int {
        guard skip(4) else { return 0 }
        return Int(bytes[place - 4]) | Int(bytes[place - 3]) << 8 | Int(bytes[place - 2]) << 16 | Int(bytes[place - 1]) << 24
    }

    private mutating func number() -> Double { Double(bitPattern: UInt64(integer()) | UInt64(integer()) << 32) }

    mutating func string() -> String {
        let count = integer()
        return skip(count) ? String(decoding: bytes[place - count ..< place], as: UTF8.self) : ""
    }

    mutating func optional() -> String? { byte() == 0 ? nil : string() }

    mutating func many<T>(_ read: (inout Self) -> T) -> [T] {
        let count = integer()
        guard count <= bytes.count - place else { isBroken = true; return [] }
        return (0 ..< count).map { _ in read(&self) }
    }

    private mutating func index(in list: Range<Int>) -> Int? {
        let index = integer()
        guard list.contains(index) else { isBroken = true; return nil }
        return index
    }

    mutating func formula() -> (latex: String, raster: DocumentFormulaRaster) {
        let latex = string(), start = integer(), end = start + integer()
        if end > message.count { isBroken = true }
        let pixels = message.dropFirst(start).prefix(end - start)
        let image = DocumentImagePreview(data: pixels, width: integer(), height: integer(), size: CGSize(width: number(), height: number()))
        return (latex, DocumentFormulaRaster(image: image, fontSize: number(), ascent: number(), descent: number()))
    }

    private mutating func piece() -> RichText {
        let flags = byte(), tags = (0 ..< byte()).map { _ in byte() }
        let link = flags & 16 == 0 ? nil : index(in: links.indices).flatMap { links[$0] }
        var text: RichText
        if flags & 32 == 0 {
            text = .plain(string())
        } else {
            guard let index = index(in: formulas.indices) else { return .empty }
            let size = formulas[index].raster.image.size
            text = .image(id: EngineMedia.Id(formula: index), dimensions: PixelDimensions(width: Int32(ceil(size.width)), height: Int32(ceil(size.height))))
        }
        if flags & 1 != 0 { text = .bold(text) }
        if flags & 2 != 0 { text = .italic(text) }
        if flags & 4 != 0 { text = .strikethrough(text) }
        if flags & 8 != 0 { text = .fixed(text) }
        if let link { text = .url(text: text, url: link, webpageId: nil) }
        for tag in tags { text = tag == 0 ? .underline(text) : tag == 1 ? .subscript(text) : tag == 2 ? .superscript(text) : .marked(text) }
        return text
    }

    private mutating func text() -> RichText {
        let pieces = many { $0.piece() }
        return pieces.count > 1 ? .concat(pieces) : pieces.first ?? .empty
    }

    private mutating func listItem() -> InstantPageListItem {
        let label = byte(), isDone = label < 2 ? nil : label == 3
        let number = label == 1 ? "\(integer())" : isDone.map { $0 ? markdownTaskListCheckedNumber : markdownTaskListUncheckedNumber }
        return byte() == 0 ? .text(text(), number, isDone) : .blocks(many { $0.block() }, number, isDone)
    }

    private mutating func row() -> InstantPageTableRow {
        let isHeader = byte() == 1
        return InstantPageTableRow(cells: many { reader in
            let side = TableHorizontalAlignment(rawValue: Int32(reader.byte())) ?? .left
            return InstantPageTableCell(text: reader.text(), header: isHeader, alignment: side, verticalAlignment: .top, colspan: 1, rowspan: 1)
        })
    }

    mutating func block() -> InstantPageBlock {
        let kind = byte()
        switch kind {
        case 0: return .anchor(string())
        case 1: return .title(text())
        case 2: return .header(text())
        case 3 ... 6: return .heading(text: text(), level: Int32(kind))
        case 7: return .paragraph(text())
        case 8: let language = optional(); return .preformatted(text: text(), language: language)
        case 9: return .divider
        case 10: return .blockQuote(blocks: many { $0.block() }, caption: .empty, collapsed: nil)
        case 11, 12: return .list(items: many { $0.listItem() }, ordered: kind == 12)
        case 13: return .table(title: .empty, rows: many { $0.row() }, bordered: true, striped: false, compact: false)
        default:
            guard kind == 14, let index = index(in: formulas.indices) else { isBroken = true; return .divider }
            return .image(id: EngineMedia.Id(formula: index), caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)
        }
    }
}
