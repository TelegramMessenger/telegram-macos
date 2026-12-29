import AccountTestSupport
import SwiftSignalKit
import TelegramCore
import XCTest
#if os(Windows)
import WinSDK
#endif
@testable import HiddenChats
@testable import HiddenSpace

final class HiddenChatsDeleteSpaceTests: XCTestCase {
    private let phrase = "blue cat jumps"
    private let label = "hidden chats"
    private let list = "chats-u1"
    private var root: URL!
    private var store: HiddenSpaceStore!
    private var context: HiddenChatsContext!

    override func setUpWithError() throws {
        self.root = FileManager.default.temporaryDirectory.appendingPathComponent("HiddenChatsTests-\(UUID().uuidString)", isDirectory: true)
        self.store = HiddenSpaceStore(directory: self.root.appendingPathComponent("hidden-space", isDirectory: true), parameters: HiddenSpaceKDFParameters(memoryKiB: 64, iterations: 1, lanes: 1))
        try self.store.prepare()
        try self.store.adoptUniformSlots()
        let postbox = try OfflineAccount.database(at: self.root.appendingPathComponent("postbox").path)
        self.context = HiddenChatsContext(accountId: AccountRecordId(rawValue: 7), userId: EnginePeer.Id(1), postbox: postbox, account: nil)
    }

    override func tearDown() {
        self.context = nil
        OfflineAccount.drainDatabaseQueue()
        try? FileManager.default.removeItem(at: self.root)
    }

    private func finish<Failure>(_ signal: Signal<Never, Failure>) {
        let finished = expectation(description: "the change is stored")
        let disposable = (signal |> deliverOnMainQueue).start(completed: { finished.fulfill() })
        wait(for: [finished], timeout: 30)
        disposable.dispose()
    }

    private func enterSpaceWithHiddenChats() throws -> HiddenSpaceSlot {
        let slot = try self.store.create(phrase: self.phrase, avoiding: []).slot
        self.context.enterPrivate(slot: slot)
        finish(self.context.hide([EnginePeer.Id(2), EnginePeer.Id(3)]))
        self.context.dismissAddHint()
        XCTAssertEqual(slot.readPaddedSealedFile(name: self.list, label: self.label)?.count, 16)
        XCTAssertTrue(HiddenChatsEntry.shared.occupiedSlots.contains(slot.index))
        return slot
    }

    private func isOpenedByThePhrase() throws -> Bool {
        return self.store.evaluate(password: try XCTUnwrap(HiddenSpacePhrase.normalizedBytes(self.phrase))).slot != nil
    }

    private func whileAnotherProgramReads(_ names: [String], of slot: HiddenSpaceSlot, for duration: TimeInterval? = nil, _ body: () throws -> Void) throws {
        #if os(Windows)
        let handles = try names.map { name -> HANDLE in
            let handle = CreateFileW(Array(slot.directory.appendingPathComponent(name).path.utf16) + [0], GENERIC_READ, DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
            return try XCTUnwrap(handle == INVALID_HANDLE_VALUE ? nil : handle)
        }
        let release = DispatchWorkItem { handles.forEach { CloseHandle($0) } }
        if let duration = duration {
            DispatchQueue.global().asyncAfter(deadline: .now() + duration, execute: release)
        }
        try body()
        if duration == nil {
            release.perform()
        }
        release.wait()
        #else
        try body()
        #endif
    }

    func testDeletingASpaceStopsItsPhraseWhileAnotherProgramReadsItsFiles() throws {
        let slot = try enterSpaceWithHiddenChats()
        try whileAnotherProgramReads([self.list, "prefs-u1"], of: slot, for: 0.3) {
            finish(self.context.deleteSpace(store: self.store))
        }
        XCTAssertFalse(try isOpenedByThePhrase())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: slot.directory.path), [])
        XCTAssertFalse(HiddenChatsEntry.shared.occupiedSlots.contains(slot.index))
    }

    func testDeletingASpaceStopsItsPhraseEvenIfTheListStaysBusy() throws {
        let slot = try enterSpaceWithHiddenChats()
        try whileAnotherProgramReads([self.list], of: slot) {
            finish(self.context.deleteSpace(store: self.store))
            XCTAssertFalse(try isOpenedByThePhrase())
        }
    }

    func testAChangeThatCannotBeStoredIsRefusedAndLeavesTheChatsAsTheyWere() throws {
        let slot = try enterSpaceWithHiddenChats(), lock = slot.lockURL, stored = slot.readPaddedSealedFile(name: self.list, label: self.label)
        try FileManager.default.removeItem(at: lock)
        try FileManager.default.createDirectory(at: lock, withIntermediateDirectories: false)
        for change in [self.context.hide([EnginePeer.Id(4)]), self.context.unhide([EnginePeer.Id(2)])] {
            let refused = expectation(description: "the change is refused")
            _ = change.start(error: { _ in refused.fulfill() }, completed: { XCTFail("Nothing was stored") })
            wait(for: [refused], timeout: 30)
        }
        XCTAssertEqual(self.context.current.privatePeerIds, [EnginePeer.Id(2), EnginePeer.Id(3)])
        XCTAssertEqual(slot.readPaddedSealedFile(name: self.list, label: self.label), stored)
        try FileManager.default.removeItem(at: lock)
        finish(self.context.hide([EnginePeer.Id(4)]))
        XCTAssertEqual(slot.readPaddedSealedFile(name: self.list, label: self.label)?.count, 24)
    }

    func testAChangeAfterTheSpaceIsClosedChangesNothingAndSaysNothing() throws {
        let slot = try enterSpaceWithHiddenChats(), stored = slot.readPaddedSealedFile(name: self.list, label: self.label)
        self.context.leavePrivate()
        finish(self.context.hide([EnginePeer.Id(4)]))
        finish(self.context.unhide([EnginePeer.Id(2)]))
        XCTAssertEqual(slot.readPaddedSealedFile(name: self.list, label: self.label), stored)
    }

    func testDeletingLeavesTheChatsOfAnotherAccount() throws {
        let slot = try enterSpaceWithHiddenChats()
        try slot.writePaddedSealedFile(Data(count: 8), name: "chats-u9", label: self.label)
        try whileAnotherProgramReads([self.list], of: slot, for: 0.3) {
            finish(self.context.deleteSpace(store: self.store))
        }
        XCTAssertTrue(try isOpenedByThePhrase())
        XCTAssertNil(slot.readPaddedSealedFile(name: self.list, label: self.label))
        XCTAssertEqual(slot.readPaddedSealedFile(name: "chats-u9", label: self.label), Data(count: 8))
    }
}
