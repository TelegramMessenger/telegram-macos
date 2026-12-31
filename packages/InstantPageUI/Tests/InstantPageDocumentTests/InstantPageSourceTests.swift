import Foundation
import InstantPageCore
import LoomApp
import TelegramCore
import TelegramMediaResources
import XCTest
@testable import InstantPageDocument

extension Value {
    var asRecord: LoomRecord? { if case let .record(record) = self { record } else { nil } }
}

final class InstantPageSourceTests: XCTestCase {
    private let none = InstantPageCaption(text: .empty, credit: .empty)
    private let webpage = TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Pending(0, nil))
    private let missing = EngineMedia.Id(namespace: 5, id: 404)

    private func image(_ id: Int64, sizes: [(Int32, Int32)] = [(90, 60), (1280, 720)]) -> TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: 1, id: id), representations: sizes.enumerated().map { index, size in
            TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: size.0, height: size.1), resource: LocalFileMediaResource(fileId: id * 10 + Int64(index)), progressiveSizes: [], immediateThumbnailData: nil)
        }, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func file(_ id: Int64, _ mimeType: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: EngineMedia.Id(namespace: 2, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private func source(_ blocks: [InstantPageBlock], images: [TelegramMediaImage] = [], files: [TelegramMediaFile] = [], rtl: Bool = false) -> InstantPageSource {
        var media: [EngineMedia.Id: EngineMedia] = [:]
        for image in images { media[image.imageId] = .image(image) }
        for file in files { media[file.fileId] = .file(file) }
        return InstantPageSource(page: InstantPage(blocks: blocks, media: media, isComplete: true, rtl: rtl, url: "https://example.com/article", views: nil), webPage: webpage)
    }

    private func rows(_ source: InstantPageSource) -> [LoomRecord] { source.blocks.compactMap(\.asRecord) }
    private func kinds(_ source: InstantPageSource) -> [String?] { rows(source).map { $0["kind"]?.asString } }
    private func partial(_ source: InstantPageSource) -> Value? { document(source)["partial"] }
    private func document(_ source: InstantPageSource) -> [String: Value] { source.document(scale: 2, ring: "#112233", colors: ["text": "#000000"], fonts: ["mono": 1]) }
    private func plain(_ value: Value?) -> String { (value?.asList ?? []).compactMap { $0.asRecord?["text"]?.asString }.joined() }

    func testTextBlocksCarryTheirStyleNeighboursAndLevel() {
        let source = source([
            .title(.plain("Title")), .subtitle(.plain("Subtitle")), .kicker(.plain("Kicker")), .header(.plain("Header")), .subheader(.plain("Subheader")),
            .heading(text: .plain("Heading"), level: 4), .paragraph(.plain("Paragraph")), .divider, .footer(.plain("Footer")),
        ])
        let rows = rows(source)
        XCTAssertEqual(rows.map { $0["id"] }, (0 ..< 9).map { .string("block_\($0)") })
        XCTAssertEqual(rows.map { $0["style"]?.asString }, ["title", "subtitle", "kicker", "header", "subheader", "heading", "paragraph", nil, "footer"])
        XCTAssertEqual(rows.map { $0["upper"] }, ["", "title", "subtitle", "kicker", "header", "subheader", "heading", "paragraph", "divider"])
        XCTAssertEqual(rows.map { $0["index"] }, (0 ..< 9).map { .int($0) })
        XCTAssertTrue(rows.allSatisfy { $0["count"] == 9 && $0["path"] == .list([]) && $0["cover"] == false })
        XCTAssertEqual(rows[5]["level"], 4)
        XCTAssertEqual(plain(rows[6]["runs"]), "Paragraph")
        XCTAssertEqual(partial(source), false)
    }

    func testAnEmptyPageAndEmptyBlocksMakeNoContent() {
        let empty = source([])
        XCTAssertTrue(empty.blocks.isEmpty && empty.lists.isEmpty && empty.links.isEmpty && empty.anchors.isEmpty && empty.drawn.isEmpty)
        XCTAssertEqual(partial(empty), false)
        let blank = source([.paragraph(.empty), .paragraph(.concat([.empty, .plain("")])), .list(items: [], ordered: true), .authorDate(author: .empty, date: 0),
                            .collage(items: [], caption: none), .slideshow(items: [], caption: none), .paragraph(.plain("last"))])
        XCTAssertEqual(kinds(blank), ["text", "text", "text"])
        XCTAssertEqual(rows(blank).last?["upper"], "")
        XCTAssertEqual(rows(blank).last?["after"], "media")
        XCTAssertTrue(blank.lists.isEmpty)
    }

    func testTheDocumentTakesColorsFontsAndScaleReady() {
        let document = document(source([.paragraph(.plain("text"))], rtl: true))
        XCTAssertEqual(document["pageUrl"], "https://example.com/article")
        XCTAssertEqual(document["isComplete"], true)
        XCTAssertEqual(document["rtl"], true)
        XCTAssertEqual(document["scale"], 2.0)
        XCTAssertEqual(document["ring"], "#112233")
        XCTAssertEqual(document["colors"], ["text": "#000000"])
        XCTAssertEqual(document["fonts"], ["mono": 1])
        XCTAssertEqual(document["blocks"]?.asList?.count, 1)
        XCTAssertEqual(Set(document.keys), ["pageUrl", "isComplete", "rtl", "partial", "scale", "ring", "colors", "fonts", "blocks", "lists", "links", "anchors"])
    }

    func testUnknownBlocksMarkThePageAsPartial() {
        for block in [InstantPageBlock.unsupported, .formula(latex: "x"), .thinking(.plain("hm")), .buttonRow(alignment: .left, buttons: []), .document(id: missing, caption: none), .channelBanner(nil)] {
            let source = source([.paragraph(.plain("before")), block, .paragraph(.plain("after"))])
            XCTAssertEqual(kinds(source), ["text", "text"])
            XCTAssertEqual(rows(source)[1]["upper"], "paragraph")
            XCTAssertEqual(rows(source)[1]["index"], 2)
            XCTAssertEqual(partial(source), true)
        }
        XCTAssertEqual(partial(source([.list(items: [.unknown, .text(.plain("known"), nil, nil)], ordered: false)])), true)
    }

    func testAuthorAndDateRememberTheTextAbove() {
        let source = source([.subtitle(.plain("Above")), .authorDate(author: .plain("Author"), date: 0), .authorDate(author: .empty, date: 77)])
        XCTAssertEqual(kinds(source), ["text", "authorDate", "authorDate"])
        XCTAssertEqual(rows(source).map { $0["previous"] }, [nil, "Above", "Author"])
        XCTAssertEqual(rows(source).map { $0["date"] }, [nil, 0, 77])
    }

    func testAnchorsKeepTheirFirstBlockAndSkipEmptyNames() {
        let source = source([.anchor("top"), .paragraph(.anchor(text: .plain("text"), name: "text")), .paragraph(.anchor(text: .empty, name: "mark")), .anchor("text"), .anchor("")])
        XCTAssertEqual(kinds(source), ["anchor", "text", "text", "anchor", "anchor"])
        XCTAssertEqual(source.anchors, [
            "top": .record(["block": "block_0", "empty": true]), "text": .record(["block": "block_1", "empty": false]), "mark": .record(["block": "block_2", "empty": true]),
        ])
    }

    func testListsNumberTheirItemsAndNestedBlocksPointAtThem() {
        let source = source([.list(items: [
            .text(.plain("one"), "1.", true), .text(.plain("two"), "", nil),
            .blocks([.paragraph(.plain("three")), .divider, .list(items: [.text(.plain("deep"), "a", false)], ordered: true)], nil, nil), .blocks([], nil, nil),
        ], ordered: true)])
        XCTAssertEqual(source.lists, [.list(["1.", .null, .null, .null]), .list(["a"])])
        let rows = rows(source)
        XCTAssertEqual(kinds(source), ["item", "item", "item", "divider", "item", "item"])
        XCTAssertEqual(rows.map { $0["checked"] }, [true, .null, .null, nil, false, .null])
        XCTAssertEqual(rows.map { $0["continued"] }, [nil, nil, true, nil, nil, false])
        XCTAssertEqual(rows[3]["index"], 1)
        XCTAssertEqual(rows[3]["upper"], "paragraph")
        XCTAssertEqual(rows[4]["path"]?.asList?.first?.asRecord?["item"], 2)
        XCTAssertEqual(rows[4]["path"]?.asList?.first?.asRecord?["kind"], "item")
        XCTAssertEqual(plain(rows[5]["runs"]), " ")
        let numbered = self.source([.list(items: [.blocks([.paragraph(.plain("one"))], "7.", true)], ordered: true)])
        XCTAssertEqual(numbered.lists, [.list(["7."])])
        XCTAssertEqual(self.rows(numbered).map { $0["checked"] }, [true])
    }

    func testQuotesKeepTheirPartsAndCaption() {
        let source = source([
            .blockQuote(blocks: [.paragraph(.plain("one")), .heading(text: .plain("two"), level: 3)], caption: .plain("by"), collapsed: true),
            .blockQuote(blocks: [.paragraph(.plain("text")), .divider], caption: .plain("caption"), collapsed: nil),
            .pullQuote(text: .plain("pull"), caption: .plain("who")),
        ])
        let rows = rows(source)
        XCTAssertEqual(kinds(source), ["quote", "text", "divider", "text", "pullQuote"])
        XCTAssertEqual(rows[0]["parts"]?.asList?.map(plain), ["one", "two"])
        XCTAssertEqual(plain(rows[0]["caption"]), "by")
        XCTAssertEqual(rows[0]["collapsed"], true)
        XCTAssertEqual(rows[3]["style"], "footer")
        XCTAssertEqual(rows[3]["path"]?.asList?.first?.asRecord?["kind"], "quote")
        XCTAssertEqual(plain(rows[4]["runs"]), "pull")
        XCTAssertEqual(plain(rows[4]["caption"]), "who")
        let open = self.source([.blockQuote(blocks: [.paragraph(.plain("open"))], caption: .empty, collapsed: false)])
        XCTAssertEqual(self.rows(open).map { $0["collapsed"] }, [false])
        XCTAssertEqual(partial(source), true)
    }

    func testNestedDetailsNumberThemselvesInReadingOrder() {
        let source = source([
            .details(title: .plain("outer"), blocks: [.details(title: .plain("inner"), blocks: [.paragraph(.plain("deep"))], expanded: false)], expanded: true),
            .details(title: .plain("next"), blocks: [], expanded: false),
        ])
        let rows = rows(source)
        XCTAssertEqual(kinds(source), ["details", "details", "text", "details"])
        XCTAssertEqual(rows.map { $0["details"] }, [0, 1, nil, 2])
        XCTAssertEqual(rows.map { $0["expanded"] }, [true, false, nil, false])
        XCTAssertEqual(rows[2]["path"]?.asList?.map { $0.asRecord?["details"] }, [0, 1])
    }

    func testDeepNestingKeepsThePathOfEveryLevel() {
        var block = InstantPageBlock.paragraph(.plain("deep"))
        for _ in 0 ..< 40 { block = .details(title: .plain("level"), blocks: [block], expanded: true) }
        let rows = rows(source([block]))
        XCTAssertEqual(rows.count, 41)
        XCTAssertEqual(rows.last?["path"]?.asList?.map { $0.asRecord?["details"] }, (0 ..< 40).map { .int($0) })
    }

    func testBlocksStopWhereRustStopsAndTheRestStays() {
        let nestings: [(InstantPageBlock) -> InstantPageBlock] = [
            { .cover($0) },
            { .list(items: [.blocks([$0], nil, nil)], ordered: false) },
            { .blockQuote(blocks: [$0, .divider], caption: .empty, collapsed: false) },
            { .details(title: .empty, blocks: [$0], expanded: true) },
            { .postEmbed(url: "", webpageId: nil, avatarId: nil, author: "", date: 0, blocks: [$0], caption: self.none) },
            { .collage(items: [$0], caption: self.none) },
            { .slideshow(items: [$0], caption: self.none) },
        ]
        func texts(_ depth: Int, _ block: InstantPageBlock, _ nest: (InstantPageBlock) -> InstantPageBlock) -> [String] {
            let source = source([(0 ..< depth).reduce(block) { block, _ in nest(block) }, .paragraph(.bold(.plain("after")))])
            if depth > 128 { XCTAssertEqual(partial(source), true) }
            return rows(source).map { plain($0["runs"]) }.filter { ["deep", "after"].contains($0) }
        }
        for (index, nest) in nestings.enumerated() {
            XCTAssertEqual(texts(128, .paragraph(.plain("deep")), nest), index < 5 ? ["deep", "after"] : ["after"])
            for depth in [129, 1000] { XCTAssertEqual(texts(depth, .paragraph(.plain("deep")), nest), ["after"], "\(index)") }
        }
        XCTAssertEqual(texts(100, .paragraph((0 ..< 28).reduce(.plain("deep")) { text, _ in .bold(text) }), nestings[3]), ["deep", "after"])
        XCTAssertEqual(texts(100, .paragraph((0 ..< 29).reduce(.plain("deep")) { text, _ in .bold(text) }), nestings[3]), ["after"])
    }

    func testImagesOpenTheGalleryAndMissingOnesLeaveThePagePartial() {
        let photo = image(1), bare = image(2, sizes: [])
        let source = source([
            .cover(.image(id: photo.imageId, caption: InstantPageCaption(text: .plain("caption"), credit: .plain("credit")), url: "https://example.com/photo", webpageId: EngineMedia.Id(namespace: 3, id: 9), spoiler: false)),
            .image(id: missing, caption: none, url: nil, webpageId: nil, spoiler: false), .image(id: bare.imageId, caption: none, url: nil, webpageId: nil, spoiler: false),
            .paragraph(.plain("after")),
        ], images: [photo, bare])
        XCTAssertEqual(kinds(source), ["media", "text"])
        let row = rows(source)[0]
        XCTAssertEqual(row["cover"], true)
        XCTAssertEqual(row["size"], .list([1280.0, 720.0]))
        XCTAssertEqual(plain(row["caption"]), "caption")
        XCTAssertEqual(plain(row["credit"]), "credit")
        XCTAssertEqual(row["tile"], .record(["key": "image_0", "kind": "photo", "image": "media:image_0", "gif": .null, "index": 0, "url": "https://example.com/photo", "webpageId": "3:9"]))
        XCTAssertEqual(rows(source)[1]["upper"], "cover")
        XCTAssertEqual(source.drawn["image_0"]?.role, .photo)
        XCTAssertEqual(source.gallery.map(\.url), [InstantPageUrlItem(url: "https://example.com/photo", webpageId: EngineMedia.Id(namespace: 3, id: 9))])
        XCTAssertEqual(source.gallery.first?.caption, .plain("caption"))
        XCTAssertEqual(partial(source), true)
    }

    func testVideosNeedAFileAndASize() {
        let sized = file(1, "video/mp4", [.ImageSize(size: PixelDimensions(width: 640, height: 360))]), bare = file(2, "video/mp4", [])
        func video(_ id: EngineMedia.Id) -> InstantPageBlock { .video(id: id, caption: none, autoplay: false, loop: false, spoiler: false) }
        let single = source([video(sized.fileId), video(bare.fileId), video(missing)], files: [sized, bare])
        XCTAssertEqual(kinds(single), ["media"])
        XCTAssertEqual(rows(single)[0]["size"], .list([640.0, 360.0]))
        XCTAssertEqual(single.gallery.map(\.caption), [.empty])
        XCTAssertEqual(partial(single), true)
        let collage = source([.collage(items: [video(sized.fileId), video(bare.fileId), video(missing), .divider], caption: none)], files: [sized, bare])
        XCTAssertEqual(rows(collage)[0]["tiles"]?.asList?.count, 2)
        XCTAssertEqual(rows(collage)[0]["total"], 4)
        XCTAssertEqual(collage.gallery.map(\.index), [0, 1])
    }

    func testASlideshowShowsOnlyItsImages() {
        let photo = image(1), clip = file(2, "video/mp4", [])
        let picture = InstantPageBlock.image(id: photo.imageId, caption: none, url: nil, webpageId: nil, spoiler: false)
        let source = source([.slideshow(items: [picture, .video(id: clip.fileId, caption: none, autoplay: true, loop: true, spoiler: false), picture], caption: none)], images: [photo], files: [clip])
        XCTAssertEqual(kinds(source), ["slideshow"])
        XCTAssertEqual(rows(source)[0]["slides"]?.asList?.map { $0.asRecord?["tile"]?.asRecord?["key"] }, ["slide_0", "slide_1"])
        XCTAssertEqual(source.drawn.values.map(\.role), [.thumbnail, .thumbnail])
        XCTAssertEqual(source.gallery.count, 2)
    }

    func testAudioNamesTheTrack() {
        let track = file(1, "audio/mpeg", [.Audio(isVoice: false, duration: 5, title: "Song", performer: "Band", waveform: nil)])
        let untitled = file(2, "audio/mpeg", [.FileName(fileName: "track.mp3"), .Audio(isVoice: false, duration: 5, title: "", performer: "", waveform: nil)])
        let voice = file(3, "audio/ogg", [.Audio(isVoice: true, duration: 5, title: "Hidden", performer: nil, waveform: nil)])
        let source = source([track.fileId, untitled.fileId, voice.fileId, missing].map { .audio(id: $0, caption: none) }, files: [track, untitled, voice])
        let rows = rows(source)
        XCTAssertEqual(rows.map { $0["audio"] }, ["2:1", "2:2", "2:3"])
        XCTAssertEqual(rows.map { $0["title"] }, ["Song", "track.mp3", ""])
        XCTAssertEqual(rows.map { $0["performer"] }, ["Band", "", ""])
        XCTAssertEqual(rows.map { $0["music"] }, [true, true, false])
        XCTAssertEqual(source.audio["2:2"]?.index, 1)
        XCTAssertEqual(source.gallery.map(\.caption), [nil, nil, nil])
        XCTAssertEqual(partial(source), true)
    }

    func testAMapDrawsASnapshotOfItsPlace() throws {
        let source = source([.map(latitude: 25.2, longitude: 55.3, zoom: 12, dimensions: PixelDimensions(width: 600, height: 300), caption: none)])
        let tile = try XCTUnwrap(rows(source)[0]["tile"]?.asRecord)
        XCTAssertEqual(tile["latitude"], 25.2)
        XCTAssertEqual(tile["longitude"], 55.3)
        XCTAssertEqual(rows(source)[0]["size"], .list([600.0, 300.0]))
        let drawn = try XCTUnwrap(source.drawn["map_0"])
        XCTAssertEqual(drawn.role, .map)
        XCTAssertFalse(drawn.fetches || drawn.observesStatus || drawn.showsPlay)
        let resource = try XCTUnwrap(drawn.statusResource?._asResource() as? MapSnapshotMediaResource)
        XCTAssertEqual([resource.width, resource.height, resource.zoom], [600, 300, 12])
        XCTAssertTrue(source.gallery.isEmpty)
    }

    func testWebEmbedsUseTheirCoverOrAWebView() throws {
        let cover = image(1)
        let source = source([
            .webEmbed(url: "https://example.com/v", html: nil, dimensions: PixelDimensions(width: 16, height: 9), caption: none, stretchToWidth: true, allowScrolling: false, coverId: cover.imageId),
            .webEmbed(url: nil, html: "<b></b>", dimensions: nil, caption: none, stretchToWidth: false, allowScrolling: true, coverId: cover.imageId),
        ], images: [cover])
        let rows = rows(source)
        XCTAssertEqual(rows[0]["tile"]?.asRecord?["url"], "https://example.com/v")
        XCTAssertEqual(rows[0]["embed"], .record(["key": "embed_0", "stretch": true]))
        XCTAssertEqual(rows[0]["size"], .list([16.0, 9.0]))
        XCTAssertEqual(source.drawn["embed_0"]?.role, .cover)
        XCTAssertEqual(rows[1]["tile"], .record(["key": "embed_1", "kind": "web"]))
        XCTAssertEqual(rows[1]["embed"], .record(["key": "embed_1", "stretch": false]))
        XCTAssertEqual(rows[1]["size"], .null)
        XCTAssertEqual(Array(source.embeds.keys), ["embed_1"])
        XCTAssertEqual(source.embeds["embed_1"]?.html, "<b></b>")
        XCTAssertEqual(source.embeds["embed_1"]?.site, "https://example.com/article")
        XCTAssertEqual(source.embeds["embed_1"]?.enableScrolling, true)
    }

    func testAPostShowsItsAuthorBlocksAndCaption() {
        let avatar = image(1)
        func post(_ author: String, _ avatarId: EngineMedia.Id?, _ caption: InstantPageCaption) -> InstantPageBlock {
            .postEmbed(url: "", webpageId: nil, avatarId: avatarId, author: author, date: 5, blocks: [.paragraph(.plain("post"))], caption: caption)
        }
        let source = source([post("Author", avatar.imageId, InstantPageCaption(text: .plain("text"), credit: .plain("credit"))), post("", avatar.imageId, none), post("Author", missing, none)], images: [avatar])
        let rows = rows(source)
        XCTAssertEqual(kinds(source), ["post", "text", "text", "text", "post", "text", "post", "text"])
        XCTAssertEqual(rows[0]["avatar"]?.asRecord?["key"], "avatar_0")
        XCTAssertEqual(rows[0]["date"], 5)
        XCTAssertEqual(rows[1]["path"]?.asList?.first?.asRecord?["kind"], "post")
        XCTAssertEqual(rows[2]["credited"], true)
        XCTAssertEqual(rows[3]["captioned"], true)
        XCTAssertEqual(rows[4]["avatar"], .null)
        XCTAssertEqual(rows[6]["avatar"], .null)
        let credited = self.rows(self.source([post("Author", nil, InstantPageCaption(text: .empty, credit: .plain("credit")))]))
        XCTAssertEqual(credited.map { $0["style"]?.asString }, [nil, "paragraph", "credit"])
        XCTAssertEqual(credited.last?["captioned"], false)
    }

    func testRelatedArticlesKeepTheirOrderAcrossBlocks() {
        let photo = image(1)
        let full = InstantPageRelatedArticle(url: "https://example.com/a", webpageId: EngineMedia.Id(namespace: 4, id: 6), title: "A", description: "About", photoId: photo.imageId, author: "Author", date: 9)
        let bare = InstantPageRelatedArticle(url: "", webpageId: EngineMedia.Id(namespace: 0, id: 0), title: nil, description: nil, photoId: missing, author: nil, date: nil)
        let source = source([.relatedArticles(title: .plain("More"), articles: [full, bare]), .relatedArticles(title: .empty, articles: [bare])], images: [photo])
        let rows = rows(source)
        XCTAssertEqual(kinds(source), ["relatedHeader", "relatedArticle", "relatedArticle", "relatedHeader", "relatedArticle"])
        XCTAssertEqual(rows.map { $0["article"] }, [nil, 0, 1, nil, 2])
        XCTAssertEqual(rows.map { $0["item"] }, [nil, 0, 1, nil, 0])
        XCTAssertEqual(rows[1]["webpageId"], "4:6")
        XCTAssertEqual(["url", "title", "description", "author", "date"].map { rows[1][$0] }, ["https://example.com/a", "A", "About", "Author", 9])
        XCTAssertEqual(rows[1]["tile"]?.asRecord?["kind"], "cover")
        XCTAssertEqual(rows[2]["tile"], .null)
        XCTAssertEqual(rows[2]["author"], .null)
        XCTAssertEqual(rows[2]["date"], .null)
        XCTAssertEqual(rows[2]["title"], "")
    }

    func testATableKeepsItsRowsLinksAndAnchorsForTheLayout() {
        func cell(_ text: RichText?) -> InstantPageTableCell { InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1) }
        let link = RichText.url(text: .plain("link"), url: "https://example.com/cell", webpageId: EngineMedia.Id(namespace: 1, id: 2))
        let source = source([
            .table(title: .plain("Table"), rows: [InstantPageTableRow(cells: [cell(link), cell(nil)]), InstantPageTableRow(cells: [cell(.anchor(text: .plain("x"), name: "cell"))])], bordered: true, striped: false, compact: false),
            .table(title: .empty, rows: [], bordered: false, striped: true, compact: false),
        ])
        XCTAssertEqual(kinds(source), ["table", "table"])
        XCTAssertEqual(plain(rows(source)[0]["runs"]), "Table")
        XCTAssertEqual(source.tables["block_0"]?.rows.map(\.cells.count), [2, 1])
        XCTAssertEqual(source.tables["block_0"]?.bordered, true)
        XCTAssertEqual(source.tables["block_1"]?.striped, true)
        XCTAssertEqual(source.tables["block_0"]?.striped, false)
        XCTAssertEqual(source.tables["block_1"]?.bordered, false)
        XCTAssertEqual(source.tables["block_0"]?.runs.map { plain($0) }, ["link", "", "x"])
        XCTAssertEqual(source.links["https://example.com/cell"], "1:2")
        XCTAssertEqual(source.anchors["cell"], .record(["block": "block_0", "empty": false]))
    }

    func testCodeAsksForColorsOnlyWithALanguage() {
        let source = source([.preformatted(text: .plain("let a = 1"), language: "Swift"), .preformatted(text: .plain("plain"), language: nil), .preformatted(text: .empty, language: "swift")])
        let rows = rows(source)
        XCTAssertEqual(kinds(source), ["code", "code", "code"])
        XCTAssertEqual(rows.map { $0["language"] }, ["Swift", "", "swift"])
        XCTAssertEqual(rows.map { $0["code"] }, ["let a = 1", nil, nil])
        XCTAssertEqual(rows.map { $0["syntax"] }, [.list([]), nil, nil])
        XCTAssertEqual(source.codeHighlights.map(\.key), [InstantPageCodeHighlightKey(code: "let a = 1", language: "swift")])
    }

    func testThePreviewImageOfThePageIsPartOfItsMedia() {
        let preview = image(7)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: preview, file: nil, story: nil, attributes: [], instantPage: nil)
        let page = InstantPage(blocks: [.image(id: preview.imageId, caption: none, url: nil, webpageId: nil, spoiler: false)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        XCTAssertEqual(InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 1), content: .Loaded(content))).drawn.count, 1)
        XCTAssertTrue(InstantPageSource(page: page, webPage: webpage).drawn.isEmpty)
    }

    func testTheFirstBlockDecidesWhichArticleALinkOpens() {
        func link(_ id: Int64) -> InstantPageBlock { .paragraph(.url(text: .plain("link"), url: "https://example.com", webpageId: EngineMedia.Id(namespace: 1, id: id))) }
        XCTAssertEqual(source([link(1), link(2)]).links, ["https://example.com": "1:1"])
    }

    func testTheSameImageInAnotherRoleOrAnotherImageIsNotTheSame() {
        let photo = InstantPageDrawnMedia(role: .photo, image: image(1), webpage: webpage)
        XCTAssertTrue(photo.isSame(as: InstantPageDrawnMedia(role: .photo, image: image(1), webpage: webpage)))
        XCTAssertFalse(photo.isSame(as: InstantPageDrawnMedia(role: .thumbnail, image: image(1), webpage: webpage)))
        XCTAssertFalse(photo.isSame(as: InstantPageDrawnMedia(role: .photo, image: image(2), webpage: webpage)))
    }

    func testACoverWatchesItsLastSizeAndAPhotoItsLargest() {
        let picture = image(1, sizes: [(1280, 720), (90, 60)])
        func watched(_ role: InstantPageDrawnMedia.Role) -> EngineMediaResource.Id? { InstantPageDrawnMedia(role: role, image: picture, webpage: webpage).statusResource?.id }
        XCTAssertEqual(watched(.cover), EngineMediaResource.Id(picture.representations[1].resource.id))
        XCTAssertEqual(watched(.photo), EngineMediaResource.Id(picture.representations[0].resource.id))
    }

    func testIdentifiersOfMediaRoundTripAndRefuseBrokenText() {
        for id in [EngineMedia.Id(namespace: 0, id: 0), EngineMedia.Id(namespace: -3, id: .min), EngineMedia.Id(namespace: .max, id: .max)] {
            XCTAssertEqual(ArticleIdentifiers.decodeMediaId(ArticleIdentifiers.encodeMediaId(id)), id)
        }
        XCTAssertEqual(ArticleIdentifiers.encodeMediaId(nil), "")
        for text in ["", ":", "1", "1:", ":1", "a:1", "1:a", "1:2:3", "2147483648:1", "1:9223372036854775808"] { XCTAssertNil(ArticleIdentifiers.decodeMediaId(text), text) }
    }
}
