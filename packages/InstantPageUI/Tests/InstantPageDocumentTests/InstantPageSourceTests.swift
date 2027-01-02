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
    private func document(_ source: InstantPageSource) -> [String: Value] { source.document(scale: 2, ring: "#112233", colors: ["text": "#000000"], fonts: ["mono": 1]) }
    private func plain(_ value: Value?) -> String { (value?.asList ?? []).compactMap { $0.asRecord?["text"]?.asString }.joined() }

    func testDrawnRolesAndGalleryWiring() {
        let photo = image(1), bare = image(2, sizes: [])
        let clip = file(2, "video/mp4", [])
        let picture = InstantPageBlock.image(id: photo.imageId, caption: InstantPageCaption(text: .plain("caption"), credit: .plain("credit")), url: "https://example.com/photo", webpageId: EngineMedia.Id(namespace: 3, id: 9), spoiler: false)
        let list = source([
            .blockQuote(blocks: [.paragraph(.plain("quote"))], caption: .plain("by"), collapsed: nil),
            .postEmbed(url: "", webpageId: nil, avatarId: photo.imageId, author: "Poster", date: 5, blocks: [.divider], caption: none),
            .relatedArticles(title: .plain("More"), articles: [InstantPageRelatedArticle(url: "https://example.com/a", webpageId: EngineMedia.Id(namespace: 4, id: 6), title: "A", description: "About", photoId: photo.imageId, author: "Writer", date: 9)]),
        ], images: [photo])
        XCTAssertEqual(rows(list)[0]["collapsed"], .bool(false))
        XCTAssertEqual(list.drawn.mapValues(\.role), ["avatar_0": .thumbnail, "cover_1": .thumbnail])
        let images = source([.cover(picture), .image(id: missing, caption: none, url: nil, webpageId: nil, spoiler: false), .image(id: bare.imageId, caption: none, url: nil, webpageId: nil, spoiler: false)], images: [photo, bare])
        XCTAssertEqual(images.drawn["image_0"]?.role, .photo)
        XCTAssertEqual(images.gallery.map(\.url), [InstantPageUrlItem(url: "https://example.com/photo", webpageId: EngineMedia.Id(namespace: 3, id: 9))])
        XCTAssertEqual(images.gallery.first?.caption, .plain("caption"))
        XCTAssertEqual(document(images)["partial"], true)
        let slides = source([.slideshow(items: [picture, .video(id: clip.fileId, caption: none, autoplay: true, loop: true, spoiler: false), picture], caption: none)], images: [photo], files: [clip])
        XCTAssertEqual(slides.drawn.values.map(\.role), [.thumbnail, .thumbnail])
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
            if depth > 128 { XCTAssertEqual(document(source)["partial"], true) }
            return rows(source).map { plain($0["runs"]) }.filter { ["deep", "after"].contains($0) }
        }
        for (index, nest) in nestings.enumerated() {
            XCTAssertEqual(texts(128, .paragraph(.plain("deep")), nest), index < 5 ? ["deep", "after"] : ["after"])
            for depth in [129, 1000] { XCTAssertEqual(texts(depth, .paragraph(.plain("deep")), nest), ["after"], "\(index)") }
        }
        XCTAssertEqual(texts(100, .paragraph((0 ..< 28).reduce(.plain("deep")) { text, _ in .bold(text) }), nestings[3]), ["deep", "after"])
        XCTAssertEqual(texts(100, .paragraph((0 ..< 29).reduce(.plain("deep")) { text, _ in .bold(text) }), nestings[3]), ["after"])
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
        XCTAssertEqual(document(source)["partial"], true)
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

    func testATableKeepsItsRowsForTheLayout() {
        func cell(_ text: RichText?) -> InstantPageTableCell { InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1) }
        let source = source([
            .table(title: .plain("Table"), rows: [InstantPageTableRow(cells: [cell(.plain("link")), cell(nil)]), InstantPageTableRow(cells: [cell(.plain("x"))])], bordered: true, striped: false, compact: false),
            .table(title: .empty, rows: [], bordered: false, striped: true, compact: false),
        ])
        XCTAssertEqual(source.tables["block_0"]?.rows.map(\.cells.count), [2, 1])
        XCTAssertEqual(source.tables["block_0"]?.bordered, true)
        XCTAssertEqual(source.tables["block_1"]?.striped, true)
        XCTAssertEqual(source.tables["block_0"]?.striped, false)
        XCTAssertEqual(source.tables["block_1"]?.bordered, false)
    }

    func testThePreviewImageOfThePageIsPartOfItsMedia() {
        let preview = image(7)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: preview, file: nil, story: nil, attributes: [], instantPage: nil)
        let page = InstantPage(blocks: [.image(id: preview.imageId, caption: none, url: nil, webpageId: nil, spoiler: false)], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        XCTAssertEqual(InstantPageSource(page: page, webPage: TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 1), content: .Loaded(content))).drawn.count, 1)
        XCTAssertTrue(InstantPageSource(page: page, webPage: webpage).drawn.isEmpty)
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
