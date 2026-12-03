import XCTest
@testable import HiddenSpace

let fastParameters = HiddenSpaceKDFParameters(memoryKiB: 64, iterations: 1, lanes: 1)

final class HiddenSpaceStoreTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("HiddenSpaceTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: self.root)
    }

    private func makeStore() throws -> HiddenSpaceStore {
        let store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try store.prepare()
        return store
    }

    private func headerBytes() throws -> Data {
        return try Data(contentsOf: self.root.appendingPathComponent("header"))
    }

    private func entries() throws -> [String] {
        return try FileManager.default.contentsOfDirectory(atPath: self.root.path).sorted()
    }

    func testPrepareCreatesTheSameLayoutForEveryInstall() throws {
        let store = try makeStore()
        let header = try headerBytes()
        XCTAssertEqual(header.count, HiddenSpaceHeader.size)
        XCTAssertEqual(try entries().count, HiddenSpaceStore.slotCount + 2)
        try store.prepare()
        XCTAssertEqual(try headerBytes(), header)
        let permissions = try FileManager.default.attributesOfItem(atPath: self.root.appendingPathComponent("header").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        let excluded = try self.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true)
    }

    func testPrepareRefusesToOverwriteAnUnreadableHeader() throws {
        _ = try makeStore()
        let headerPath = self.root.appendingPathComponent("header").path
        let original = try headerBytes()
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: headerPath)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: headerPath)
        }
        let store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        XCTAssertThrowsError(try store.prepare())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: headerPath)
        XCTAssertEqual(try headerBytes(), original)
    }

    func testPrepareReplacesATruncatedHeader() throws {
        _ = try makeStore()
        try Data(count: 100).write(to: self.root.appendingPathComponent("header"))
        let store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try store.prepare()
        XCTAssertEqual(try headerBytes().count, HiddenSpaceHeader.size)
    }

    func testCreateThenUnlock() throws {
        let store = try makeStore()
        let created = try store.create(phrase: "blue cat jumps", avoiding: [])
        guard case let .created(slot) = created else {
            return XCTFail("expected a new slot")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: slot.directory.path))

        let unlocked = try XCTUnwrap(store.unlock(phrase: "  blue  cat jumps "))
        XCTAssertEqual(unlocked.index, slot.index)
        XCTAssertEqual(unlocked.directory, slot.directory)
        XCTAssertEqual(unlocked.derivedKey(label: "database", length: 32), slot.derivedKey(label: "database", length: 32))
        XCTAssertNotEqual(unlocked.derivedKey(label: "database", length: 32), unlocked.derivedKey(label: "metadata", length: 32))

        XCTAssertNil(store.unlock(phrase: "blue cat jump"))
        XCTAssertNil(store.unlock(phrase: "Blue cat jumps"))
        XCTAssertNil(store.unlock(phrase: "short"))

        let reopened = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        try reopened.prepare()
        XCTAssertEqual(reopened.unlock(phrase: "blue cat jumps")?.index, slot.index)
    }

    func testCreateWithAnExistingPhraseReturnsThatSlot() throws {
        let store = try makeStore()
        let first = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        let marker = first.directory.appendingPathComponent("marker")
        try Data([1]).write(to: marker)
        guard case let .existing(second) = try store.create(phrase: "blue cat jumps", avoiding: []) else {
            return XCTFail("expected the existing slot")
        }
        XCTAssertEqual(second.index, first.index)
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
    }

    func testSeveralSpacesStayIndependent() throws {
        let store = try makeStore()
        var occupied = Set<Int>()
        var slots: [String: Int] = [:]
        for phrase in ["first hidden space", "second hidden space", "third hidden space"] {
            let slot = try store.create(phrase: phrase, avoiding: occupied).slot
            XCTAssertFalse(occupied.contains(slot.index))
            occupied.insert(slot.index)
            slots[phrase] = slot.index
        }
        for (phrase, index) in slots {
            XCTAssertEqual(store.unlock(phrase: phrase)?.index, index)
        }
    }

    func testCreateFailsWhenEverySlotIsKnownOccupied() throws {
        let store = try makeStore()
        XCTAssertThrowsError(try store.create(phrase: "blue cat jumps", avoiding: Set(0 ..< HiddenSpaceStore.slotCount))) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .noFreeSlot)
        }
        XCTAssertThrowsError(try store.create(phrase: "tiny", avoiding: [])) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .phraseTooShort)
        }
    }

    func testCreateNeverTakesASlotThatHoldsData() throws {
        let store = try makeStore()
        let salt = try XCTUnwrap(store.readHeader()).salt
        let free = 7
        for index in 0 ..< HiddenSpaceStore.slotCount where index != free {
            try Data([0xff]).write(to: store.slotDirectory(salt: salt, index: index).appendingPathComponent("db"))
        }
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        XCTAssertEqual(slot.index, free)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: slot.directory.path), ["reserved"])
        XCTAssertThrowsError(try store.create(phrase: "another hidden space", avoiding: [])) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .noFreeSlot)
        }
        for index in 0 ..< HiddenSpaceStore.slotCount where index != free {
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.slotDirectory(salt: salt, index: index).appendingPathComponent("db").path))
        }
    }

    func testRemoveEmptiesTheDirectoryInPlace() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        let inode = try FileManager.default.attributesOfItem(atPath: slot.directory.path)[.systemFileNumber] as? NSNumber
        try FileManager.default.createDirectory(at: slot.directory.appendingPathComponent("media"), withIntermediateDirectories: true)
        try Data(count: 1000).write(to: slot.directory.appendingPathComponent("media/file"))
        try store.remove(slot)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: slot.directory.path)[.systemFileNumber] as? NSNumber, inode)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: slot.directory.path), [])
        XCTAssertFalse(try entries().contains { $0.hasPrefix(".") })
    }

    func testSealedRecordsNeverRepeat() throws {
        let root = try HiddenSpaceCrypto.randomSecret(count: HiddenSpaceHeader.rootSecretSize)
        let master = try HiddenSpaceCrypto.randomSecret(count: 32)
        let keys = HiddenSpaceHeader.slotKeys(master: master, salt: Data(count: 32), index: 3)
        let first = try HiddenSpaceHeader.seal(rootSecret: root, keys: keys, index: 3)
        let second = try HiddenSpaceHeader.seal(rootSecret: root, keys: keys, index: 3)
        XCTAssertEqual(first.count, HiddenSpaceHeader.slotSize)
        XCTAssertNotEqual(first.prefix(HiddenSpaceHeader.nonceSize), second.prefix(HiddenSpaceHeader.nonceSize))
        XCTAssertNotEqual(first.subdata(in: HiddenSpaceHeader.nonceSize ..< HiddenSpaceHeader.nonceSize + HiddenSpaceHeader.sealedSize), second.subdata(in: HiddenSpaceHeader.nonceSize ..< HiddenSpaceHeader.nonceSize + HiddenSpaceHeader.sealedSize))
        XCTAssertTrue(HiddenSpaceHeader.open(record: first, keys: keys, index: 3)!.isEqual(to: root))
        XCTAssertNil(HiddenSpaceHeader.open(record: first, keys: keys, index: 4))
        XCTAssertNotEqual(first.filter { $0 == 0 }.count, first.count)
    }

    func testConcurrentStoresOnOneDirectoryKeepEverySpace() throws {
        _ = try makeStore()
        let stores = (0 ..< 3).map { _ in HiddenSpaceStore(directory: self.root, parameters: fastParameters) }
        let phrases = (0 ..< 9).map { "concurrent space \($0)" }
        let group = DispatchGroup()
        let lock = NSLock()
        var failures: [Error] = []
        for (offset, phrase) in phrases.enumerated() {
            DispatchQueue.global().async(group: group) {
                do {
                    _ = try stores[offset % stores.count].create(phrase: phrase, avoiding: [])
                    try stores[(offset + 1) % stores.count].refreshPadding()
                } catch {
                    lock.lock()
                    failures.append(error)
                    lock.unlock()
                }
            }
        }
        group.wait()
        XCTAssertTrue(failures.isEmpty, "\(failures)")
        let indices = phrases.compactMap { stores[0].unlock(phrase: $0)?.index }
        XCTAssertEqual(indices.count, phrases.count)
        XCTAssertEqual(Set(indices).count, phrases.count)
    }

    func testRemoveShredsTheSlotAndKeepsTheOthers() throws {
        let store = try makeStore()
        let kept = try store.create(phrase: "kept hidden space", avoiding: []).slot
        let removed = try store.create(phrase: "removed hidden space", avoiding: [kept.index]).slot
        try Data([1]).write(to: removed.directory.appendingPathComponent("db"))
        let before = try headerBytes().subdata(in: HiddenSpaceHeader.slotRange(removed.index))

        try store.remove(removed)

        XCTAssertNil(store.unlock(phrase: "removed hidden space"))
        XCTAssertEqual(store.unlock(phrase: "kept hidden space")?.index, kept.index)
        XCTAssertNotEqual(try headerBytes().subdata(in: HiddenSpaceHeader.slotRange(removed.index)), before)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: removed.directory.path), [])
        XCTAssertEqual(try entries().count, HiddenSpaceStore.slotCount + 2)
        XCTAssertThrowsError(try store.remove(removed)) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .slotChanged)
        }
    }

    func testChangePhraseKeepsKeysAndData() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "old hidden phrase", avoiding: []).slot
        let other = try store.create(phrase: "other hidden phrase", avoiding: [slot.index]).slot
        let key = slot.derivedKey(label: "database", length: 32)

        XCTAssertThrowsError(try store.changePhrase(of: slot, to: "other hidden phrase")) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .phraseInUse)
        }
        let changed = try store.changePhrase(of: slot, to: "new hidden phrase")

        XCTAssertNil(store.unlock(phrase: "old hidden phrase"))
        let unlocked = try XCTUnwrap(store.unlock(phrase: "new hidden phrase"))
        XCTAssertEqual(unlocked.index, slot.index)
        XCTAssertEqual(unlocked.derivedKey(label: "database", length: 32), key)
        XCTAssertEqual(changed.derivedKey(label: "database", length: 32), key)
        XCTAssertEqual(store.unlock(phrase: "other hidden phrase")?.index, other.index)
        XCTAssertThrowsError(try store.remove(slot)) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .slotChanged)
        }
        try store.remove(changed)
        XCTAssertNil(store.unlock(phrase: "new hidden phrase"))
    }

    func testTamperedOrMovedRecordsDoNotOpen() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        let url = self.root.appendingPathComponent("header")
        let original = try headerBytes()

        let recordStart = HiddenSpaceHeader.slotRange(slot.index).lowerBound
        for offset in [0, HiddenSpaceHeader.nonceSize + 5, HiddenSpaceHeader.slotSize - 1] {
            var flipped = original
            flipped[recordStart + offset] ^= 0x01
            try flipped.write(to: url)
            XCTAssertNil(store.unlock(phrase: "blue cat jumps"), "byte \(offset)")
        }

        var moved = original
        let target = (slot.index + 1) % HiddenSpaceStore.slotCount
        moved.replaceSubrange(HiddenSpaceHeader.slotRange(target), with: original.subdata(in: HiddenSpaceHeader.slotRange(slot.index)))
        moved.replaceSubrange(HiddenSpaceHeader.slotRange(slot.index), with: Data(count: HiddenSpaceHeader.slotSize))
        try moved.write(to: url)
        XCTAssertNil(store.unlock(phrase: "blue cat jumps"))

        try original.write(to: url)
        XCTAssertEqual(store.unlock(phrase: "blue cat jumps")?.index, slot.index)
    }

    func testConfiguredHeaderLooksLikeAnEmptyOne() throws {
        let store = try makeStore()
        let empty = try headerBytes()
        _ = try store.create(phrase: "blue cat jumps", avoiding: [])
        let configured = try headerBytes()

        XCTAssertEqual(empty.count, configured.count)
        XCTAssertEqual(empty.prefix(HiddenSpaceHeader.saltSize), configured.prefix(HiddenSpaceHeader.saltSize))
        XCTAssertNotEqual(empty.suffix(from: HiddenSpaceHeader.paddingOffset), configured.suffix(from: HiddenSpaceHeader.paddingOffset))
        for marker in ["TGHS", "blue", "cat"] {
            XCTAssertNil(configured.range(of: Data(marker.utf8)))
        }
        var histogram = [Int](repeating: 0, count: 256)
        for byte in configured {
            histogram[Int(byte)] += 1
        }
        XCTAssertLessThan(histogram.max()!, 72)
        let slots = configured.subdata(in: HiddenSpaceHeader.slotsOffset ..< HiddenSpaceHeader.paddingOffset)
        var slotHistogram = [Int](repeating: 0, count: 256)
        for byte in slots {
            slotHistogram[Int(byte)] += 1
        }
        XCTAssertLessThan(slotHistogram.max()!, 40)
    }

    func testRefreshPaddingKeepsSpacesOpenable() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        let before = try headerBytes()
        try store.refreshPadding()
        let after = try headerBytes()
        XCTAssertEqual(before.prefix(HiddenSpaceHeader.paddingOffset), after.prefix(HiddenSpaceHeader.paddingOffset))
        XCTAssertNotEqual(before, after)
        XCTAssertEqual(store.unlock(phrase: "blue cat jumps")?.index, slot.index)
    }

    func testEveryUnlockAttemptCostsOneDerivation() throws {
        let store = try makeStore()
        XCTAssertEqual(store.derivationCount, 0)
        XCTAssertNil(store.unlock(phrase: "nothing configured"))
        XCTAssertEqual(store.derivationCount, 1)
        _ = try store.create(phrase: "blue cat jumps", avoiding: [])
        XCTAssertNotNil(store.unlock(phrase: "blue cat jumps"))
        XCTAssertNil(store.unlock(phrase: "wrong phrase here"))
        XCTAssertEqual(store.derivationCount, 4)
        XCTAssertNil(store.unlock(phrase: "short"))
        XCTAssertEqual(store.derivationCount, 4)
    }

    func testEveryUnlockAttemptChecksEverySlot() throws {
        let store = try makeStore()
        _ = try store.create(phrase: "blue cat jumps", avoiding: [])
        let afterCreate = store.slotOpenCount
        XCTAssertNotNil(store.unlock(phrase: "blue cat jumps"))
        XCTAssertEqual(store.slotOpenCount - afterCreate, HiddenSpaceStore.slotCount)
        XCTAssertNil(store.unlock(phrase: "wrong phrase here"))
        XCTAssertEqual(store.slotOpenCount - afterCreate, 2 * HiddenSpaceStore.slotCount)
    }
}
