@testable import HTMLBubblePolicy
import XCTest

final class HTMLWidgetValuesTests: XCTestCase {
    private var values = HTMLWidgetValues()

    private func key(_ peerId: Int64 = 1, namespace: Int32 = 0, id: Int32 = 1, account: Int64 = 100, isProfile: Bool = false, base: String = "/a") -> HTMLWidgetKey {
        HTMLWidgetKey(basePath: base, accountPeerId: account, message: HTMLWidgetMessage(peerId: peerId, namespace: namespace, id: id), isProfile: isProfile)
    }

    private func local(_ key: HTMLWidgetKey) -> [String: String] {
        values.local(key) { ["file": $0] }
    }

    private func pending() -> [HTMLWidgetKey: [String: String]] {
        Dictionary(uniqueKeysWithValues: values.takePending().map { ($0.key, $0.values) })
    }

    func testAFileIsReadOnce() {
        var reads: [String] = []
        for _ in 0 ..< 2 {
            XCTAssertEqual(values.local(key()) { reads.append($0); return [:] }, [:])
        }
        XCTAssertEqual(reads, ["/a/widget-storage/1_0_1.json"])
        XCTAssertEqual(local(key(isProfile: true)), ["file": "/a/widget-storage/1_profile.json"])
        XCTAssertTrue(pending().isEmpty)
    }

    func testEveryWidgetHasItsOwnValues() {
        let keys = [key(), key(2), key(namespace: 1), key(id: 2), key(account: 101), key(isProfile: true), key(base: "/b")]
        for (index, key) in keys.enumerated() {
            _ = values.setLocal(["local": "\(index)"], for: key)
            values.setSession(["session": "\(index)"], for: key)
        }
        for (index, key) in keys.enumerated() {
            XCTAssertEqual(local(key), ["local": "\(index)"])
            XCTAssertEqual(values.session(key), ["session": "\(index)"])
        }
        XCTAssertEqual(pending().count, keys.count)
    }

    func testChangesWithinASecondAreWrittenTogether() {
        XCTAssertEqual(HTMLWidgetValues.writeDelay, 1)
        XCTAssertTrue(values.setLocal(["a": "1"], for: key()))
        XCTAssertFalse(values.setLocal(["a": "2"], for: key()))
        XCTAssertFalse(values.setLocal(["b": "1"], for: key(2)))
        XCTAssertEqual(pending(), [key(): ["a": "2"], key(2): ["b": "1"]])
        XCTAssertTrue(pending().isEmpty)
        XCTAssertEqual(local(key()), ["a": "2"])
        XCTAssertTrue(values.setLocal([:], for: key()))
        XCTAssertEqual(pending(), [key(): [:]])
    }

    func testAWidgetThatClosesIsWrittenAtOnceAndLeavesTheOthersWaiting() {
        _ = values.setLocal(["a": "1"], for: key())
        _ = values.setLocal(["b": "1"], for: key(2))
        XCTAssertEqual(values.takePending(key()), ["a": "1"])
        XCTAssertNil(values.takePending(key()))
        XCTAssertFalse(values.setLocal(["a": "2"], for: key()))
        XCTAssertEqual(pending(), [key(): ["a": "2"], key(2): ["b": "1"]])
    }

    func testValuesOfASessionAreNeverWritten() {
        XCTAssertEqual(values.session(key()), [:])
        values.setSession(["a": "1"], for: key())
        XCTAssertEqual(values.session(key()), ["a": "1"])
        XCTAssertNil(values.takePending(key()))
        XCTAssertTrue(pending().isEmpty)
        XCTAssertTrue(values.setLocal([:], for: key()))
    }

    func testClearedWidgetsAreForgottenAndNotWrittenLater() {
        let keys = [key(), key(id: 2), key(isProfile: true), key(2), key(base: "/b")]
        let removals: [(HTMLWidgetRemoval, Set<HTMLWidgetKey>)] = [
            (.all, Set(keys.prefix(4))), (.peer(1), Set(keys.prefix(3))), (.peer(3), []), (.messages([]), []),
            (.messages([key().message, key(3).message]), [keys[0], keys[2]]),
        ]
        for (removal, forgotten) in removals {
            values = HTMLWidgetValues()
            for key in keys {
                _ = values.setLocal(["a": "1"], for: key)
                values.setSession(["a": "1"], for: key)
            }
            values.forget(removal, basePath: "/a")
            for key in keys {
                XCTAssertEqual(local(key), forgotten.contains(key) ? ["file": key.path] : ["a": "1"])
                XCTAssertEqual(values.session(key), forgotten.contains(key) ? [:] : ["a": "1"])
            }
            XCTAssertEqual(Set(pending().keys), Set(keys).subtracting(forgotten))
        }
    }

    func testDeletedMessagesAreLookedForOnceAMinute() {
        var pruning = HTMLWidgetPruning()
        XCTAssertTrue(pruning.start(basePath: "/a", now: 1000))
        XCTAssertFalse(pruning.start(basePath: "/a", now: 1000))
        XCTAssertTrue(pruning.start(basePath: "/b", now: 1030))
        XCTAssertFalse(pruning.start(basePath: "/a", now: 1059.9))
        XCTAssertFalse(pruning.start(basePath: "/a", now: 900))
        XCTAssertTrue(pruning.start(basePath: "/a", now: 1060))
        XCTAssertFalse(pruning.start(basePath: "/a", now: 1119))
        XCTAssertFalse(pruning.start(basePath: "/b", now: 1089))
        XCTAssertTrue(pruning.start(basePath: "/b", now: 1200))
    }
}
