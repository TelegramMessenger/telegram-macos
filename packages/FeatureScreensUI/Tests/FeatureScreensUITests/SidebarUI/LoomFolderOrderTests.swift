import TelegramCore
import XCTest
@testable import FeatureScreensUI

final class LoomFolderOrderTests: XCTestCase {
    func testMoveFollowsTheShownRowsWhereverAllChatsIsStored() {
        let a = folder(2), b = folder(3), all = ChatListFilter.allChats
        func move(_ filters: [ChatListFilter], _ from: Int, _ to: Int, isPremium: Bool = false) -> [ChatListFilter] {
            movingFolder(in: filters, from: from, to: to, showsAllChats: isPremium)
        }
        XCTAssertEqual(move([all, a, b], 1, 0), [all, b, a])
        XCTAssertEqual(move([a, all, b], 1, 0), [b, all, a])
        XCTAssertEqual(move([a, all, b], 0, 1), [b, all, a])
        XCTAssertEqual(move([a, b, all], 1, 0), [b, a, all])
        XCTAssertEqual(move([a, all, b], 2, 0), [a, all, b])
        XCTAssertEqual(move([a, all, b], 1, 0, isPremium: true), [all, a, b])
        XCTAssertEqual(move([a, all, b], 2, 0, isPremium: true), [b, a, all])
    }
}
