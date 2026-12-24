@testable import LoomPluginsCore
import XCTest

final class PluginSourceDiffTests: XCTestCase {
    private var seed: UInt64 = 11

    private func random(_ count: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int(seed >> 33) % count
    }

    private func reference(_ old: [String], _ new: [String]) -> [LoomPluginSourceDiff.Edit] {
        var table = [[Int]](repeating: [Int](repeating: 0, count: new.count + 1), count: old.count + 1)
        for i in old.indices.reversed() {
            for j in new.indices.reversed() {
                table[i][j] = old[i] == new[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var edits: [LoomPluginSourceDiff.Edit] = [], i = 0, j = 0
        while i < old.count || j < new.count {
            if i < old.count, j < new.count, old[i] == new[j] {
                edits.append(.same(old[i]))
                (i, j) = (i + 1, j + 1)
            } else if j == new.count || i < old.count && table[i + 1][j] >= table[i][j + 1] {
                edits.append(.removed(old[i]))
                i += 1
            } else {
                edits.append(.added(new[j]))
                j += 1
            }
        }
        return edits
    }

    func testEditsFollowTheLongestCommonLines() {
        for round in 0 ..< 300 {
            let kinds = 1 + random(12)
            let old = ["first"] + (0 ..< random(40)).map { _ in "line \(random(kinds))" } + ["last"]
            let new = ["other"] + (0 ..< random(40)).map { _ in "line \(random(kinds))" } + ["end"]
            XCTAssertEqual(LoomPluginSourceDiff.edits(old, new), reference(old, new), "round \(round)")
        }
    }

    func testARemovedLineComesBeforeAnAddedLine() {
        XCTAssertEqual(LoomPluginSourceDiff.edits(["a", "b"], ["b", "a"]), [.removed("a"), .same("b"), .added("a")])
        XCTAssertEqual(LoomPluginSourceDiff.edits(["a"], ["b"]), [.removed("a"), .added("b")])
        XCTAssertEqual(LoomPluginSourceDiff.edits([], ["b"]), [.added("b")])
        XCTAssertEqual(LoomPluginSourceDiff.edits(["a"], []), [.removed("a")])
    }

    func testALineWithTheSameLettersInAnotherFormIsTheSame() {
        let old = ["x", "caf\u{e9}", "y"], new = ["z", "cafe\u{301}", "w"]
        XCTAssertEqual(LoomPluginSourceDiff.edits(old, new), [.removed("x"), .added("z"), .same("caf\u{e9}"), .removed("y"), .added("w")])
    }

    func testDistantChangesGiveSeparateHunks() {
        let old = (1 ... 30).map { "line \($0)" }
        var new = old
        new[4] = "changed 5"
        new.remove(at: 24)
        let hunks = LoomPluginSourceDiff.hunks(old, new)
        XCTAssertEqual(hunks.filter { $0.hasPrefix("@@") }, ["@@ -2,7 +2,7 @@", "@@ -22,7 +22,6 @@"])
        XCTAssertEqual(hunks.filter { !$0.hasPrefix(" ") && !$0.hasPrefix("@@") }, ["-line 5", "+changed 5", "-line 25"])
        XCTAssertEqual(LoomPluginSourceDiff.hunks(old, old), [])
    }

    func testAVeryLargeRewriteIsReplacedAsAWhole() {
        let old = (0 ..< 1001).map { "old \($0)" }, new = (0 ..< 1000).map { "new \($0)" }
        XCTAssertEqual(LoomPluginSourceDiff.edits(old, new), old.map { .removed($0) } + new.map { .added($0) })
    }
}
