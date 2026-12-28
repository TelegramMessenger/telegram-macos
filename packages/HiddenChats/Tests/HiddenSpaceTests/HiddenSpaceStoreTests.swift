#if os(Windows)
import WinSDK
#endif
import PlatformServices
import XCTest
@testable import HiddenSpace

extension HiddenSpaceStore {
    func unlock(phrase: String) -> HiddenSpaceSlot? {
        HiddenSpacePhrase.normalizedBytes(phrase).flatMap { self.evaluate(password: $0).slot }
    }
}

final class HiddenSpaceStoreTests: HiddenSpaceTestCase {
    override var directoryPrefix: String { "HiddenSpaceTests" }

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
        XCTAssertEqual(try entries().count, HiddenSpaceHeader.slotCount + 2)
        try store.prepare()
        XCTAssertEqual(try headerBytes(), header)
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: self.root.appendingPathComponent("header").path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        #endif
        #if canImport(Darwin)
        let excluded = try self.root.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        XCTAssertEqual(excluded, true)
        #endif
    }

    func testPrepareRefusesToOverwriteAnUnreadableHeader() throws {
        _ = try makeStore()
        let headerPath = self.root.appendingPathComponent("header").path
        let original = try headerBytes()
        let store = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
        #if os(Windows)
        try self.whileHeld(URL(fileURLWithPath: headerPath)) { XCTAssertThrowsError(try store.prepare()) }
        #else
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: headerPath)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: headerPath)
        }
        XCTAssertThrowsError(try store.prepare())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: headerPath)
        #endif
        XCTAssertEqual(try headerBytes(), original)
    }

    func testALockThatCannotBeOpenedIsReportedAtOnce() throws {
        let store = try makeStore()
        let lock = self.root.appendingPathComponent("lock")
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        let started = Date()
        XCTAssertThrowsError(try store.prepare()) { error in
            XCTAssertEqual(error as? PlatformFiles.LockFailure, .unavailable)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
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
        XCTAssertTrue(unlocked.rootSecret.isEqual(to: slot.rootSecret))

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
        XCTAssertThrowsError(try store.create(phrase: "blue cat jumps", avoiding: Set(0 ..< HiddenSpaceHeader.slotCount))) { error in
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
        for index in 0 ..< HiddenSpaceHeader.slotCount where index != free {
            try Data([0xff]).write(to: store.slotDirectory(salt: salt, index: index).appendingPathComponent("db"))
        }
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        XCTAssertEqual(slot.index, free)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: slot.directory.path), ["reserved"])
        XCTAssertThrowsError(try store.create(phrase: "another hidden space", avoiding: [])) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .noFreeSlot)
        }
        for index in 0 ..< HiddenSpaceHeader.slotCount where index != free {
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

    func testAPhraseAlwaysOpensWhileTheHeaderIsRewritten() throws {
        let store = try makeStore()
        let index = try store.create(phrase: "blue cat jumps", avoiding: []).slot.index
        try store.adoptUniformSlots()
        let group = DispatchGroup()
        let lock = NSLock()
        var finished = false
        var failures: [Error] = []
        for _ in 0 ..< 2 {
            DispatchQueue.global().async(group: group) {
                let writer = HiddenSpaceStore(directory: self.root, parameters: fastParameters)
                while !lock.withLock({ finished }) {
                    do {
                        try writer.refreshSlotFiles()
                    } catch {
                        lock.withLock { failures.append(error) }
                    }
                }
            }
        }
        let opened = (0 ..< 300).map { _ in store.unlock(phrase: "blue cat jumps")?.index }
        lock.withLock { finished = true }
        group.wait()
        XCTAssertEqual(opened.filter { $0 != index }.count, 0)
        XCTAssertTrue(failures.isEmpty, "\(failures)")
        XCTAssertFalse(try entries().contains { $0.hasPrefix(".") })
    }

    #if os(Windows)
    private func opened(_ path: String, sharing: Int32) -> HANDLE? {
        let handle = CreateFileW(Array(path.utf16) + [0], GENERIC_READ, DWORD(sharing), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
        return handle == INVALID_HANDLE_VALUE ? nil : handle
    }

    private func hold(_ path: String, sharing: Int32) throws -> HANDLE {
        return try XCTUnwrap(self.opened(path, sharing: sharing))
    }

    // Lets go as soon as the store has written a new file beside the held one, or at the end.
    private func whileHeld(_ url: URL, _ body: () throws -> Void) throws {
        let holder = try self.hold(url.path, sharing: 0), finished = DispatchSemaphore(value: 0)
        let release = DispatchWorkItem {
            while finished.wait(timeout: .now() + 0.005) == .timedOut, PlatformFiles.entries(url.deletingLastPathComponent())?.contains(where: { $0.hasPrefix(".") }) != true {}
            CloseHandle(holder)
        }
        DispatchQueue.global().async(execute: release)
        defer { release.wait() }
        defer { finished.signal() }
        try body()
    }

    func testAHeldFileIsNotTakenForAMissingOne() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        try self.whileHeld(slot.directory) { XCTAssertEqual(try store.legacyOccupiedSlots(), [slot.index]) }
        for file in [self.root.appendingPathComponent("layout")] + ["reserved", "chats"].map(slot.directory.appendingPathComponent) {
            try Data([1]).write(to: file)
            try self.whileHeld(file) {
                XCTAssertTrue(store.usesUniformSlots)
                try store.adoptUniformSlots()
                try store.ensureSlotFiles(names: ["chats"])
            }
            XCTAssertEqual(try Data(contentsOf: file), Data([1]), file.lastPathComponent)
        }
    }

    func testWritingWaitsForAnotherReaderOfTheHeader() throws {
        let store = try makeStore()
        let holder = try self.hold(self.root.appendingPathComponent("header").path, sharing: FILE_SHARE_READ)
        let released = DispatchSemaphore(value: 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            released.signal()
            CloseHandle(holder)
        }
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        XCTAssertEqual(released.wait(timeout: .now()), .success)
        XCTAssertEqual(store.unlock(phrase: "blue cat jumps")?.index, slot.index)
    }

    func testATemporaryFileHeldForAMomentIsRemoved() throws {
        let store = try makeStore()
        let holder = try self.hold(self.root.appendingPathComponent("header").path, sharing: FILE_SHARE_READ)
        defer {
            CloseHandle(holder)
        }
        let held = expectation(description: "the temporary file is held")
        DispatchQueue.global().async {
            let deadline = Date().addingTimeInterval(1)
            while Date() < deadline {
                if let name = try? self.entries().first(where: { $0.hasPrefix(".header-") }), let temporary = self.opened(self.root.appendingPathComponent(name).path, sharing: FILE_SHARE_READ) {
                    Thread.sleep(forTimeInterval: 3)
                    CloseHandle(temporary)
                    held.fulfill()
                    return
                }
            }
        }
        XCTAssertThrowsError(try store.create(phrase: "blue cat jumps", avoiding: [])) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .headerUnavailable)
        }
        wait(for: [held], timeout: 5)
        XCTAssertFalse(try entries().contains { $0.hasPrefix(".") })
    }

    private func storeWithFiles() throws -> (HiddenSpaceStore, HiddenSpaceSlot) {
        let store = try makeStore()
        let slot = try store.create(phrase: "blue cat jumps", avoiding: []).slot
        for name in ["a", "b", "c"] {
            try Data(count: 1000).write(to: slot.directory.appendingPathComponent(name))
        }
        return (store, slot)
    }

    func testRemoveWaitsForAnotherReaderOfAFile() throws {
        let (store, slot) = try storeWithFiles()
        let holder = try self.hold(slot.directory.appendingPathComponent("b").path, sharing: FILE_SHARE_READ)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            CloseHandle(holder)
        }
        try store.remove(slot)
        XCTAssertNil(store.unlock(phrase: "blue cat jumps"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: slot.directory.path), [])
        XCTAssertFalse(try entries().contains { $0.hasPrefix(".") })
    }

    func testRemoveLeavesOnlyTheFileThatStaysLocked() throws {
        let (store, slot) = try storeWithFiles()
        let holder = try self.hold(slot.directory.appendingPathComponent("b").path, sharing: FILE_SHARE_READ)
        defer {
            CloseHandle(holder)
        }
        XCTAssertThrowsError(try store.remove(slot))
        XCTAssertNil(store.unlock(phrase: "blue cat jumps"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: slot.directory.path), ["b"])
        XCTAssertFalse(try entries().contains { $0.hasPrefix(".") })
    }

    func testAFileThatStaysLockedIsLeftAsItWas() throws {
        let store = try makeStore()
        let original = try headerBytes()
        let holder = try self.hold(self.root.appendingPathComponent("header").path, sharing: FILE_SHARE_READ)
        XCTAssertThrowsError(try store.create(phrase: "blue cat jumps", avoiding: [])) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .headerUnavailable)
        }
        CloseHandle(holder)
        XCTAssertEqual(try headerBytes(), original)
        XCTAssertFalse(try entries().contains { $0.hasPrefix(".") })
    }
    #endif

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
        XCTAssertEqual(try entries().count, HiddenSpaceHeader.slotCount + 2)
        XCTAssertThrowsError(try store.remove(removed)) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .slotChanged)
        }
    }

    func testChangePhraseKeepsKeysAndData() throws {
        let store = try makeStore()
        let slot = try store.create(phrase: "old hidden phrase", avoiding: []).slot
        let other = try store.create(phrase: "other hidden phrase", avoiding: [slot.index]).slot

        XCTAssertThrowsError(try store.changePhrase(of: slot, to: "other hidden phrase")) { error in
            XCTAssertEqual(error as? HiddenSpaceError, .phraseInUse)
        }
        let changed = try store.changePhrase(of: slot, to: "new hidden phrase")

        XCTAssertNil(store.unlock(phrase: "old hidden phrase"))
        let unlocked = try XCTUnwrap(store.unlock(phrase: "new hidden phrase"))
        XCTAssertEqual(unlocked.index, slot.index)
        XCTAssertTrue(unlocked.rootSecret.isEqual(to: slot.rootSecret))
        XCTAssertTrue(changed.rootSecret.isEqual(to: slot.rootSecret))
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
        let target = (slot.index + 1) % HiddenSpaceHeader.slotCount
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
        XCTAssertEqual(store.slotOpenCount - afterCreate, HiddenSpaceHeader.slotCount)
        XCTAssertNil(store.unlock(phrase: "wrong phrase here"))
        XCTAssertEqual(store.slotOpenCount - afterCreate, 2 * HiddenSpaceHeader.slotCount)
    }
}
