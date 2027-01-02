import Foundation; import MessageTypes
import InstantPageCore; import LockdownMode
import LoomCore; import TelegramCore
import TelegramMediaResources; import TelegramRust

private protocol Written { func write(to page: inout InstantPageWriter) }

private struct InstantPageWriter {
    static let maximumDepth = 128
    let page: InstantPage
    let media: [EngineMedia.Id: EngineMedia]
    let webPage: TelegramMediaWebpage
    let button: ((InstantPageButton) -> (label: CGFloat, icon: String, size: CGSize, enabled: Bool))?
    let width: CGFloat
    var inline: Bool { width > 0 }
    var bytes: [UInt8] = []
    var drawings: [InstantPageDrawnMedia] = []
    var pictures: [InstantPageMedia] = []
    var embeds: [InstantPageHostedEmbed] = []
    var formulas: [String] = [], paragraphs: [InstantPageBlock] = []
    var tables: [(rows: [InstantPageTableRow], bordered: Bool, striped: Bool, compact: Bool)] = []
    var depth = 0, remaining = 65_536, gutter: CGFloat = 0
    var isCut = false

    mutating func write<each Part: Written>(kind: UInt8? = nil, _ parts: repeat each Part) {
        if let kind { bytes.append(kind) }
        repeat (each parts).write(to: &self)
    }

    mutating func write<each Before: Written, Inner: Written, each After: Written>(
        kind: UInt8, _ before: repeat each Before, deeper inner: Inner, _ after: repeat each After
    ) {
        guard depth < Self.maximumDepth else {
            isCut = true
            return write(kind: 0)
        }
        write(kind: kind, repeat each before)
        depth += 1
        inner.write(to: &self)
        depth -= 1
        write(repeat each after)
    }

    mutating func number<Item>(of item: Item, in items: WritableKeyPath<Self, [Item]>) -> UInt32 {
        self[keyPath: items].append(item)
        return UInt32(self[keyPath: items].count - 1)
    }

    mutating func drawing(_ role: InstantPageDrawnMedia.Role, _ id: EngineMedia.Id?) -> UInt32? {
        guard let id, case let .image(image)? = media[id] else { return nil }
        return number(of: InstantPageDrawnMedia(role: role, image: image, webpage: webPage), in: \.drawings)
    }

    mutating func picture(_ media: EngineRawMedia, _ link: InstantPageUrlItem?, _ caption: InstantPageCaption?) -> UInt32 {
        let item = InstantPageMedia(index: 0, media: media, webpage: webPage, url: link, caption: caption?.text, credit: caption?.credit)
        return number(of: item, in: \.pictures)
    }
}

extension Bool: Written {
    fileprivate func write(to page: inout InstantPageWriter) { page.bytes.append(self ? 1 : 0) }
}

private extension Written where Self: FixedWidthInteger {
    func write(to page: inout InstantPageWriter) { page.bytes.append(littleEndian: self) }
}

extension Int32: Written {}
extension Int64: Written {}
extension UInt32: Written {}
extension UInt64: Written {}

extension String: Written {
    fileprivate func write(to page: inout InstantPageWriter) {
        guard !page.inline || (!page.isCut && utf8.count <= (64 << 20) - page.bytes.count) else { page.isCut = true; return }
        page.write(UInt32(utf8.count))
        page.bytes.append(contentsOf: utf8)
    }
}

extension Array: Written where Element: Written {
    fileprivate func write(to page: inout InstantPageWriter) {
        if page.inline { page.remaining -= count }
        guard !page.inline || (!page.isCut && page.remaining >= 0) else { page.isCut = true; return }
        page.write(UInt32(count))
        for item in self {
            if page.inline && page.isCut { break }
            item.write(to: &page)
        }
    }
}

extension Optional: Written where Wrapped: Written {
    fileprivate func write(to page: inout InstantPageWriter) {
        page.write(self != nil)
        self?.write(to: &page)
    }
}

extension PixelDimensions: Written {
    fileprivate func write(to page: inout InstantPageWriter) { page.write(width, height) }
}

extension CodeSyntaxToken: Written {
    fileprivate func write(to page: inout InstantPageWriter) { page.write(UInt32(offset), UInt32(length), key) }
}

extension InstantPageCaption: Written {
    fileprivate func write(to page: inout InstantPageWriter) {
        page.write(Paragraph(block: .footer(text), text: text), Paragraph(block: .footer(credit), text: credit))
    }
}

extension RichText: Written {
    private static func site(_ link: String) -> String? {
        let host = URLComponents(string: link.contains("://") ? link : "http://" + link)?.host?.lowercased()
        return host?.hasPrefix("www.") == true ? host.map { String($0.dropFirst(4)) } : host
    }

    fileprivate func write(to page: inout InstantPageWriter) {
        switch RichTextMeaning.of(self) {
        case .empty: page.write(kind: 0)
        case let .text(text): page.write(kind: 1, text)
        case let .parts(parts): page.write(kind: 2, deeper: parts)
        case let .transparent(inner), let .linked(.date, inner): page.write(kind: 2, deeper: [inner])
        case let .styled(style, inner): page.write(kind: 11 + style.rawValue, deeper: inner)
        case let .linked(.bankCard, inner): page.write(kind: 10, deeper: inner)
        case let .linked(link, inner):
            var webpageId: EngineMedia.Id?, misnamed = false, contact = false, partial = false
            switch link {
            case let .url(url, id):
                webpageId = id
                misnamed = detectedTextLinks(in: inner.plainText).contains { Self.site($0.text) != Self.site(url) }
            case .email, .phone: contact = true
            case .tonAddress: partial = true
            default: break
            }
            page.write(kind: 3, misnamed, contact, partial, link.target ?? "", ArticleIdentifiers.encodeMediaId(webpageId), deeper: inner)
        case let .anchored(name, inner, _): page.write(kind: 4, name, deeper: inner)
        case let .atom(.button(button)): page.write(kind: 5, deeper: button.text)
        case let .atom(.customEmoji(fileId, alt)): page.write(kind: 6, fileId, alt)
        case let .atom(.formula(latex)): page.write(kind: 7, latex)
        case let .atom(.image(id, _)): page.write(kind: 8, instantPageFormulaLatex(in: page.media[id]) ?? "")
        }
    }
}

private extension InstantPageBlock {
    var isFoldedQuote: Bool { if case .blockQuote(_, _, true) = self { true } else { false } }
}

private struct Paragraph: Written {
    let block: InstantPageBlock, text: RichText
    func write(to page: inout InstantPageWriter) {
        if page.inline && (text != .empty || block.isFoldedQuote) { page.write(kind: 9, page.number(of: block, in: \.paragraphs)) }
        text.write(to: &page)
    }
}

extension InstantPageListItem: Written {
    fileprivate func write(to page: inout InstantPageWriter) {
        switch self {
        case .unknown: page.write(kind: 0)
        case let .text(text, number, checked): page.write(kind: 1, number ?? "", checked, Paragraph(block: .paragraph(text), text: text))
        case let .blocks(blocks, number, checked): page.write(kind: 2, number ?? "", checked, deeper: blocks)
        }
    }
}

extension InstantPageRelatedArticle: Written {
    fileprivate func write(to page: inout InstantPageWriter) {
        page.write(page.drawing(.thumbnail, photoId), title ?? "", description ?? "", author, date, url, ArticleIdentifiers.encodeMediaId(webpageId))
    }
}

private struct Slide: Written {
    let block: InstantPageBlock
    func write(to page: inout InstantPageWriter) { block.write(to: &page, picture: .thumbnail) }
}

extension InstantPageBlock: Written {
    fileprivate func write(to page: inout InstantPageWriter) { write(to: &page, picture: .photo) }

    fileprivate func write(to page: inout InstantPageWriter, picture role: InstantPageDrawnMedia.Role) {
        switch self {
        case let .cover(inner): page.write(kind: 1, deeper: inner)
        case let .title(text): page.write(kind: 2, Paragraph(block: self, text: text))
        case let .subtitle(text): page.write(kind: 3, Paragraph(block: self, text: text))
        case let .kicker(text): page.write(kind: 4, Paragraph(block: self, text: text))
        case let .header(text): page.write(kind: 5, Paragraph(block: self, text: text))
        case let .subheader(text): page.write(kind: 6, Paragraph(block: self, text: text))
        case let .paragraph(text): page.write(kind: 7, Paragraph(block: self, text: text))
        case let .thinking(text) where page.inline: page.write(kind: 28, Paragraph(block: self, text: text))
        case let .formula(latex) where page.inline: page.write(kind: 29, page.number(of: latex, in: \.formulas), latex)
        case .unsupported where page.inline: page.write(kind: 31)
        case let .buttonRow(alignment, buttons) where page.inline:
            page.remaining -= buttons.count
            guard let measure = page.button, buttons.count <= 256, page.remaining >= 0 else { page.isCut = true; return }
            page.write(kind: 33, page.number(of: self, in: \.paragraphs), alignment.rawValue, Double(max(1, page.width - page.gutter)).bitPattern, page.page.rtl, UInt32(buttons.count))
            for button in buttons {
                page.write(button.text)
                guard !page.isCut else { return }
                let m = measure(button)
                page.write(button.color?.rawValue ?? -1, button.isLink, m.enabled, m.icon,
                           Double(m.label).bitPattern, Double(m.size.width).bitPattern, Double(m.size.height).bitPattern)
            }
        case let .footer(text): page.write(kind: 8, Paragraph(block: self, text: text))
        case let .heading(text, level): page.write(kind: 9, level, Paragraph(block: self, text: text))
        case let .authorDate(author, date): page.write(kind: 10, Paragraph(block: self, text: author), date)
        case let .preformatted(text, language):
            page.write(kind: 11, text, language ?? "")
            guard !page.inline || !page.isCut else { return }
            let language = language ?? "", code = language.isEmpty ? "" : text.plainText
            page.write(code.isEmpty ? nil : CodeSyntax.cachedTokens(code: code, language: language.lowercased()))
        case .divider: page.write(kind: 12)
        case let .anchor(name): page.write(kind: 13, name)
        case let .list(items, ordered): page.gutter += 30; page.write(kind: 14, ordered, items); page.gutter -= 30
        case let .blockQuote(blocks, caption, collapsed):
            let inset: CGFloat = collapsed == true ? 35 : 25
            page.gutter += inset; page.write(kind: 15, deeper: blocks, Paragraph(block: self, text: caption), collapsed == true); page.gutter -= inset
        case let .pullQuote(text, caption): page.write(kind: 16, Paragraph(block: .paragraph(text), text: text), Paragraph(block: .footer(caption), text: caption))
        case let .details(title, blocks, expanded): page.write(kind: 17, Paragraph(block: .paragraph(title), text: title), deeper: blocks, expanded)
        case let .relatedArticles(title, articles): page.write(kind: 18, title, articles)
        case let .postEmbed(_, _, avatarId, author, date, blocks, caption):
            page.write(kind: 19, page.drawing(.thumbnail, avatarId), author, date, deeper: blocks, caption)
        case let .image(id, caption, url, webpageId, spoiler):
            guard case let .image(image)? = page.media[id], let largest = largestImageRepresentation(image.representations) else {
                return page.write(kind: 0)
            }
            let link = url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }
            page.write(kind: 20, page.drawing(role, id), page.picture(image, link, caption), largest.dimensions,
                       url, ArticleIdentifiers.encodeMediaId(link?.webpageId), caption, spoiler)
        case let .video(id, caption, autoplay, _, spoiler):
            guard case let .file(file)? = page.media[id] else { return page.write(kind: 0) }
            let drawing = page.number(of: InstantPageDrawnMedia(file: file, autoplay: autoplay, webpage: page.webPage), in: \.drawings)
            page.write(kind: 21, drawing, page.picture(file, nil, caption), file.dimensions, file.fileId.id, autoplay, caption, spoiler)
        case let .collage(items, caption): page.write(kind: 22, deeper: items, caption)
        case let .slideshow(items, caption): page.write(kind: 23, deeper: items.map(Slide.init), caption)
        case let .audio(id, caption), let .document(id, caption) where page.inline:
            guard case let .file(file)? = page.media[id] else { return page.write(kind: 0) }
            let (title, performer) = file.isMusic ? file.musicText : ("", "")
            page.write(kind: 24, page.picture(file, nil, nil), ArticleIdentifiers.encodeMediaId(file.fileId), file.isMusic, title, performer, caption, self != .audio(id: id, caption: caption))
        case let .channelBanner(channel) where page.inline: page.write(kind: 32, channel != nil)
        case let .map(latitude, longitude, zoom, dimensions, caption):
            let map = InstantPageDrawnMedia.map(latitude: latitude, longitude: longitude, zoom: zoom,
                                                dimensions: dimensions.size, webpage: page.webPage)
            page.write(kind: 25, page.number(of: map, in: \.drawings), latitude.bitPattern, longitude.bitPattern, dimensions, caption)
        case let .webEmbed(url, html, dimensions, caption, stretch, scrolling, coverId):
            let embed = InstantPageHostedEmbed(url: url, html: html, site: page.page.url, enableScrolling: scrolling)
            let blocked = LockdownMode.blocksWebPages || LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) == .never
            page.write(kind: 26, page.number(of: embed, in: \.embeds), page.drawing(.cover, coverId), url, dimensions, stretch, blocked, caption)
        case let .table(title, rows, bordered, striped, compact):
            guard !page.inline || (rows.count <= 65536 && rows.reduce(0, { $0 + $1.cells.count }) <= 65536) else { page.isCut = true; return }
            page.write(kind: 27, page.number(of: (rows, bordered, striped, compact), in: \.tables), Paragraph(block: .paragraph(title), text: title), rows.flatMap(\.cells).map { $0.text ?? .empty })
        default: page.write(kind: 0)
        }
    }
}

package struct InstantPageSource {
    package let blocks, lists: [Value]
    package let links, anchors: LoomRecord
    package let misnamedLinks: Set<String>
    package let tables: [String: (rows: [InstantPageTableRow], bordered: Bool, striped: Bool, compact: Bool, runs: [Value])]
    package let embeds: [String: InstantPageHostedEmbed]
    package let drawn: [String: InstantPageDrawnMedia]
    package let gallery: [InstantPageMedia]
    package let audio: [String: InstantPageMedia]
    package let codeHighlights: [InstantPageCodeHighlight<Never>]
    package let formulas: [String], paragraphs: [InstantPageBlock]
    package let page: InstantPage
    package let media: [EngineMedia.Id: EngineMedia]
    private let partial: Bool

    package init(page: InstantPage, webPage: TelegramMediaWebpage, width: CGFloat = 0,
                 button: ((InstantPageButton) -> (label: CGFloat, icon: String, size: CGSize, enabled: Bool))? = nil) {
        var media = page.media
        if case let .Loaded(content) = webPage.content, let image = content.image, let id = image.id { media[id] = .image(image) }
        var writer = InstantPageWriter(page: page, media: media, webPage: webPage, button: button, width: width)
        writer.write(page.blocks)
        let answer = writer.inline && writer.isCut ? nil : telegram_instant_page_source(writer.inline ? 1 : 0, writer.bytes, writer.bytes.count).bytes.flatMap {
            LoomJSON.decodeUTF8(Data($0), maxBytes: 64 << 20, maxNodes: 2_000_000, strict: true)
        }
        var parts = (answer?.asList ?? []).makeIterator()
        func record() -> LoomRecord {
            if case let .record(record)? = parts.next() { record } else { [:] }
        }
        func list() -> [Value] { parts.next()?.asList ?? [] }
        func named<Item, Result>(_ entries: [Value], _ items: [Item], _ make: (Item, [Value]) -> Result) -> [String: Result] {
            Dictionary(entries.compactMap { entry in
                guard let entry = entry.asList, entry.count >= 2, let index = entry[1].asInt, items.indices.contains(index) else { return nil }
                return (entry[0].text, make(items[index], entry))
            }) { $1 }
        }
        (self.page, self.media) = (page, media)
        (formulas, paragraphs) = (writer.formulas, writer.paragraphs)
        anchors = record()
        let sounds = list(); blocks = list()
        drawn = named(list(), writer.drawings) { item, _ in item }
        embeds = named(list(), writer.embeds) { item, _ in item }
        gallery = list().compactMap(\.asInt).enumerated().map { writer.pictures[$1].withUpdatedIndex($0) }
        audio = named(sounds, gallery) { item, _ in item }
        codeHighlights = list().compactMap(\.asList).map { entry in
            let code = entry[0].text, language = entry[1].text
            return InstantPageCodeHighlight(key: InstantPageCodeHighlightKey(code: code, language: language)) {
                CodeSyntax.cachedTokens(code: code, language: language.lowercased()) != nil
            }
        }
        links = record()
        lists = list()
        misnamedLinks = Set(list().map(\.text))
        partial = parts.next() != false || writer.isCut
        tables = named(list(), writer.tables) { ($0.rows, $0.bordered, $0.striped, $0.compact, $1[2].asList ?? []) }
    }

    package func document(scale: CGFloat, ring: String, colors: Value, fonts: Value) -> [String: Value] {
        [
            "pageUrl": .string(page.url), "isComplete": .bool(page.isComplete), "rtl": .bool(page.rtl), "partial": .bool(partial), "scale": .double(Double(scale)),
            "ring": .string(ring), "colors": colors, "fonts": fonts,
            "blocks": .list(blocks), "lists": .list(lists), "links": .record(links), "anchors": .record(anchors),
        ]
    }
}
