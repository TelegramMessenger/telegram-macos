@testable import ClientApp
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientAlbumTests: XCTestCase {
    func testIncomingPhotosShareARowButReplyToTheChosenPhoto() throws {
        let sample = try SampleApp(self), peer = ClientSample.user(42, "Robin Fisher").peer
        let photos = try ["photo.png", "photo.jpg"].map { name in try XCTUnwrap(ClientSampleChannels.files.first { $0.file == name }?.id) }
        for id in photos { XCTAssertNotNil(sample.account.postbox.mediaBox.completedResourcePath(LocalFileMediaResource(fileId: id))) }
        let ids = photos.indices.map { MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32($0 + 1)) }
        let keys = try XCTUnwrap(first(sample.account.postbox.transaction { transaction -> [Int] in
            transaction.updatePeersInternal([peer]) { $1 }
            let messages = photos.indices.map { index -> StoreMessage in
                let size = index == 0 ? PixelDimensions(width: 1920, height: 1200) : PixelDimensions(width: 512, height: 512)
                let image = TelegramMediaImageRepresentation(dimensions: size, resource: LocalFileMediaResource(fileId: photos[index]), progressiveSizes: [], immediateThumbnailData: nil)
                let media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: photos[index]), representations: [image], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                return StoreMessage(id: ids[index], customStableId: nil, globallyUniqueId: nil, groupingKey: 123, threadId: nil, timestamp: 1_700_000_000, flags: [.Incoming],
                                    tags: ClientSampleChannels.tags([media]), globalTags: [], localTags: [], forwardInfo: nil, authorId: peer.id, text: index == 0 ? "Lake" : "", attributes: [], media: [media])
            }
            ClientSample.keep(messages, in: peer.id, last: 2, transaction)
            return ids.compactMap { id in transaction.getMessage(id).map { Int($0.stableId) } }
        }))
        XCTAssertEqual(keys.count, 2)
        try sample.tap("settings-close")
        let chats = try XCTUnwrap(sample.app.screens["chats"])
        chats.send("open", [.string("chat-\(peer.id.toInt64())")])
        let images = photos.map { ClientMedia.prefix + "photo \(Namespaces.Media.LocalImage) \($0)" }
        try sample.settle("both album photos") { images.allSatisfy(sample.shows) }
        let history = try XCTUnwrap(sample.app.screens["history"])
        let rows = try XCTUnwrap(history.value("rows").asList)
        XCTAssertEqual(rows.compactMap { $0.fields?["k"]?.asInt }.filter(keys.contains), Array(keys.prefix(1)))
        let window = try XCTUnwrap(sample.app.window), photo = sample.app.strings.localized("Chat.List.Photo")
        let key = try XCTUnwrap(keys.first)
        let group = try XCTUnwrap(history.value("ix").fields?[String(key)]?.fields)
        XCTAssertEqual(group["al"]?.asString, sample.app.strings.formatted("PeerInfo.MediaList.Photos", [2]))
        XCTAssertEqual(group["av"]?.asString, "Lake")
        XCTAssertEqual(group["aa"]?.asList, [.string(photo + " 1"), .string(photo + " 2")])
        for (image, expected) in zip(images, [photo + ", Lake", photo]) {
            try sample.tap(image, button: 1)
            try sample.tap(sample.app.strings.localized("Message.Context.Reply1"))
            try sample.settle("reply to \(image)") { window.value("quote").fields?["text"]?.asString == expected }
        }
        XCTAssertEqual(history.emitted?("drawnRow", [.int(key), "action", 0]), true)
        try sample.tap(sample.app.strings.localized("Message.Context.Reply1"))
        try sample.settle("first photo by accessibility action") { window.value("quote").fields?["text"]?.asString == photo + ", Lake" }
    }
}
