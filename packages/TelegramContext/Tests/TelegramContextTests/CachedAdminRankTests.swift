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
        let owner = EnginePeer.Id((1 << 35) | 7)
        let admin = EnginePeer.Id(7)
        let snapshot = Snapshot(ranks: [
            StoredKey(k: owner.toInt64()): StoredRank(v: 2, s: "Founder"),
            StoredKey(k: admin.toInt64()): StoredRank(v: 99, s: nil)
        ])
        let entry = try XCTUnwrap(EngineCodableEntry(snapshot))
        let decoded = try XCTUnwrap(entry.get(CachedChannelAdminRanks.self))
        XCTAssertEqual(decoded.ranks, [owner: .owner("Founder"), admin: .admin(nil)])
    }

    func testDuplicateKeysUseTheLastRankAndMissingValuesAreRejected() throws {
        let duplicate = Data(#"{"ranks":[{"k":5},{"v":0},{"k":5},{"v":3,"s":"Helper"}]}"#.utf8)
        let decoded = try JSONDecoder().decode(CachedChannelAdminRanks.self, from: duplicate)
        XCTAssertEqual(decoded.ranks, [EnginePeer.Id(5): .member("Helper")])
        let missing = Data(#"{"ranks":[{"k":5}]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(CachedChannelAdminRanks.self, from: missing))
    }

    func testStoredRanksPreserveNamespaceHighBitsAndOptionalTitles() throws {
        let ranks: [EnginePeer.Id: CachedChannelAdminRank] = [
            EnginePeer.Id(5): .owner(nil),
            EnginePeer.Id((1 << 32) | 5): .admin(nil),
            EnginePeer.Id((2 << 32) | 5): .member(""),
            EnginePeer.Id((1 << 35) | 5): .owner("Équipe 🎨"),
            EnginePeer.Id(6): .admin("Editor"),
            EnginePeer.Id(7): .member(nil)
        ]
        for snapshot in [[:], [EnginePeer.Id(1): .owner(nil)], ranks] {
            let entry = try XCTUnwrap(EngineCodableEntry(CachedChannelAdminRanks(ranks: snapshot)))
            let decoded = try XCTUnwrap(entry.get(CachedChannelAdminRanks.self))
            XCTAssertEqual(decoded.ranks, snapshot)
        }
    }

    func testRepeatedReadsReleaseEachDecodedSnapshot() throws {
        let ranks = Dictionary(uniqueKeysWithValues: (1...64).map { (EnginePeer.Id(Int64($0)), CachedChannelAdminRank.member("Title \($0)")) })
        let entry = try XCTUnwrap(EngineCodableEntry(CachedChannelAdminRanks(ranks: ranks)))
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
