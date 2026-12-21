import Postbox
import TelegramCore
import XCTest
@testable import TelegramContext

final class CachedAdminRankTests: XCTestCase {
    func testReadsExistingPostboxDictionaryEntriesIncludingLegacyRanks() throws {
        struct StoredKey: Hashable, Encodable {
            let k: Int64
        }
        struct StoredRank: Encodable {
            let v: Int32
            let s: String?
        }
        struct Snapshot: Encodable {
            let ranks: [StoredKey: StoredRank]
        }
        let owner = PeerId((1 << 35) | 7)
        let admin = PeerId(7)
        let snapshot = Snapshot(ranks: [
            StoredKey(k: owner.toInt64()): StoredRank(v: 2, s: "Founder"),
            StoredKey(k: admin.toInt64()): StoredRank(v: 99, s: nil)
        ])
        let entry = try XCTUnwrap(CodableEntry(snapshot))
        let decoded = try XCTUnwrap(entry.get(CachedChannelAdminRanks.self))
        XCTAssertEqual(decoded.ranks, [owner: .owner("Founder"), admin: .admin(nil)])
    }

    func testDuplicateKeysUseTheLastRankAndMissingValuesAreRejected() throws {
        let duplicate = Data(#"{"ranks":[{"k":5},{"v":0},{"k":5},{"v":3,"s":"Helper"}]}"#.utf8)
        let decoded = try JSONDecoder().decode(CachedChannelAdminRanks.self, from: duplicate)
        XCTAssertEqual(decoded.ranks, [PeerId(5): .member("Helper")])
        let missing = Data(#"{"ranks":[{"k":5}]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(CachedChannelAdminRanks.self, from: missing))
    }

    func testStoredRanksPreserveNamespaceHighBitsAndOptionalTitles() throws {
        let ranks: [PeerId: CachedChannelAdminRank] = [
            PeerId(5): .owner(nil),
            PeerId((1 << 32) | 5): .admin(nil),
            PeerId((2 << 32) | 5): .member(""),
            PeerId((1 << 35) | 5): .owner("Équipe 🎨"),
            PeerId(6): .admin("Editor"),
            PeerId(7): .member(nil)
        ]
        for snapshot in [[:], [PeerId(1): .owner(nil)], ranks] {
            let entry = try XCTUnwrap(CodableEntry(CachedChannelAdminRanks(ranks: snapshot)))
            let decoded = try XCTUnwrap(entry.get(CachedChannelAdminRanks.self))
            XCTAssertEqual(decoded.ranks, snapshot)
        }
    }

    func testRepeatedReadsReleaseEachDecodedSnapshot() throws {
        let ranks = Dictionary(uniqueKeysWithValues: (1...64).map { (PeerId(Int64($0)), CachedChannelAdminRank.member("Title \($0)")) })
        let entry = try XCTUnwrap(CodableEntry(CachedChannelAdminRanks(ranks: ranks)))
        for _ in 0..<64 {
            weak var previous: CachedChannelAdminRanks?
            try autoreleasepool {
                let snapshot = try XCTUnwrap(entry.get(CachedChannelAdminRanks.self))
                previous = snapshot
                XCTAssertEqual(snapshot.ranks, ranks)
            }
            XCTAssertNil(previous)
        }
    }
}
