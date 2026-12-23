@testable import ClientApp
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientAlbumTests: XCTestCase {
    private func resource(_ sample: SampleApp, _ name: String) throws -> LocalFileMediaResource {
        let id = try XCTUnwrap(ClientSampleChannels.files.first { $0.file == name }?.id)
        let resource = LocalFileMediaResource(fileId: id)
        XCTAssertNotNil(sample.account.postbox.mediaBox.completedResourcePath(resource))
        return resource
    }

    private func photo(_ sample: SampleApp, _ name: String) throws -> TelegramMediaImage {
        let resource = try resource(sample, name)
        let size = name == "photo.png" ? PixelDimensions(width: 1920, height: 1200) : PixelDimensions(width: 512, height: 512)
        let image = TelegramMediaImageRepresentation(dimensions: size, resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: resource.fileId), representations: [image], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func video(_ sample: SampleApp, id: Int64 = 71, flags: TelegramMediaVideoFlags = [], animated: Bool = false) throws -> TelegramMediaFile {
        let size = PixelDimensions(width: 320, height: 180)
        let preview = TelegramMediaImageRepresentation(dimensions: size, resource: try resource(sample, "video.jpg"), progressiveSizes: [], immediateThumbnailData: nil)
        var attributes: [TelegramMediaFileAttribute] = [.Video(duration: 4, size: size, flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)]
        if animated { attributes.append(.Animated) }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: try resource(sample, "video.mp4"), previewRepresentations: [preview],
                                 videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    private func openPairs(_ sample: SampleApp, _ items: [Media], caption: Int = 0, separate: Bool = false, groupSize: Int = 2, protected: Set<Int> = [], forwardingDisabled: Set<Int> = [], hidden: Range<Int>? = nil) throws -> (Screen, Int, [Message]) {
        let peer = ClientSample.user(42, "Robin Fisher").peer
        let ids = items.indices.map { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32($0 + 1)) }
        let messages = try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> [Message] in
            transaction.updatePeersInternal([peer]) { $1 }
            let stored = items.indices.map { index -> StoreMessage in
                let media = [items[index]]
                return StoreMessage(id: ids[index], customStableId: nil, globallyUniqueId: nil, groupingKey: Int64(123 + index / groupSize), threadId: nil, timestamp: 1_700_000_000, flags: protected.contains(index) ? [.Incoming, .CopyProtected] : [.Incoming],
                                    tags: ClientSampleChannels.tags(media), globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: index == caption ? "Lake" : "",
                                    attributes: forwardingDisabled.contains(index) ? [EphemeralMessageAttribute(receiverId: 42, isForwardingDisabled: true)] : hidden.map { [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: $0, type: .Spoiler)])] } ?? [], media: media)
            }
            ClientSample.keep(stored, in: peer.id, last: Int32(stored.count), transaction)
            return ids.compactMap { transaction.getMessage($0) }
        }))
        XCTAssertEqual(messages.map(\.id), ids)
        let keys = messages.map { Int($0.stableId) }, key = try XCTUnwrap(keys.first)
        try sample.tap("settings-close")
        let chats = try XCTUnwrap(sample.app.screens["chats"])
        chats.send("open", [.string("chat-\(peer.id.toInt64())")])
        try sample.settle("album history") { sample.app.screens["history"]?.value("rows").asList?.contains { $0.fields?["k"]?.asInt == key } == true }
        let history = try XCTUnwrap(sample.app.screens["history"])
        let rows = try XCTUnwrap(history.value("rows").asList)
        let expected = separate ? keys : keys.indices.filter { $0.isMultiple(of: groupSize) }.map { keys[$0] }
        XCTAssertEqual(rows.compactMap { $0.fields?["k"]?.asInt }.filter(keys.contains), expected)
        return (history, key, messages)
    }

    private func reply(_ sample: SampleApp, expecting text: String) throws {
        try sample.tap(sample.app.strings.localized("Message.Context.Reply1"))
        try sample.settle("reply to \(text)") { sample.app.window?.value("quote").fields?["text"]?.asString == text }
    }

    func testASpoilerInACaptionIsNotReadAloud() throws {
        let sample = try SampleApp(self)
        let (history, key, _) = try openPairs(sample, try ["photo.png", "photo.jpg"].map { try photo(sample, $0) }, hidden: 1 ..< 4)
        let caption = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields?["av"]?.asString)
        XCTAssertTrue(caption.hasPrefix("L"), caption)
        XCTAssertEqual(caption.count, 4)
        XCTAssertFalse(caption.contains("ake"), caption)
    }

    func testIncomingPhotosShareARowButReplyToTheChosenPhoto() throws {
        let sample = try SampleApp(self), photos = try ["photo.png", "photo.jpg"].map { try photo(sample, $0) }
        let (history, key, _) = try openPairs(sample, photos)
        let images = photos.map { ClientMedia.prefix + "photo \($0.imageId.namespace) \($0.imageId.id)" }
        try sample.settle("both album photos") { images.allSatisfy(sample.shows) }
        let label = sample.app.strings.localized("Chat.List.Photo")
        let group = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields)
        XCTAssertEqual(group["al"]?.asString, sample.app.strings.formatted("PeerInfo.MediaList.Photos", [2]))
        XCTAssertEqual(group["av"]?.asString, "Lake")
        XCTAssertEqual(group["aa"]?.asList, [.string(label + " 1"), .string(label + " 2")])
        for (image, expected) in zip(images, [label + ", Lake", label]) {
            try sample.tap(image, button: 1)
            try reply(sample, expecting: expected)
        }
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", 0]), true)
        try reply(sample, expecting: label + ", Lake")
    }

    func testMixedAlbumUsesVideoCaptionAndAddressesEachTileByAccessibility() throws {
        let sample = try SampleApp(self), strings = sample.app.strings
        let (history, key, _) = try openPairs(sample, [photo(sample, "photo.png"), video(sample)], caption: 1)
        let group = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields)
        let photos = try XCTUnwrap(strings.formatted("PeerInfo.MediaList.Photos", [1]))
        let videos = try XCTUnwrap(strings.formatted("PeerInfo.MediaList.Videos", [1]))
        let image = strings.localized("Chat.List.Photo"), clip = strings.localized("Chat.List.Video")
        XCTAssertEqual(group["al"]?.asString, photos + ", " + videos)
        XCTAssertEqual(group["av"]?.asString, "Lake")
        XCTAssertEqual(group["aa"]?.asList, [.string(image + " 1"), .string(clip + " 2")])
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", 1]), true)
        try reply(sample, expecting: clip + ", Lake")
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", 0]), true)
        try reply(sample, expecting: image)
    }

    func testSaveAllCountsOnlyTheUnprotectedPhotosInTheSelectedRow() throws {
        let sample = try SampleApp(self), photo = try photo(sample, "photo.jpg"), clip = try video(sample)
        let (history, key, messages) = try openPairs(sample, [photo, clip, photo, photo, clip, photo], groupSize: 3, protected: [5])
        let window = try XCTUnwrap(sample.app.window)
        func menu(_ row: Int, _ tile: Int) throws -> [String] {
            XCTAssertEqual(history.emitted?("drawnRow", [.int(row), "action", .int(tile)]), true)
            sample.draw()
            let items = try XCTUnwrap(window.value("menu").asList)
            _ = window.emitted?("menuClosed", [])
            return items.compactMap { $0.fields?["id"]?.asString }
        }
        let first = try menu(key, 1)
        XCTAssertTrue(first.contains("saveAllPhotos"))
        XCTAssertTrue(first.contains("saveFile"))
        XCTAssertTrue(try menu(key, 0).contains("saveImage"))
        let second = Int(messages[3].stableId)
        XCTAssertFalse(try menu(second, 1).contains("saveAllPhotos"))
        XCTAssertFalse(try menu(second, 2).contains("saveImage"))
    }

    func testMenuInTheGutterStillTargetsOneTile() {
        let peer = ClientSample.user(42, "Robin Fisher").peer.id
        let first = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 1)
        let second = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: 2)
        let row = ClientRow(key: 1, data: .null, height: 110, tiles: [
            (CGRect(x: 0, y: 0, width: 100, height: 80), first),
            (CGRect(x: 102, y: 0, width: 100, height: 80), second),
        ])
        XCTAssertEqual(row.tile(at: CGPoint(x: 101, y: 40)), first)
        XCTAssertEqual(row.tile(at: CGPoint(x: 103, y: 40)), second)
        XCTAssertNil(row.tile(at: CGPoint(x: 50, y: 90)))
        XCTAssertNil(row.tile(at: CGPoint(x: -1, y: 40)))
        XCTAssertNil(row.tile(at: CGPoint(x: 203, y: 40)))
    }

    func testForwardRequiresEverySourceToStillBeAvailable() throws {
        let sample = try SampleApp(self), photo = try photo(sample, "photo.png")
        let (_, _, messages) = try openPairs(sample, [photo, try video(sample)])
        let ids = messages.map(\.id)
        var current = Dictionary(uniqueKeysWithValues: messages.map { ($0.id, $0) })
        func allowed(_ protected: Bool) -> Bool {
            ClientHistory.canForward(ids, from: ids[0].peerId, protected: protected) { current[$0] }
        }
        XCTAssertTrue(allowed(false))
        XCTAssertFalse(allowed(true))
        current[ids[1]] = nil
        XCTAssertFalse(allowed(false))
    }

    func testForwardUsesTheWholeAlbumFromItsCaptionAndOneItemFromATile() throws {
        let sample = try SampleApp(self), photo = try photo(sample, "photo.png"), clip = try video(sample)
        let (history, key, messages) = try openPairs(sample, [photo, clip, photo, clip, photo, photo], caption: 1, protected: [3], forwardingDisabled: [5])
        let window = try XCTUnwrap(sample.app.window), strings = sample.app.strings
        func forward(_ key: Int, tile: Int? = nil) throws -> Bool {
            let action: [Value] = tile.map { [.int(key), "action", .int($0)] } ?? [.int(key), "menu"]
            XCTAssertEqual(history.emitted?("drawnRow", action), true)
            sample.draw()
            let items = try XCTUnwrap(window.value("menu").asList)
            guard let index = items.firstIndex(where: { $0.fields?["id"]?.asString == "forward" }) else {
                _ = window.emitted?("menuClosed", [])
                return false
            }
            XCTAssertEqual(window.emitted?("menuPick", [.int(index)]), true)
            sample.draw()
            return true
        }
        let photos = try XCTUnwrap(strings.formatted("PeerInfo.MediaList.Photos", [1]))
        let videos = try XCTUnwrap(strings.formatted("PeerInfo.MediaList.Videos", [1]))
        XCTAssertTrue(try forward(key))
        XCTAssertEqual(window.value("forwarding").asString, photos + ", " + videos)
        _ = window.emitted?("forwardClosed", [])
        XCTAssertTrue(try forward(key, tile: 1))
        XCTAssertEqual(window.value("forwarding").asString, strings.localized("Chat.List.Video") + ", Lake")
        _ = window.emitted?("forwardClosed", [])
        let second = Int(messages[2].stableId)
        XCTAssertFalse(try forward(second))
        XCTAssertFalse(try forward(second, tile: 1))
        XCTAssertFalse(try forward(Int(messages[4].stableId)))
        XCTAssertFalse(try forward(Int(messages[4].stableId), tile: 1))
        XCTAssertTrue(try forward(second, tile: 0))
        XCTAssertEqual(window.value("forwarding").asString, strings.localized("Chat.List.Photo"))
    }

    func testSameVideoInTwoMessagesHasIndependentMenusAndOpensItsOwnCopy() throws {
        let sample = try SampleApp(self), clip = try video(sample)
        let (history, key, messages) = try openPairs(sample, [clip, clip])
        let label = sample.app.strings.localized("Chat.List.Video")
        let group = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields)
        XCTAssertEqual(group["al"]?.asString, sample.app.strings.formatted("PeerInfo.MediaList.Videos", [2]))
        XCTAssertEqual(group["aa"]?.asList, [.string(label + " 1"), .string(label + " 2")])

        let account = sample.account, pictures = ClientPictures(account), labels = ClientLabels(sample.app.strings, events: sample.app.events, account: account.peerId)
        let media = ClientMedia(account, engine: TelegramEngine(account: account), pictures: pictures)
        let entries = messages.map { MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)) }
        let album = try XCTUnwrap(ClientAlbum(entries[...], media: media))
        func render(width: CGFloat) -> ClientRow {
            let bubble = ClientBubble(screen: history, labels: labels, account: account.peerId, width: width, media: media, avatars: ClientAvatars(labels, pictures: pictures))
            return bubble.row(album.caption, previous: nil, next: nil, album: album)
        }
        let row = render(width: 592)
        XCTAssertEqual(row.data.fields?["cells"]?.asList?.compactMap { $0.fields?["acc"] }.count, 2)
        let compact = try XCTUnwrap(render(width: 220).data.fields?["cells"]?.asList)
        XCTAssertEqual(compact.compactMap { $0.fields?["ps"]?.asString }, ["icon", "icon"])
        XCTAssertEqual(compact.compactMap { $0.fields?["pd"]?.asDouble }, [30, 30])
        XCTAssertTrue(compact.allSatisfy { $0.fields?["acc"] == nil })
        let plays = row.regions.compactMap { region -> ClientItem? in
            guard case let .play(item) = region.action else { return nil }
            XCTAssertEqual(row.tile(at: CGPoint(x: region.frame.midX, y: region.frame.midY)), item.message)
            return item
        }
        XCTAssertEqual(plays.compactMap(\.message), messages.map(\.id))
        XCTAssertEqual(Set(plays.map(\.key)).count, 1)
        XCTAssertEqual(Set(plays.map(\.name)).count, 2)
        for (item, expected) in zip(plays, [label + ", Lake", label]) {
            try sample.tap(item.name, button: 1)
            try reply(sample, expecting: expected)
        }
        for (item, message) in zip(plays, messages) {
            try sample.tap(item.name)
            try see(message, in: sample)
            XCTAssertEqual(Desktop.back?(), true)
            try sample.settle("the chat") { sample.app.screens["gallery"] == nil }
        }
    }

    private func see(_ message: Message, in sample: SampleApp) throws {
        try sample.settle("message \(message.id.id) in the gallery") { sample.app.screens["gallery"]?.value("item").fields?["id"]?.asString == "client-gallery:\(message.stableId)" }
    }

    func testEveryPhotoOpensInTheGalleryAndTheArrowsFollowTheAlbums() throws {
        let sample = try SampleApp(self), photos = try ["photo.png", "photo.jpg", "video.jpg"].map { try photo(sample, $0) }
        let (_, _, messages) = try openPairs(sample, photos)
        XCTAssertEqual(messages.count, 3)
        for message in messages {
            try sample.tap(message)
            try see(message, in: sample)
            XCTAssertEqual(Desktop.back?(), true)
            try sample.settle("the chat") { sample.app.screens["gallery"] == nil }
        }
        XCTAssertEqual(sample.history?.rows.map(\.tiles.count).filter { $0 > 0 }, [2])
        try sample.tap(messages[0])
        try sample.settle("the other photos") { sample.app.screens["gallery"]?.value("item").fields?["next"]?.isTruthy == true }
        for (key, path) in [("right", messages), ("left", messages.reversed())] {
            for message in path.dropFirst() {
                XCTAssertEqual(Desktop.taken?(key), true)
                try see(message, in: sample)
            }
        }
    }

    func testRoundVideoAndAnimationStayOutsideAlbums() throws {
        let sample = try SampleApp(self)
        let (history, _, messages) = try openPairs(sample, [photo(sample, "photo.jpg"), video(sample, id: 72, flags: .instantRoundVideo),
                                                          video(sample, id: 73, animated: true), photo(sample, "photo.png")], separate: true)
        for message in messages { XCTAssertNil(history.value("ix").fields?[String(message.stableId)]) }
    }
}
