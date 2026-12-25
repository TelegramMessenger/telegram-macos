import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
#if os(Windows)
import WinSDK
#endif
@testable import HiddenChats
@testable import HiddenSpace

extension HiddenSpaceSlot: HiddenChatsSpaceSlot {
}

extension HiddenSpaceStore: HiddenChatsSpaceStore {
    public func changePhrase(of slot: any HiddenChatsSpaceSlot, to phrase: String) throws -> any HiddenChatsSpaceSlot {
        return try self.changePhrase(of: XCTUnwrap(slot as? HiddenSpaceSlot), to: phrase)
    }

    public func remove(_ slot: any HiddenChatsSpaceSlot) throws {
        try self.remove(XCTUnwrap(slot as? HiddenSpaceSlot))
    }
}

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
        initializeAccountManagement()
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(repeating: 1, count: 32))), salt: try XCTUnwrap(.init(data: Data(repeating: 2, count: 16))))
        let opening = openPostbox(basePath: self.root.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
        let opened = expectation(description: "the database is open")
        var postbox: Postbox?
        let disposable = (opening |> deliverOnMainQueue).start(next: { result in
            if case let .postbox(value) = result {
                postbox = value
                opened.fulfill()
            }
        })
        wait(for: [opened], timeout: 30)
        disposable.dispose()
        self.context = HiddenChatsContext(accountId: AccountRecordId(rawValue: 7), userId: PeerId(1), postbox: try XCTUnwrap(postbox), account: nil)
    }

    override func tearDown() {
        self.context = nil
        Postbox.sharedQueue.sync {}
        try? FileManager.default.removeItem(at: self.root)
    }

    private func finish(_ signal: Signal<Never, NoError>) {
        let finished = expectation(description: "the change is stored")
        let disposable = (signal |> deliverOnMainQueue).start(completed: { finished.fulfill() })
        wait(for: [finished], timeout: 30)
        disposable.dispose()
    }

    private func enterSpaceWithHiddenChats() throws -> HiddenSpaceSlot {
        let slot = try self.store.create(phrase: self.phrase, avoiding: []).slot
        self.context.enterPrivate(slot: slot)
        finish(self.context.hide([PeerId(2), PeerId(3)]))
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
