import Foundation
@testable import InputDataUI
import LoomApp
import LoomCore
import LoomSignalBridge
import LoomTelegram
import TelegramCore
import UITestSupport
import XCTest
@testable import StoriesUI

final class StoryViewerRulesTests: XCTestCase {
    private func field(_ row: LoomMenuEntry, _ name: String) -> Value? {
        guard case let .record(record) = row.data else { return nil }
        return record[name]
    }

    func testMediaTooltipFactsAndSaveableMediaHelpers() {
        let resource = LocalFileMediaResource(fileId: 1)
        let image = TelegramMediaImage(
            imageId: EngineMedia.Id(namespace: 0, id: 1),
            representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
            immediateThumbnailData: nil,
            reference: nil,
            partialReference: nil,
            flags: []
        )
        let video = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 2), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let gif = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 3), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 2, size: PixelDimensions(width: 100, height: 100), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil), .Animated], alternativeRepresentations: [])
        let sticker = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 4), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        let audio = TelegramMediaFile(fileId: EngineMedia.Id(namespace: 0, id: 5), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [.Audio(isVoice: false, duration: 10, title: "Song", performer: "Artist", waveform: nil)], alternativeRepresentations: [])

        func facts(_ medias: [EngineMedia]) -> [String: Value] {
            guard case let .record(fields) = StoryViewerLoomLibrary.mediaFacts(medias) else { return [:] }
            return fields.dictionary
        }
        let none: [String: Value] = ["count": .int(0), "image": .bool(false), "sticker": .bool(false), "video": .bool(false), "animated": .bool(false), "music": .bool(false)]
        XCTAssertEqual(facts([]), none)
        XCTAssertEqual(facts([.image(image), .file(video)]), none.merging(["count": .int(2), "image": .bool(true)]) { $1 })
        XCTAssertEqual(facts([.image(image)]), none.merging(["count": .int(1), "image": .bool(true)]) { $1 })
        XCTAssertEqual(facts([.file(video)]), none.merging(["count": .int(1), "video": .bool(true)]) { $1 })
        XCTAssertEqual(facts([.file(gif)]), none.merging(["count": .int(1), "video": .bool(true), "animated": .bool(true)]) { $1 })
        XCTAssertEqual(facts([.file(sticker)]), none.merging(["count": .int(1), "sticker": .bool(true)]) { $1 })
        XCTAssertEqual(facts([.file(audio)]), none.merging(["count": .int(1), "music": .bool(true)]) { $1 })

        let ownImageStory = EngineStoryItem(id: 1, timestamp: 1_700_000_000, expirationTimestamp: 1_700_086_400, media: EngineMedia(image), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: true, myReaction: nil, paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil)
        let savedOwn = StoryViewerLoomLibrary.saveableMediaFile(for: ownImageStory, isOwn: true)
        let savedOther = StoryViewerLoomLibrary.saveableMediaFile(for: ownImageStory, isOwn: false)
        XCTAssertTrue(savedOwn?.fileName?.hasPrefix("My Story ") == true)
        XCTAssertTrue(savedOther?.fileName?.hasPrefix("Story ") == true)

        let videoStory = EngineStoryItem(id: 2, timestamp: 1_700_000_000, expirationTimestamp: 1_700_086_400, media: EngineMedia(video), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true, isPending: false, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, paid: nil, myPaidReactionCount: 0, myPaidReactionPrivacy: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil)
        XCTAssertEqual(StoryViewerLoomLibrary.saveableMediaFile(for: videoStory, isOwn: false)?.fileId, video.fileId)
    }

    func testContextRowsPreserveAnimationOrderAndTheSelectedHandler() throws {
        var picks: [String] = []
        let items = LoomMenuHost.items(.list([
            .record(["title": .string("Copy Link"), "id": .string("copy"), "icon": .string("menu_copy_link"), "key": .string("⌘C")]),
            .record(["title": .string("Save"), "id": .string("save"), "icon": .string("menu_save_as"), "checked": .bool(true)]),
            .record(["separator": .bool(true)]),
            .record(["title": .string("https://example.com/story"), "enabled": .bool(false)]),
            .record(["title": .string("Delete"), "id": .string("delete"), "icon": .string("menu_delete"), "destructive": .bool(true)])
        ])) { picks.append($0.text) }
        var hovered = false
        items[0].hover = { hovered = true }
        let menu = LoomMenuHost.menu(items)

        let shown = LoomAppMenu(menu: menu), rows = shown.entries(menu)
        XCTAssertEqual(rows.map(\.title), ["Copy Link", "Save", "", "https://example.com/story", "Delete"])
        XCTAssertEqual(menu.items.map(\.itemImage), ["menu_copy_link", "menu_save_as", nil, nil, "menu_delete"])
        XCTAssertEqual(rows[0].key, "⌘C")
        XCTAssertEqual(field(rows[1], "checked"), .bool(true))
        shown.items[try XCTUnwrap(field(rows[0], "pick")?.asInt)].hover?()
        XCTAssertTrue(hovered)
        XCTAssertTrue(rows[2].separator)
        XCTAssertFalse(rows[3].enabled)
        XCTAssertEqual(field(rows[4], "destructive"), .bool(true))
        shown.pick(try XCTUnwrap(field(rows[4], "pick")?.asInt))
        XCTAssertEqual(picks, ["delete"])
    }

    func testContentPlacementCentersTheNativeContainerWithoutAWindow() {
        Hosts.prepare(); TestTheme.once
        let view = StoryListView(size: CGSize(width: 801, height: 700))
        view.updateLayout()
        XCTAssertEqual(view.containerBox, CGRect(x: 235, y: 20, width: 331, height: 700))
    }
}
