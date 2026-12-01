import HarnessCore
import XCTest
@testable import AgentHarnessApp

final class MemoryPageTests: XCTestCase {
    private func memories(_ kinds: [String]) throws -> [MemoryItem] {
        let rows = kinds.enumerated().map { index, kind in
            "{\"id\":\(index + 1),\"text\":\"memory \(index + 1)\",\"kind\":\"\(kind)\",\"source\":\"chat\",\"created\":0,\"updated\":0,\"uses\":0}"
        }
        return try JSONDecoder().decode([MemoryItem].self, from: Data("[\(rows.joined(separator: ","))]".utf8))
    }

    func testShowAllOnlyAddsRowsBelowTheOnesAlreadyShown() throws {
        let kinds = ["fact", "preference", "profile", "project", "fact", "preference", "person", "routine", "project", "fact", "preference", "profile", "preference", "project", "fact", "person", "routine", "preference", "profile", "project", "fact", "preference"]
        let all = try memories(kinds)
        let everything = MemorySettingsPage.groups(all, limit: nil)
        let full = everything.flatMap { $0.items.map(\.id) }
        XCTAssertEqual(full.count, all.count)
        XCTAssertEqual(Set(full).count, all.count)
        for limit in 0 ... all.count + 2 {
            let short = MemorySettingsPage.groups(all, limit: limit)
            let shown = short.flatMap { $0.items.map(\.id) }
            XCTAssertEqual(shown, Array(full.prefix(limit)), "limit \(limit)")
            XCTAssertEqual(short.map(\.kind), Array(everything.map(\.kind).prefix(short.count)), "limit \(limit)")
            for group in short {
                XCTAssertEqual(group.total, everything.first { $0.kind == group.kind }?.total, "limit \(limit)")
                XCTAssertFalse(group.items.isEmpty)
            }
        }
    }

    func testGroupsFollowTheKindOrderAndKeepEachKindInItsSavedOrder() throws {
        let all = try memories(["fact", "profile", "fact", "person", "profile"])
        let groups = MemorySettingsPage.groups(all, limit: nil)
        XCTAssertEqual(groups.map(\.kind), [.profile, .person, .fact])
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [[2, 5], [4], [1, 3]])
        XCTAssertEqual(groups.map(\.total), [2, 1, 2])
        XCTAssertTrue(MemorySettingsPage.groups([], limit: 8).isEmpty)
    }
}
