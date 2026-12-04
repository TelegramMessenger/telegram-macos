import XCTest
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import EntertainmentUI

final class InstalledStickerWindowTests: XCTestCase {
    func testPendingActionSurvivesEvictionAndReverseUsesTheWarmPage() {
        let firstReply = Promise<[Int64: TelegramMediaFile]>()
        var requested: [Int64] = []
        let window = InstalledStickerWindow { page in
            let id = page.center.itemIndex.id
            requested.append(id)
            return id == 1 ? firstReply.get() : .single([:])
        }
        let pack = ItemCollectionId(namespace: 0, id: 123)
        let pages = (1 ... 7).map { id in
            InstalledStickerPage(center: .init(collectionIndex: 0, collectionId: pack, itemIndex: .init(index: Int32(id), id: Int64(id))), items: [], warm: false)
        }
        let pinned = window.source(pages[0], id: 1)
        for page in pages.dropFirst() { window.prefetch(page) }
        window.prefetch(pages[1])
        XCTAssertEqual(requested, [1, 2, 3, 4, 5, 6, 7])
        let file = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [], alternativeRepresentations: [])
        let resolved = expectation(description: "original action receives its sticker")
        let disposable = pinned.resolve { result in
            XCTAssertTrue(result === file)
            resolved.fulfill()
        }
        firstReply.set(.single([1: file]))
        wait(for: [resolved], timeout: 1)
        disposable?.dispose()
        window.prefetch(pages[0])
        XCTAssertEqual(requested.last, 1)
        window.reset()
        window.prefetch(pages[1])
        XCTAssertEqual(requested, [1, 2, 3, 4, 5, 6, 7, 1, 2])
    }
}
