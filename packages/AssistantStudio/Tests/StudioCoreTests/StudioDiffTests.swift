@testable import StudioCore
import XCTest

final class StudioDiffTests: XCTestCase {
    private var seed: UInt64 = 7

    private func random(_ count: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int(seed >> 33) % count
    }

    private func commonLines(_ old: [String], _ new: [String]) -> Int {
        var row = [Int](repeating: 0, count: new.count + 1)
        for line in old {
            var before = 0
            for (j, other) in new.enumerated() {
                let above = row[j + 1]
                row[j + 1] = line == other ? before + 1 : max(above, row[j])
                before = above
            }
        }
        return row[new.count]
    }

    func testLinesKeepTheirEndings() {
        XCTAssertEqual(StudioDiff.lines(""), [])
        XCTAssertEqual(StudioDiff.lines("a"), ["a"])
        XCTAssertEqual(StudioDiff.lines("a\n\nb\r\nc\rd\n"), ["a\n", "\n", "b\r\n", "c\rd\n"])
        XCTAssertEqual(StudioDiff.lines("👨‍👩‍👧\né\u{2028}ы\n\u{301}"), ["👨‍👩‍👧\n", "é\u{2028}ы\n", "\u{301}"])
        XCTAssertEqual(StudioDiff.lines(NSString(string: "ы\r\nя\n") as String), ["ы\r\n", "я\n"])
    }

    func testHunksRebuildTheNewTextAndKeepTheMostLines() {
        for round in 0 ..< 300 {
            let kinds = 1 + random(12)
            func lines(_ count: Int) -> [String] { (0 ..< random(count) + 1).map { _ in "line \(random(kinds))\n" } }
            let old = ["first\n"] + lines(40) + ["last\n"], new = ["other\n"] + lines(40) + ["end\n"]
            let hunks = StudioDiff.hunks(old.joined(), new.joined())
            var built: [String] = [], at = 0, removed = 0
            for hunk in hunks {
                XCTAssertGreaterThanOrEqual(hunk.oldStart, at, "round \(round)")
                built += old[at ..< hunk.oldStart] + hunk.newLines
                at = hunk.oldStart + hunk.oldCount
                removed += hunk.oldCount
            }
            XCTAssertEqual(built + old[at...], new, "round \(round)")
            XCTAssertEqual(old.count - removed, commonLines(old, new), "round \(round)")
        }
    }

    func testAnAddedLineComesBeforeARemovedLine() {
        XCTAssertEqual(StudioDiff.hunks("a\nb\n", "b\na\n"), [StudioHunk(oldStart: 0, oldCount: 0, newLines: ["b\n"]), StudioHunk(oldStart: 1, oldCount: 1, newLines: [])])
        XCTAssertEqual(StudioDiff.hunks("x\nsame\ny\n", "z\nsame\nw\n"), [StudioHunk(oldStart: 0, oldCount: 1, newLines: ["z\n"]), StudioHunk(oldStart: 2, oldCount: 1, newLines: ["w\n"])])
    }

    func testAVeryLargeRewriteIsOneHunk() {
        let old = (0 ..< 2001).map { "old \($0)\n" }, new = (0 ..< 2000).map { "new \($0)\n" }
        XCTAssertEqual(StudioDiff.hunks(old.joined(), new.joined()), [StudioHunk(oldStart: 0, oldCount: 2001, newLines: new)])
    }
}
