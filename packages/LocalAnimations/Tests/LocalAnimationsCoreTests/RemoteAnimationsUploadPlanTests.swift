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
            RemoteAnimationsPostedDocument(messageId: item.id, fileName: item.fileName, caption: item.caption, size: Int64(item.data.count), data: { item.data })
        }
        return RemoteAnimationsHistoryWindow(messageIds: window.map { $0.id }, documents: documents)
    }
}

final class RemoteAnimationsUploadPlanTests: XCTestCase {
    private let a = Data("animation a".utf8)
    private let b = Data("animation b".utf8)

    private func plan(_ channel: FakeChannel, _ files: [(String, Data)], send: @escaping (String, Data) -> RemoteAnimationsSendResult) -> RemoteAnimationsUploadPlan {
        return RemoteAnimationsUploadPlan(files: files.map { (name: $0.0, bytes: $0.1) }, confirmAttempts: 3, confirmInterval: 0, postDelay: 0, send: send, scan: { channel.scan($0) }, sleep: { _ in }, log: { _ in })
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
}
