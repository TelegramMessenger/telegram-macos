import EmojiCatalog
import LoomCore
import Postbox
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomEmojiCatalogTests: XCTestCase {
    private func file(_ id: Int64, alt: String? = nil, sticker: String? = nil, premium: Bool = false, mime: String = "application/x-tgsticker") -> TelegramMediaFile {
        var attributes: [TelegramMediaFileAttribute] = []
        if let alt { attributes.append(.CustomEmoji(isPremium: premium, isSingleColor: false, alt: alt, packReference: nil)) }
        if let sticker { attributes.append(.Sticker(displayText: sticker, packReference: nil, maskData: nil)) }
        let resource = CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: 0, size: nil, fileReference: nil, fileName: nil)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [],
                                 videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private func lists(status: [TelegramMediaFile] = [], featured: [TelegramMediaFile] = [], top: [RecentReactionItem] = []) -> LoomEmojiWindow.Lists {
        (media: ["recentStatus": status.map { RecentMediaItem($0) }, "featuredStatus": featured.map { RecentMediaItem($0) }],
         reactions: ["topReactions": top], gifts: [])
    }

    private func records(_ value: Value?) -> [LoomRecord] {
        (value?.asList ?? []).compactMap { if case let .record(record) = $0 { return record }; return nil }
    }

    private func ids(_ fields: [String: Value]) -> [String] {
        var result: [String] = []
        for name in ["statusDefaults", "featuredStatus", "statusSearch"] { result += records(fields[name]).compactMap { $0["id"]?.asString } }
        for entry in records(fields["recentStatus"]) { if case let .record(item)? = entry["item"], let id = item["id"]?.asString { result.append(id) } }
        for entry in records(fields["topReactions"]) { if case let .record(item)? = entry["item"], let id = item["id"]?.asString { result.append(id) } }
        if case let .record(clear) = fields["clear"] ?? .null, let id = clear["id"]?.asString { result.append(id) }
        return result
    }

    func testEveryItemOfASnapshotCanBeChosenAndEachFileHasOneIdOfTheSharedCatalog() {
        var index = LoomEmojiCatalog.Index()
        let heart = file(1, alt: "❤️"), fire = file(2, alt: "🔥", premium: true), thumb = file(3, sticker: "👍")
        let fields = index.fill(status: true, defaults: [heart], lists: lists(status: [fire, heart], featured: [fire], top: [RecentReactionItem(.custom(.init(fire)))]),
                                reactions: nil, clear: { self.file(0, mime: "bundle/clear") }, isDefault: { $0.fileId.id == 1 })
        let all = ids(fields)
        XCTAssertFalse(all.isEmpty)
        for id in all { XCTAssertNotNil(index.file(id), id) }
        XCTAssertEqual(Set(all), ["\(Namespaces.Media.CloudFile)_0", "\(Namespaces.Media.CloudFile)_1", "\(Namespaces.Media.CloudFile)_2"])
        XCTAssertEqual(all.filter { $0.hasSuffix("_2") }.count, 5, "the same file is one id in every list")
        _ = thumb
    }

    func testTheClearItemIsMarkedAndNotChoosableWithATimer() {
        var index = LoomEmojiCatalog.Index()
        let fields = index.fill(status: true, defaults: [], lists: lists(), reactions: nil, clear: { self.file(0, mime: "bundle/clear") }, isDefault: { _ in false })
        guard case let .record(clear) = fields["clear"] ?? .null else { return XCTFail("no clear item") }
        XCTAssertEqual(clear["clear"], .bool(true))
        XCTAssertEqual(clear["isBundle"], .bool(true))
        XCTAssertEqual(index.file(clear["id"]?.asString ?? "")?.clear, true)
        let none = index.fill(status: false, defaults: [], lists: lists(), reactions: nil, clear: { self.file(9) }, isDefault: { _ in false })
        XCTAssertEqual(none["clear"], .null)
    }

    func testPremiumAndDefaultPackMarksComeFromTheSharedRecords() {
        var index = LoomEmojiCatalog.Index()
        let fields = index.fill(status: true, defaults: [], lists: lists(status: [file(1, alt: "🔥", premium: true), file(2, alt: "😀")]), reactions: nil,
                                clear: { self.file(0) }, isDefault: { $0.fileId.id == 2 })
        let rows = records(fields["recentStatus"])
        XCTAssertEqual(rows.map { $0["fromDefaultPack"] }, [.bool(false), .bool(true)])
        let items = rows.compactMap { entry -> LoomRecord? in if case let .record(item)? = entry["item"] { return item }; return nil }
        XCTAssertEqual(items.map { $0["isPremium"] }, [.bool(true), .bool(false)])
        XCTAssertEqual(items.map { $0["isCustomEmoji"] }, [.bool(true), .bool(true)])
    }

    func testOnlyACustomEmojiFileIsMarkedCustomAndAReactionAnimationWithoutStickerTextIsNot() {
        var index = LoomEmojiCatalog.Index()
        let animation = file(7), custom = file(8, alt: "🔥")
        let fields = index.fill(status: false, defaults: [], lists: lists(top: [RecentReactionItem(.custom(.init(custom)))]), reactions: nil, clear: { self.file(0) }, isDefault: { _ in false })
        guard case let .record(reaction)? = records(fields["topReactions"]).first?["item"] else { return XCTFail("no reaction item") }
        XCTAssertEqual(reaction["isCustomEmoji"], .bool(true))
        let plain = index.frame.files([animation])
        guard case let .record(item)? = plain.asList?.first else { return XCTFail("no item") }
        XCTAssertEqual(item["isCustomEmoji"], .bool(false))
        XCTAssertEqual(item["stickerText"], .null)
    }
}
