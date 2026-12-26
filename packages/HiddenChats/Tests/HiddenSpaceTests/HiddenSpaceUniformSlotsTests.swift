import XCTest
@testable import HiddenSpace

final class HiddenSpaceUniformSlotsTests: XCTestCase {
    private var root: URL!
    private var store: HiddenSpaceStore!
    private let names = ["chats-u42", "prefs-u42"]

    override func setUpWithError() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("HiddenSpaceUniformSlotsTests-\(UUID().uuidString)", isDirectory: true)
        self.store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try self.store.prepare()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.root)
    }

    private func slotDirectories() throws -> [URL] {
        let salt = try XCTUnwrap(self.store.readHeader()?.salt)
        return (0 ..< HiddenSpaceHeader.slotCount).map { self.store.slotDirectory(salt: salt, index: $0) }
    }

    private func listing(_ directory: URL) throws -> [String: Int] {
        var result: [String: Int] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            let attributes = try FileManager.default.attributesOfItem(atPath: directory.appendingPathComponent(name).path)
            result[name] = (attributes[.size] as? NSNumber)?.intValue ?? -1
        }
        return result
    }

    func testLegacyOccupiedSlotsAreTheNonEmptyOnes() throws {
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        XCTAssertEqual(try self.store.legacyOccupiedSlots(), [slot.index])
    }

    func testEverySlotLooksTheSameWhetherUsedOrNot() throws {
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        try self.store.adoptUniformSlots()
        try self.store.ensureSlotFiles(names: self.names)
        try slot.writePaddedSealedFile(Data([1, 2, 3, 4, 5, 6, 7, 8]), name: "chats-u42", label: "hidden chats")
        try slot.writePaddedSealedFile(Data([1]), name: "prefs-u42", label: "hidden chats prefs")
        try self.store.refreshSlotFiles()

        let listings = try self.slotDirectories().map(self.listing)
        let expected = ["reserved": 0, "chats-u42": HiddenSpaceSlot.paddedSealedSize, "prefs-u42": HiddenSpaceSlot.paddedSealedSize]
        for listing in listings {
            XCTAssertEqual(listing, expected)
        }
        XCTAssertEqual(slot.readPaddedSealedFile(name: "chats-u42", label: "hidden chats"), Data([1, 2, 3, 4, 5, 6, 7, 8]))
        XCTAssertEqual(slot.readPaddedSealedFile(name: "prefs-u42", label: "hidden chats prefs"), Data([1]))
    }

    func testDecoyFilesDoNotOpenAsData() throws {
        try self.store.adoptUniformSlots()
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        try self.store.ensureSlotFiles(names: self.names)
        XCTAssertNil(slot.readPaddedSealedFile(name: "chats-u42", label: "hidden chats"))
    }

    func testLegacyUnpaddedFilesStillRead() throws {
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        try slot.seal(Data([9, 9, 9, 9, 9, 9, 9, 9]), label: "hidden chats").write(to: slot.directory.appendingPathComponent("chats-u42"))
        XCTAssertEqual(slot.readPaddedSealedFile(name: "chats-u42", label: "hidden chats"), Data([9, 9, 9, 9, 9, 9, 9, 9]))
    }

    func testLargePayloadsGrowInWholeBuckets() throws {
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        let payload = Data(repeating: 7, count: HiddenSpaceSlot.paddedPlaintextSize)
        try slot.writePaddedSealedFile(payload, name: "chats-u42", label: "hidden chats")
        XCTAssertEqual(slot.readPaddedSealedFile(name: "chats-u42", label: "hidden chats"), payload)
        let size = try self.listing(slot.directory)["chats-u42"]
        XCTAssertEqual(size, HiddenSpaceSlot.paddedSealedSize + HiddenSpaceSlot.paddedPlaintextSize)
    }

    func testUniformLayoutAllocatesOnlyOutsideOccupiedSlots() throws {
        try self.store.adoptUniformSlots()
        try self.store.ensureSlotFiles(names: self.names)
        let occupied = Set(0 ..< HiddenSpaceHeader.slotCount - 1)
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: occupied).slot
        XCTAssertEqual(slot.index, HiddenSpaceHeader.slotCount - 1)
        XCTAssertThrowsError(try self.store.create(phrase: "another hidden space", avoiding: Set(0 ..< HiddenSpaceHeader.slotCount))) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .noFreeSlot)
        }
    }

    func testRefreshKeepsSpacesOpenable() throws {
        try self.store.adoptUniformSlots()
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        try self.store.ensureSlotFiles(names: self.names)
        try slot.writePaddedSealedFile(Data([4, 2]), name: "chats-u42", label: "hidden chats")
        try self.store.refreshSlotFiles()
        let reopened = try XCTUnwrap(self.store.unlock(phrase: "blue cat jumps"))
        XCTAssertEqual(reopened.index, slot.index)
        XCTAssertEqual(reopened.readPaddedSealedFile(name: "chats-u42", label: "hidden chats"), Data([4, 2]))
    }

    func testAFileLeftInOneSlotIsMirroredIntoAllOthers() throws {
        let slot = try self.store.create(phrase: "blue cat jumps", avoiding: []).slot
        try slot.seal(Data([1, 2, 3, 4, 5, 6, 7, 8]), label: "hidden chats").write(to: slot.directory.appendingPathComponent("chats-7"))
        try self.store.adoptUniformSlots()
        try self.store.ensureSlotFiles(names: self.names)
        let listings = try self.slotDirectories().map(self.listing)
        let legacySize = HiddenSpaceHeader.nonceSize + 8 + HiddenSpaceHeader.tagSize
        for listing in listings {
            XCTAssertEqual(listing["chats-7"], legacySize)
            XCTAssertEqual(listing.count, 4)
        }
        try slot.scrubFile(name: "chats-7")
        XCTAssertNil(slot.readPaddedSealedFile(name: "chats-7", label: "hidden chats"))
        XCTAssertEqual(try self.listing(slot.directory)["chats-7"], legacySize)
    }
}
