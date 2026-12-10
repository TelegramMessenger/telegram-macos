import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import EntertainmentUI

final class EmojiesFileResolverTests: XCTestCase {
    func testRepeatedHitsKeepRecencyBoundedAndEvictTheLeastRecentFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let collectionId = ItemCollectionId(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 71)
        let items = (0 ..< 3).map { index -> StickerPackItem in
            let id = Int64(index + 1)
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [], alternativeRepresentations: [])
            return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: id), file: file, indexKeys: [])
        }
        initializeAccountManagement()
        let key = try XCTUnwrap(ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32)))
        let salt = try XCTUnwrap(ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16)))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: key, salt: salt)
        let prepared = expectation(description: "stored sticker files")
        var storedPostbox: Postbox?
        let setup = (openPostbox(basePath: root.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<Postbox, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction in
                    transaction.replaceItemCollectionItems(collectionId: collectionId, items: items)
                    return postbox
                }
            } |> take(1) |> deliverOnMainQueue).start(next: { postbox in
                storedPostbox = postbox
                prepared.fulfill()
            })
        wait(for: [prepared], timeout: 15)
        setup.dispose()
        let postbox = try XCTUnwrap(storedPostbox)
        var resolver: EmojiesFileResolver? = EmojiesFileResolver(postbox: postbox, limit: 2)
        weak var observed = resolver
        let light = items.map { EmojiesItem(light: $0, collectionId: collectionId) }

        func resolve(_ index: Int) {
            let filled = expectation(description: "resolved a stored file")
            let disposable = resolver?.resolve(light[index]) { file in
                XCTAssertEqual(file.fileId, light[index].fileId)
                filled.fulfill()
            }
            wait(for: [filled], timeout: 5)
            disposable?.dispose()
        }
        resolve(0)
        resolve(1)
        var before = malloc_statistics_t()
        var after = malloc_statistics_t()
        malloc_zone_statistics(nil, &before)
        var last: TelegramMediaFile?
        for index in 0 ..< 131072 {
            last = resolver?.file(for: light[index % 2])
        }
        malloc_zone_statistics(nil, &after)
        XCTAssertLessThan(Int(after.size_in_use) - Int(before.size_in_use), 512 * 1024)
        XCTAssertEqual(last?.fileId, light[1].fileId)
        resolve(2)
        XCTAssertNil(resolver?.file(for: light[0]))
        XCTAssertNotNil(resolver?.file(for: light[1]))
        XCTAssertEqual(resolver?.cachedCount, 2)
        last = nil
        resolver?.reset()
        XCTAssertNil(resolver?.file(for: light[1]))
        XCTAssertEqual(resolver?.cachedCount, 0)
        resolver = nil
        XCTAssertNil(observed)
    }
}
