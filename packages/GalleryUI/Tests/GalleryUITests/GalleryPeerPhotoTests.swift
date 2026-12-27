import ChatModeTypes
import Postbox
import TelegramCore
import XCTest
@testable import GalleryUI

final class GalleryPeerPhotoTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))

    private func entries(_ media: [Media]) -> (entries: [GalleryEntry], selected: Int, publicPhoto: TelegramMediaImage?) {
        let peer = TelegramUser(id: peerId, accessHash: nil, firstName: "Owner", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: [], media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return buildPeerPhotoGalleryEntries(photos: [3, 2, 1].enumerated().map { index, id in
            TelegramPeerPhoto(image: image(Int64(id)), reference: nil, date: Int32(id * 10), index: index, totalCount: 3, messageId: nil)
        }, peer: peer, cachedData: nil, peerId: peerId, firstStableId: ChatHistoryEntryId.message(message), isLoading: false)
    }

    private func assertGallery(_ media: [Media], opensAt index: Int, photo id: Int64, messageId: UInt32?, date: TimeInterval, line: UInt = #line) {
        let result = entries(media)
        XCTAssertEqual(result.selected, index, line: line)
        XCTAssertEqual(result.entries.count, 3, line: line)
        guard case let .photo(_, _, photo, _, _, message, shown, caption, _) = result.entries[index] else { return XCTFail(line: line) }
        XCTAssertEqual(photo.imageId, image(id).imageId, line: line)
        XCTAssertEqual(message?.stableId, messageId, line: line)
        XCTAssertEqual(shown, date, line: line)
        XCTAssertNil(caption, line: line)
    }

    func testBatchInsertionKeepsTheFirstLiveThenRemovedThenIncomingPhotoForEachId() {
        guard case let .photo(_, _, _, _, peer, _, _, _, _) = entries([]).entries.first else { return XCTFail() }
        func photo(_ key: Int, _ version: Int64) -> GalleryEntry {
            .photo(index: key, stableId: key, photo: image(version), reference: nil, peer: peer, message: nil, date: 0, caption: nil, publicPhoto: nil)
        }
        func versions(_ items: [GalleryEntry]) -> [Int64] {
            items.compactMap {
                guard case let .photo(_, _, image, _, _, _, _, _, _) = $0 else { return nil }
                return image.imageId.id
            }
        }
        var items = [photo(1, 10), photo(1, 11)]
        let removed = [photo(1, 12), photo(2, 20), photo(2, 21)]
        let additions = [(0, photo(1, 13)), (1, photo(2, 22)), (7, photo(3, 30)), (3, photo(3, 31))]
        var registered: [GalleryEntry] = []
        GalleryPages.insertItems(additions, into: &items, removed: removed, id: \.stableId) { registered.append($0) }
        XCTAssertEqual(versions(registered), [10, 20, 30, 30])
        XCTAssertEqual(versions(items), [10, 20, 10, 30, 11, 30])

        items.removeAll()
        registered.removeAll()
        let album = (0 ..< 6000).map { ($0, photo($0, Int64($0))) }
        GalleryPages.insertItems(album, into: &items, removed: [], id: \.stableId) { registered.append($0) }
        XCTAssertEqual(versions(items), Array(Int64(0) ..< 6000))
        XCTAssertEqual(versions(registered), versions(items))
    }

    func testProfileGalleryWithoutAPhotoActionStartsAtTheCurrentPhoto() {
        XCTAssertEqual(entries([]).selected, 0)
        assertGallery([image(2)], opensAt: 0, photo: 3, messageId: nil, date: 30)
    }

    func testDeletingTheLastProfilePhotoKeepsTheNewLastThumbnailSelected() {
        var photos = entries([]).entries
        let deleted = photos.count - 1
        photos.removeLast()
        let thumbs = GalleryThumbnails()
        func selection(_ index: Int) -> (index: Int, range: Range<Int>) {
            thumbs.thumbnailSelection(count: photos.count, requested: index) { photos[$0] }
        }
        XCTAssertEqual(selection(deleted).index, 1)
        XCTAssertEqual(selection(deleted).range, 0 ..< 2)
        XCTAssertEqual(selection(0).index, 0)
        XCTAssertEqual(selection(-1).index, -1)
        XCTAssertEqual(selection(3).index, 3)
        photos.removeAll()
        XCTAssertEqual(selection(0).range, 0 ..< 0)
    }

    func testProfileGalleryPreservesTheMatchingPhotoUpdateAndItsDate() {
        assertGallery([TelegramMediaAction(action: .photoUpdated(image: image(2)))], opensAt: 1, photo: 2, messageId: 1, date: 20)
    }
}
