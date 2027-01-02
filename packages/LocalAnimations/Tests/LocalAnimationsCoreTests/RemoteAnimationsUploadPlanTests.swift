import XCTest
@testable import LocalAnimationsCore

private final class FakeChannel {
    struct Item {
        let id: Int32
        let fileName: String?
        let caption: String
        let data: Data
    }

    var items: [Item] = []
    var hidden: [(scansLeft: Int, item: Item)] = []
    var nextId: Int32 = 1
    var sends: [String] = []
    var downloads = 0

    @discardableResult
    func post(fileName: String?, caption: String = "", data: Data, visibleAfterScans: Int = 0) -> Int32 {
        let item = Item(id: self.nextId, fileName: fileName, caption: caption, data: data)
        self.nextId += 1
        if visibleAfterScans == 0 {
            self.items.append(item)
        } else {
            self.hidden.append((visibleAfterScans, item))
        }
        return item.id
    }

    func postText() {
        self.items.append(Item(id: self.nextId, fileName: nil, caption: "hello", data: Data()))
        self.nextId += 1
    }

    func scan(_ from: Int32) -> RemoteAnimationsHistoryWindow? {
        self.hidden = self.hidden.compactMap { entry in
            if entry.scansLeft <= 1 {
                self.items.append(entry.item)
                return nil
            }
            return (entry.scansLeft - 1, entry.item)
        }
        let window = self.items.filter { $0.id > from && $0.id <= from + 100 }
        let documents = window.filter { !$0.data.isEmpty }.map { item in
            RemoteAnimationsPostedDocument(messageId: item.id, fileName: item.fileName, caption: item.caption, size: Int64(item.data.count), data: { [weak self] in
                self?.downloads += 1
                return item.data
            })
        }
        return RemoteAnimationsHistoryWindow(messageIds: window.map { $0.id }, documents: documents)
    }
}

final class RemoteAnimationsUploadPlanTests: XCTestCase {
    private let a = Data("animation a".utf8)
    private let b = Data("animation b".utf8)
    private let c = Data("animation c".utf8)

    private func plan(_ channel: FakeChannel, _ files: [(String, Data)], send: @escaping (String, Data) -> RemoteAnimationsSendResult) -> RemoteAnimationsUploadPlan {
        return RemoteAnimationsUploadPlan(files: files.map { (name: $0.0, bytes: $0.1) }, confirmAttempts: 3, confirmInterval: 0, postDelay: 0, send: send, scan: { channel.scan($0) }, sleep: { _ in }, log: { _ in })
    }

    private func normalSend(_ channel: FakeChannel) -> (String, Data) -> RemoteAnimationsSendResult {
        return { name, data in
            channel.sends.append(name)
            channel.post(fileName: name + RemoteAnimationsUploadPlan.postedSuffix, caption: name + ".tgs", data: data)
            return .left
        }
    }

    func testSendWithoutAnyLocalMappingIsConfirmedFromHistory() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b)], send: normalSend(channel)).run())
        XCTAssertEqual(outcome.posted, ["a": 1, "b": 2])
        XCTAssertEqual(channel.sends, ["a", "b"])
        XCTAssertFalse(outcome.stoppedEarly)
    }

    func testSlowConfirmationNeverPostsTwice() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b)], send: { name, data in
            channel.sends.append(name)
            channel.post(fileName: name + ".tgs.gz", data: data, visibleAfterScans: name == "a" ? 2 : 0)
            return .timedOut
        }).run())
        XCTAssertEqual(channel.sends, ["a", "b"])
        XCTAssertEqual(outcome.posted, ["a": 1, "b": 2])
        XCTAssertEqual(outcome.postsMade, 2)
    }

    func testPostThatComesBackAsAStickerIsRecognisedByItsBytes() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a)], send: { name, data in
            channel.sends.append(name)
            channel.post(fileName: "AnimatedSticker.tgs", data: data)
            return .left
        }).run())
        XCTAssertEqual(outcome.posted, ["a": 1])
        XCTAssertEqual(outcome.unconfirmed, [])
    }

    func testPostWithoutFileNameIsRecognisedBySizeAndBytes() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b)], send: { name, data in
            channel.sends.append(name)
            channel.post(fileName: nil, data: data)
            return .left
        }).run())
        XCTAssertEqual(outcome.posted, ["a": 1, "b": 2])
    }

    func testRunStopsAfterTheFirstUnconfirmedPost() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b), ("c", c)], send: { name, _ in
            channel.sends.append(name)
            return .timedOut
        }).run())
        XCTAssertEqual(channel.sends, ["a"])
        XCTAssertTrue(outcome.stoppedEarly)
        XCTAssertEqual(outcome.unconfirmed, ["a", "b", "c"])
    }

    func testAlteredPostStopsTheRunAndIsReported() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b)], send: { name, _ in
            channel.sends.append(name)
            channel.post(fileName: name + ".tgs.gz", data: Data("altered".utf8))
            return .left
        }).run())
        XCTAssertEqual(channel.sends, ["a"])
        XCTAssertEqual(outcome.mismatched, ["a"])
        XCTAssertTrue(outcome.stoppedEarly)
    }

    func testServerRegzippedBytesAreNotAcceptedAndStopTheRun() throws {
        let channel = FakeChannel()
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b)], send: { name, data in
            channel.sends.append(name)
            var regzipped = data
            regzipped[regzipped.count - 1] ^= 0xff
            channel.post(fileName: "AnimatedSticker.tgs", data: regzipped)
            return .left
        }).run())
        XCTAssertEqual(channel.sends, ["a"])
        XCTAssertEqual(outcome.posted, [:])
        XCTAssertTrue(outcome.stoppedEarly)
    }

    func testEarlierPostsAreReusedWhateverTheirNameAndDuplicatesAreHarmless() throws {
        let channel = FakeChannel()
        channel.postText()
        channel.postText()
        channel.postText()
        channel.post(fileName: "AnimatedSticker.tgs", data: a)
        channel.post(fileName: "AnimatedSticker.tgs", data: a)
        channel.post(fileName: "b.tgs", data: b)
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b), ("c", c)], send: normalSend(channel)).run())
        XCTAssertEqual(channel.sends, ["c"])
        XCTAssertEqual(outcome.posted, ["a": 4, "b": 6, "c": 7])
    }

    func testDeletedEarlierPostsArePostedAgain() throws {
        let channel = FakeChannel()
        channel.postText()
        channel.nextId = 7
        let outcome = try XCTUnwrap(plan(channel, [("a", a)], send: normalSend(channel)).run())
        XCTAssertEqual(channel.sends, ["a"])
        XCTAssertEqual(outcome.posted, ["a": 7])
    }

    func testHistoryBeyondAnEmptyWindowIsStillRead() throws {
        let channel = FakeChannel()
        channel.postText()
        channel.nextId = 150
        channel.post(fileName: nil, data: a)
        let outcome = try XCTUnwrap(plan(channel, [("a", a)], send: normalSend(channel)).run())
        XCTAssertEqual(channel.sends, [])
        XCTAssertEqual(outcome.posted, ["a": 150])
    }

    func testPostsAreCappedAtTheMissingCount() throws {
        let channel = FakeChannel()
        var sends = 0
        let outcome = try XCTUnwrap(plan(channel, [("a", a), ("b", b)], send: { _, _ in
            sends += 1
            return .failed
        }).run())
        XCTAssertEqual(sends, 1)
        XCTAssertEqual(outcome.postsMade, 1)
    }

    func testOnlyMatchingSizesAreDownloaded() throws {
        let channel = FakeChannel()
        channel.post(fileName: "photo.jpg", data: Data(repeating: 1, count: 500))
        _ = try XCTUnwrap(plan(channel, [("a", a)], send: normalSend(channel)).run())
        XCTAssertEqual(channel.downloads, 1)
    }
}
