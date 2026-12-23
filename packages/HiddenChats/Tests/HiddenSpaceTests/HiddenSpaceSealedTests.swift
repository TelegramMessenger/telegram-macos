import XCTest
@testable import HiddenSpace

final class HiddenSpaceSealedTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("HiddenSpaceSealedTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.root)
    }

    private func makeStore() throws -> HiddenSpaceStore {
        let store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try store.prepare()
        return store
    }

    func testSealedDataRoundTripsOnlyWithTheSameSlotAndLabel() throws {
        let store = try makeStore()
        let first = try store.create(phrase: "first hidden space", avoiding: []).slot
        let second = try store.create(phrase: "second hidden space", avoiding: []).slot
        let payload = Data("peer ids".utf8)

        let sealed = try first.seal(payload, label: "chats")
        XCTAssertEqual(first.openBytes(sealed, label: "chats").map { Data($0) }, payload)
        XCTAssertNil(first.openBytes(sealed, label: "other"))
        XCTAssertNil(second.openBytes(sealed, label: "chats"))
        XCTAssertNil(sealed.range(of: payload))
        XCTAssertNotEqual(try first.seal(payload, label: "chats"), sealed)

        for offset in [0, 17, sealed.count - 1] {
            var tampered = sealed
            tampered[offset] ^= 0x01
            XCTAssertNil(first.openBytes(tampered, label: "chats"), "byte \(offset)")
        }
        XCTAssertEqual(first.openBytes(try first.seal(Data(), label: "chats"), label: "chats").map { Data($0) }, Data())
        XCTAssertNil(first.openBytes(Data(count: 10), label: "chats"))
    }

    func testSealedFilesSurviveReopeningAndChangingThePhrase() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "old hidden phrase", avoiding: []).slot
        try slot.writePaddedSealedFile(Data([1, 2, 3]), name: "chats", label: "chats")
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: slot.directory.appendingPathComponent("chats").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        #endif

        let reopened = try XCTUnwrap(store.unlock(phrase: "old hidden phrase"))
        XCTAssertEqual(reopened.readPaddedSealedFile(name: "chats", label: "chats"), Data([1, 2, 3]))

        let changed = try store.changePhrase(of: reopened, to: "new hidden phrase")
        XCTAssertEqual(changed.readPaddedSealedFile(name: "chats", label: "chats"), Data([1, 2, 3]))
        XCTAssertNil(changed.readPaddedSealedFile(name: "missing", label: "chats"))

        try store.remove(changed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: slot.directory.appendingPathComponent("chats").path))
    }
}
