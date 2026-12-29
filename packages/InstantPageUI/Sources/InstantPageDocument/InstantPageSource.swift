import Foundation
import MessageTypes
import InstantPageCore
import LockdownMode
import LoomCore
import Postbox
import TelegramCore
import TelegramMediaResources

package struct InstantPageRuns {
    private(set) var runs: [[String: Value]] = []
    private(set) var links: [String: Value] = [:]
    private(set) var misnamedLinks: Set<String> = []
    private(set) var anchors: [(name: String, empty: Bool)] = []
    private(set) var partial = false
    private let media: [MediaId: Media]

    package var value: Value { .list(runs.map { .record(LoomRecord($0)) }) }
    var plainText: String { runs.map { $0["text"]?.text ?? "" }.joined() }

    package init(_ text: RichText, media: [MediaId: Media]) {
        self.media = media
        walk(text, [:])
    }

    private static func site(_ link: String) -> String? {
        let host = URLComponents(string: link.contains("://") ? link : "http://" + link)?.host?.lowercased()
        return host?.hasPrefix("www.") == true ? host.map { String($0.dropFirst(4)) } : host
    }

    private mutating func append(_ text: String, _ style: [String: Value]) {
        guard !text.isEmpty else { return }
        var run = style
        run["text"] = .string(text)
        if let last = runs.last, last["emoji"] == nil, last.count == run.count, style.allSatisfy({ last[$0.key] == $0.value }) {
            run["text"] = .string((last["text"]?.text ?? "") + text)
            runs[runs.count - 1] = run
        } else {
            runs.append(run)
        }
    }

    private mutating func walk(_ node: RichText, _ style: [String: Value]) {
        func with(_ key: String, _ value: Value = .bool(true)) -> [String: Value] { style.merging([key: value]) { $1 } }
        switch RichTextMeaning.of(node) {
        case .empty: break
        case let .text(text): append(text, style)
        case let .parts(items): items.forEach { walk($0, style) }
        case let .styled(kind, inner):
            switch kind {
            case .bold: walk(inner, with("bold"))
            case .italic: walk(inner, with("italic"))
            case .underline: walk(inner, with("underline"))
            case .strikethrough: walk(inner, with("strike"))
            case .fixed: walk(inner, with("mono"))
            case .marked: walk(inner, with("marked"))
            case .spoiler: walk(inner, with("spoiler"))
            case .subscript, .superscript: walk(inner, with("script", .int((style["script"]?.asInt ?? 0) + 1)))
            }
        case let .linked(link, inner):
            switch link {
            case let .url(url, webpageId):
                if let webpageId { links[url] = .string(ArticleIdentifiers.encodeMediaId(webpageId)) }
                if detectedTextLinks(in: inner.plainText).contains(where: { Self.site($0.text) != Self.site(url) }) { misnamedLinks.insert(url) }
                walk(inner, with("link", .string(url)).merging(webpageId == nil ? [:] : ["instant": .bool(true)]) { $1 })
            case .email, .phone:
                walk(inner, with("link", .string(link.target ?? "")).merging(["contact": .bool(true)]) { $1 })
            case .tonAddress:
                partial = true
                walk(inner, with("link", .string(link.target ?? inner.plainText)))
            case .user, .detectedURL, .detectedEmail, .detectedPhone, .detectedMention, .detectedHashtag, .detectedBotCommand, .detectedCashtag:
                walk(inner, with("link", .string(link.target ?? "")))
            case .bankCard: walk(inner, with("card"))
            case .date: walk(inner, style)
            }
        case let .transparent(inner): walk(inner, style)
        case let .anchored(name, inner, isEmpty):
            anchors.append((name, isEmpty))
            walk(inner, style)
        case let .atom(atom):
            switch atom {
            case let .button(button):
                partial = true
                walk(button.text, style)
            case let .customEmoji(fileId, _): runs.append(style.merging(["text": .string(atom.emojiPlaceholder ?? " "), "emoji": .string("\(fileId)")]) { $1 })
            case let .formula(latex):
                partial = true
                append(latex, style)
            case let .image(id, _):
                partial = true
                append(instantPageFormulaLatex(in: media[id]) ?? "", style)
            }
        }
    }
}

package struct InstantPageSource {
    private struct Place {
        var block: String
        let fields: [String: Value]
        let path: [Value]
        var cover = false

        func nested(_ kind: String, _ extra: [String: Value] = [:]) -> [Value] {
            path + [.record(LoomRecord(fields.merging(["block": .string(block), "kind": .string(kind)]) { $1 }.merging(extra) { $1 }))]
        }
    }

    package private(set) var blocks: [Value] = []
    package private(set) var lists: [Value] = []
    package private(set) var links: [String: Value] = [:]
    package private(set) var misnamedLinks: Set<String> = []
    package private(set) var anchors: [String: Value] = [:]
    package private(set) var tables: [String: (rows: [InstantPageTableRow], bordered: Bool, striped: Bool)] = [:]
    package private(set) var embeds: [String: InstantPageHostedEmbed] = [:]
    package private(set) var drawn: [String: InstantPageDrawnMedia] = [:]
    package private(set) var gallery: [InstantPageMedia] = []
    package private(set) var audio: [String: InstantPageMedia] = [:]
    package private(set) var codeHighlights: [InstantPageCodeHighlight<Never>] = []
    package let page: InstantPage
    package let media: [MediaId: Media]
    package let webPage: TelegramMediaWebpage
    private var partial = false
    private var blockCount = 0
    private var itemCount = 0
    private var detailsCount = 0
    private var articleCount = 0
    private var lastText = ""

    package init(page: InstantPage, webPage: TelegramMediaWebpage) {
        var media = page.media.mapValues { $0._asMedia() }
        if case let .Loaded(content) = webPage.content, let image = content.image, let id = image.id { media[id] = image }
        self.page = page
        self.media = media
        self.webPage = webPage
        append(page.blocks, in: [])
    }

    private mutating func append(_ children: [InstantPageBlock], in path: [Value], from start: Int = 0) {
        var upper = start > 0 ? Self.kind(children[start - 1]) : ""
        for (index, block) in children.enumerated().dropFirst(start) {
            let kind = Self.kind(block)
            let place = Place(block: kind, fields: ["upper": .string(upper), "after": .string(index == 0 ? "" : Self.kind(children[index - 1])), "index": .int(index), "count": .int(children.count)], path: path)
            if append(block, at: place) { upper = kind } else if kind == "media" || kind == "table" { partial = true }
        }
    }

    package func document(scale: CGFloat, ring: String, colors: Value, fonts: Value) -> [String: Value] {
        [
            "pageUrl": .string(page.url), "isComplete": .bool(page.isComplete), "rtl": .bool(page.rtl), "partial": .bool(partial), "scale": .double(Double(scale)),
            "ring": .string(ring), "colors": colors, "fonts": fonts,
            "blocks": .list(blocks), "lists": .list(lists), "links": .record(LoomRecord(links)), "anchors": .record(LoomRecord(anchors)),
        ]
    }

    private static func kind(_ block: InstantPageBlock) -> String {
        switch block {
        case .cover: return "cover"
        case .title: return "title"
        case .subtitle: return "subtitle"
        case .kicker: return "kicker"
        case .header: return "header"
        case .subheader: return "subheader"
        case .heading: return "heading"
        case .paragraph: return "paragraph"
        case .footer: return "footer"
        case .authorDate: return "authorDate"
        case .preformatted: return "preformatted"
        case .divider: return "divider"
        case .anchor: return "anchor"
        case .list: return "list"
        case .blockQuote: return "blockQuote"
        case .pullQuote: return "pullQuote"
        case .details: return "details"
        case .relatedArticles: return "relatedArticles"
        case .table: return "table"
        case .postEmbed: return "postEmbed"
        default: return "media"
        }
    }

    private mutating func nextId() -> String {
        defer { blockCount += 1 }
        return "block_\(blockCount)"
    }

    private mutating func nextKey(_ prefix: String) -> String {
        defer { itemCount += 1 }
        return "\(prefix)_\(itemCount)"
    }

    private mutating func runs(_ text: RichText, _ id: String) -> Value {
        let result = InstantPageRuns(text, media: media)
        links.merge(result.links) { first, _ in first }
        misnamedLinks.formUnion(result.misnamedLinks)
        partial = partial || result.partial
        for anchor in result.anchors { register(anchor.name, id, empty: anchor.empty) }
        return result.value
    }

    private mutating func register(_ name: String, _ id: String, empty: Bool) {
        guard !name.isEmpty, anchors[name] == nil else { return }
        anchors[name] = .record(["block": .string(id), "empty": .bool(empty)])
    }

    private mutating func row(_ kind: String, _ id: String, _ place: Place, _ fields: [String: Value] = [:]) {
        var row = place.fields.merging(fields) { $1 }
        row["id"] = .string(id)
        row["kind"] = .string(kind)
        row["block"] = .string(place.block)
        row["path"] = .list(place.path)
        row["cover"] = .bool(place.cover)
        blocks.append(.record(LoomRecord(row)))
    }

    private mutating func text(_ text: RichText, _ style: String, _ place: Place, _ fields: [String: Value] = [:]) -> Bool {
        let id = nextId()
        let value = runs(text, id)
        row("text", id, place, fields.merging(["style": .string(style), "runs": value]) { $1 })
        guard value != .list([]) else { return false }
        lastText = text.plainText
        return true
    }

    private mutating func captioned(_ kind: String, _ caption: InstantPageCaption, _ place: Place, _ fields: [String: Value]) -> Bool {
        let id = nextId()
        row(kind, id, place, fields.merging(["caption": runs(caption.text, id), "credit": runs(caption.credit, id)]) { $1 })
        return true
    }

    private mutating func append(_ block: InstantPageBlock, at place: Place) -> Bool {
        switch block {
        case let .cover(inner):
            var place = place
            place.cover = true
            return append(inner, at: place)
        case let .title(value), let .subtitle(value), let .kicker(value), let .header(value), let .subheader(value), let .paragraph(value), let .footer(value):
            return text(value, Self.kind(block), place)
        case let .heading(value, level): return text(value, "heading", place, ["level": .int(Int(level))])
        case let .authorDate(author, date):
            guard author != .empty || date != 0 else { return false }
            let id = nextId()
            let value = runs(author, id)
            guard value != .list([]) || date != 0 else { return false }
            row("authorDate", id, place, ["runs": value, "date": .int(Int(date)), "previous": .string(lastText)])
            lastText = author.plainText
        case let .preformatted(value, language): appendCode(value, language: language ?? "", place)
        case .divider: row("divider", nextId(), place)
        case let .anchor(name):
            let id = nextId()
            register(name, id, empty: true)
            row("anchor", id, place)
            return false
        case let .list(items, ordered): return appendList(items, ordered: ordered, place)
        case let .blockQuote(children, caption, collapsed):
            if children.contains(where: { instantPageRichTextFromBlocks([$0]) == .empty }) {
                partial = true
                let count = blocks.count
                append(caption == .empty ? children : children + [.footer(caption)], in: place.nested("quote"))
                return blocks.count > count
            }
            let id = nextId()
            partial = partial || children.contains { if case .paragraph = $0 { false } else { true } }
            row("quote", id, place, ["parts": .list(children.map { runs(instantPageRichTextFromBlocks([$0]), id) }), "caption": runs(caption, id), "collapsed": .bool(collapsed == true)])
        case let .pullQuote(value, caption):
            let id = nextId()
            row("pullQuote", id, place, ["runs": runs(value, id), "caption": runs(caption, id)])
        case let .details(title, children, expanded):
            let id = nextId()
            let state: [String: Value] = ["details": .int(detailsCount), "expanded": .bool(expanded)]
            detailsCount += 1
            row("details", id, place, state.merging(["runs": runs(title, id)]) { $1 })
            append(children, in: place.nested("details", state))
        case let .relatedArticles(title, articles): appendRelated(title, articles, place)
        case let .postEmbed(_, _, avatarId, author, date, children, caption):
            let id = nextId()
            var avatar = Value.null
            if !author.isEmpty, let avatarId, let image = media[avatarId] as? TelegramMediaImage {
                avatar = tile(nextKey("avatar"), "avatar", InstantPageDrawnMedia(role: .thumbnail, image: image, webpage: webPage))
            }
            row("post", id, place, ["author": .string(author), "date": .int(Int(date)), "avatar": avatar])
            append(children, in: place.nested("post"))
            let hasCaption = caption.text != .empty, hasCredit = caption.credit != .empty
            if hasCaption { _ = text(caption.text, "caption", place, ["credited": .bool(hasCredit)]) }
            if hasCredit { _ = text(caption.credit, "credit", place, ["captioned": .bool(hasCaption)]) }
        case let .image(_, caption, _, _, _):
            guard let (tile, size) = galleryTile(block, "image") else { return false }
            return captioned("media", caption, place, ["tile": tile, "size": Self.size(size)])
        case let .video(_, caption, _, _, _):
            guard let (tile, size) = galleryTile(block, "video", sized: true) else { return false }
            return captioned("media", caption, place, ["tile": tile, "size": Self.size(size)])
        case let .collage(children, caption):
            let tiles = children.compactMap { galleryTile($0, "collage")?.tile }
            return !tiles.isEmpty && captioned("collage", caption, place, ["tiles": .list(tiles), "total": .int(children.count)])
        case let .slideshow(children, caption):
            let slides = children.compactMap { child -> Value? in
                guard case .image = child, let (tile, size) = galleryTile(child, "slide", role: .thumbnail) else { return nil }
                return .record(["tile": tile, "size": Self.size(size)])
            }
            return !slides.isEmpty && captioned("slideshow", caption, place, ["slides": .list(slides)])
        case let .audio(audioId, caption):
            guard let file = media[audioId] as? TelegramMediaFile else { return false }
            let item = InstantPageMedia(index: gallery.count, media: file, webpage: webPage, url: nil, caption: nil, credit: nil)
            gallery.append(item)
            let key = ArticleIdentifiers.encodeMediaId(file.fileId)
            audio[key] = item
            let (title, performer) = file.isMusic ? file.musicText : ("", "")
            return captioned("audio", caption, place, ["audio": .string(key), "music": .bool(file.isMusic), "title": .string(title), "performer": .string(performer)])
        case let .map(latitude, longitude, zoom, dimensions, caption):
            let item = InstantPageDrawnMedia.map(latitude: latitude, longitude: longitude, zoom: zoom, dimensions: dimensions.size, webpage: webPage)
            return captioned("media", caption, place, ["size": Self.size(dimensions.size),
                "tile": tile(nextKey("map"), "map", item, ["latitude": .double(latitude), "longitude": .double(longitude)])])
        case let .webEmbed(url, html, dimensions, caption, stretch, scrolling, coverId):
            let key = nextKey("embed")
            var fields: [String: Value] = ["embed": .record(["key": .string(key), "stretch": .bool(stretch)]), "size": Self.size(dimensions?.size)]
            if let url, let coverId, let image = media[coverId] as? TelegramMediaImage {
                fields["tile"] = tile(key, "cover", InstantPageDrawnMedia(role: .cover, image: image, webpage: webPage), ["url": .string(url)])
            } else if LockdownMode.blocksWebPages || LockdownMode.effectiveRule(for: .webEmbeds, scope: .extended) == .never {
                fields["blocked"] = .bool(true)
            } else {
                embeds[key] = InstantPageHostedEmbed(url: url, html: html, site: page.url, enableScrolling: scrolling)
                fields["tile"] = .record(["key": .string(key), "kind": .string("web")])
            }
            return captioned("media", caption, place, fields)
        case let .table(title, rows, bordered, striped, _):
            let id = nextId()
            for cell in rows.flatMap(\.cells) { if let text = cell.text { _ = runs(text, id) } }
            tables[id] = (rows, bordered, striped)
            row("table", id, place, ["runs": runs(title, id)])
        default: return false
        }
        return true
    }

    private mutating func appendCode(_ text: RichText, language: String, _ place: Place) {
        let id = nextId()
        var fields: [String: Value] = ["language": .string(language), "runs": runs(text, id)]
        let code = text.plainText
        if !language.isEmpty, !code.isEmpty {
            let lookup = language.lowercased()
            let tokens = CodeSyntax.cachedTokens(code: code, language: lookup)
            fields["code"] = .string(code)
            fields["syntax"] = .list((tokens ?? []).map { .record(["offset": .int($0.offset), "length": .int($0.length), "kind": .string($0.key)]) })
            if tokens == nil {
                codeHighlights.append(InstantPageCodeHighlight(key: InstantPageCodeHighlightKey(code: code, language: language)) {
                    CodeSyntax.cachedTokens(code: code, language: lookup) != nil
                })
            }
        }
        row("code", id, place, fields)
    }

    private mutating func appendList(_ items: [InstantPageListItem], ordered: Bool, _ place: Place) -> Bool {
        guard !items.isEmpty else { return false }
        let list = lists.count
        lists.append(.list(ordered ? items.map { $0.num.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null } : []))
        for (index, item) in items.enumerated() {
            var fields: [String: Value] = ["ordered": .bool(ordered), "list": .int(list), "item": .int(index), "items": .int(items.count)]
            switch item {
            case let .text(text, _, checked): appendItem(text, checked: checked, fields, place)
            case let .blocks(children, _, checked):
                let lead: RichText
                var blocks = children
                if case let .paragraph(text)? = children.first {
                    lead = text
                } else {
                    lead = .plain(" ")
                    blocks.insert(.paragraph(lead), at: 0)
                }
                appendItem(lead, checked: checked, fields.merging(["continued": .bool(blocks.count > 1)]) { $1 }, place)
                append(blocks, in: place.nested("item", fields), from: 1)
            case .unknown: partial = true
            }
        }
        return true
    }

    private mutating func appendItem(_ text: RichText, checked: Bool?, _ fields: [String: Value], _ place: Place) {
        let id = nextId()
        row("item", id, place, fields.merging(["runs": runs(text, id), "checked": checked.map(Value.bool) ?? .null]) { $1 })
    }

    private mutating func appendRelated(_ title: RichText, _ articles: [InstantPageRelatedArticle], _ place: Place) {
        let id = nextId()
        row("relatedHeader", id, place, ["runs": runs(title, id)])
        for (index, article) in articles.enumerated() {
            var cover = Value.null
            if let photoId = article.photoId, let image = media[photoId] as? TelegramMediaImage {
                cover = tile(nextKey("cover"), "cover", InstantPageDrawnMedia(role: .thumbnail, image: image, webpage: webPage))
            }
            row("relatedArticle", nextId(), place, [
                "article": .int(articleCount), "item": .int(index), "items": .int(articles.count), "tile": cover,
                "title": .string(article.title ?? ""), "description": .string(article.description ?? ""),
                "author": article.author.map(Value.string) ?? .null, "date": article.date.map { .int(Int($0)) } ?? .null,
                "url": .string(article.url), "webpageId": .string(ArticleIdentifiers.encodeMediaId(article.webpageId)),
            ])
            articleCount += 1
        }
    }

    private static func size(_ size: CGSize?) -> Value {
        size.map { .list([.double(Double($0.width)), .double(Double($0.height))]) } ?? .null
    }

    private mutating func tile(_ key: String, _ kind: String, _ item: InstantPageDrawnMedia, _ extra: [String: Value] = [:]) -> Value {
        drawn[key] = item
        return .record(LoomRecord(extra.merging(["key": .string(key), "kind": .string(kind), "image": .string(loomMediaImagePrefix + key),
                                                 "gif": item.gifName(key: key).map(Value.string) ?? .null]) { $1 }))
    }

    private mutating func galleryTile(_ block: InstantPageBlock, _ prefix: String, role: InstantPageDrawnMedia.Role = .photo, sized: Bool = false) -> (tile: Value, size: CGSize?)? {
        let item: InstantPageDrawnMedia, caption: InstantPageCaption, link: InstantPageUrlItem?, size: CGSize?, kind: String
        switch block {
        case let .image(id, imageCaption, url, webpageId, _):
            guard let image = media[id] as? TelegramMediaImage, let largest = largestImageRepresentation(image.representations) else { return nil }
            item = InstantPageDrawnMedia(role: role, image: image, webpage: webPage)
            (caption, link, size, kind) = (imageCaption, url.map { InstantPageUrlItem(url: $0, webpageId: webpageId) }, largest.dimensions.size, "photo")
        case let .video(id, videoCaption, autoplay, _, _):
            guard let file = media[id] as? TelegramMediaFile, !sized || file.dimensions != nil else { return nil }
            item = InstantPageDrawnMedia(file: file, autoplay: autoplay, webpage: webPage)
            (caption, link, size, kind) = (videoCaption, nil, file.dimensions?.size, "video")
        default: return nil
        }
        let index = gallery.count
        gallery.append(InstantPageMedia(index: index, media: item.media._asMedia(), webpage: webPage, url: link, caption: caption.text, credit: caption.credit))
        return (tile(nextKey(prefix), kind, item, ["index": .int(index)]), size)
    }
}
