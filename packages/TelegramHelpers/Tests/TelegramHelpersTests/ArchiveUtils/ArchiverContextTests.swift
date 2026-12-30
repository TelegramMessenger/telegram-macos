import Foundation
import SwiftSignalKit
import TelegramMediaResources
import TelegramCore
import XCTest
@testable import TelegramHelpers
#if os(Windows)
import WinSDK
#endif

final class ArchiverContextTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/")
    private let context = ArchiverContext()
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("tg_temp_archive_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func source(_ id: Int64) throws -> ArchiveSource {
        try Data([1, 2, 3]).write(to: root.appendingPathComponent("file"))
        return .resource(LocalFileArchiveMediaResource(randomId: id, path: root.path, isStagingDirectory: true))
    }

    private func finish(_ source: ArchiveSource) -> ArchiveStatus? {
        let finished = DispatchSemaphore(value: 0)
        var last: ArchiveStatus?
        let disposable = context.archive(source, startIfNeeded: true).start(next: { status in
            switch status {
            case .done, .fail: last = status; finished.signal()
            default: break
            }
        })
        defer { disposable.dispose() }
        return finished.wait(timeout: .now() + 20) == .success ? last : nil
    }

    private func leftover(_ name: String, age: TimeInterval) throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + name)
        try Data([1]).write(to: url)
        try setAge(age, of: url)
        return url
    }

    private func setAge(_ age: TimeInterval, of url: URL) throws {
        let date = Date().addingTimeInterval(-age)
        #if os(Windows)
        let handle = CreateFileW(Array(url.path.utf16) + [0], DWORD(FILE_WRITE_ATTRIBUTES), DWORD(FILE_SHARE_READ), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
        defer { CloseHandle(handle) }
        let ticks = UInt64((date.timeIntervalSince1970 + 11_644_473_600) * 10_000_000)
        var time = FILETIME(dwLowDateTime: DWORD(truncatingIfNeeded: ticks), dwHighDateTime: DWORD(ticks >> 32))
        XCTAssertTrue(SetFileTime(handle, nil, nil, &time), url.lastPathComponent)
        #else
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        #endif
    }

    private func archives(of id: Int64) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())) ?? []).filter { $0.hasPrefix("tarchive-\(id)-") }
    }

    func testPackingWithoutStorageKeepsTheInputsAcrossRestart() throws {
        let source = try source(77)
        guard case let .done(url) = finish(source) else { return XCTFail() }
        let offered = expectation(description: "ready for storage")
        let fetch = context.fetch(source).start(next: { if case .done = $0 { offered.fulfill() } })
        wait(for: [offered], timeout: 20)
        fetch.dispose()
        try FileManager.default.removeItem(at: url)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("file")), Data([1, 2, 3]))
        let restarted = ArchiverContext(), done = expectation(description: "packed again")
        let second = restarted.fetch(source).start(next: { if case .done = $0 { done.fulfill() } })
        wait(for: [done], timeout: 20)
        second.dispose()
        restarted.remove(source)
    }

    func testFailedNoteAndExclusiveClaimWithBoundAttachment() throws {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("tg_temp_archive_77_\(UInt64.random(in: 1 ... .max))")
        try FileManager.default.moveItem(at: root, to: path)
        root = path
        guard case let .resource(file) = try source(77) else { return XCTFail() }
        XCTAssertTrue(file.matchesStagingDirectory(bind: true))
        let peer = EnginePeer.Id(3), id = EngineMessage.Id(peerId: peer, namespace: 1, id: 4)
        let note = try XCTUnwrap(ArchiveTicket.note(file, owner: "account", peer: peer, message: id))
        try FileManager.default.createDirectory(at: note, withIntermediateDirectories: false)
        XCTAssertNil(ArchiveTicket(note, create: true))
        XCTAssertEqual(try Data(contentsOf: path.appendingPathComponent("file")), Data([1, 2, 3]))
        try FileManager.default.removeItem(at: note)
        let first = try XCTUnwrap(ArchiveTicket(note, create: true))
        defer { first.discard() }
        XCTAssertNil(ArchiveTicket(note, create: false))
        XCTAssertNotEqual(note, ArchiveTicket.note(file, owner: "other", peer: peer, message: id))
        XCTAssertNil(ArchiveTicket.note(file, owner: "account", peer: EnginePeer.Id(4), message: id))
        XCTAssertNil(ArchiveTicket.note(file, owner: "account", peer: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(1)), message: nil))
        XCTAssertNotEqual(note, ArchiveTicket.note(file, owner: "account", peer: peer, message: EngineMessage.Id(peerId: peer, namespace: 1, id: 5)))
        XCTAssertNotEqual(note, ArchiveTicket.note(file, owner: "account", peer: peer, message: nil))
        guard case let .resource(replacement) = try source(78) else { return XCTFail() }
        XCTAssertTrue(replacement.matchesStagingDirectory(bind: true))
        XCTAssertFalse(file.isEqual(to: replacement))
        XCTAssertNotEqual(note, ArchiveTicket.note(replacement, owner: "account", peer: peer, message: id))
    }

    func testAnArchiveOfNothingEndsWithAFailure() {
        XCTAssertEqual(finish(.resource(.init(randomId: 1, path: root.path, isStagingDirectory: true))), .fail(.zipFail))
    }

    #if !os(Windows)
    func testAFolderThatCannotBeListedEndsWithAFailureAndCanBeSentLater() throws {
        try XCTSkipIf(geteuid() == 0, "root reads every folder")
        let manager = FileManager.default, picked = root.appendingPathComponent("picked"), closed = picked.appendingPathComponent("closed")
        try manager.createDirectory(at: closed, withIntermediateDirectories: true)
        try Data([1]).write(to: picked.appendingPathComponent("file"))
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path) }
        let source = ArchiveSource.resource(LocalFileArchiveMediaResource(randomId: 6, path: picked.path))
        XCTAssertEqual(finish(source), .fail(.zipFail))
        context.remove(source)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: closed.path)
        guard case let .done(url)? = finish(source) else { return XCTFail("the archive did not finish") }
        try? manager.removeItem(at: url)
    }
    #endif

    func testARemoveWithoutARunDoesNotCancelTheNextRun() throws {
        let source = try source(2)
        weak var released: LocalFileArchiveMediaResource?
        do {
            let item = LocalFileArchiveMediaResource(randomId: 7, path: root.path)
            released = item
            guard case .done? = finish(.resource(item)) else { return XCTFail() }
            context.remove(.resource(item))
        }
        context.remove(source)
        guard case let .done(url)? = finish(source) else { return XCTFail("the archive did not finish") }
        XCTAssertNil(released)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try? FileManager.default.removeItem(at: url)
    }

    func testTwoRunsOfOneSourceWriteTwoFiles() throws {
        let source = try source(3)
        guard case let .done(first)? = finish(source) else { return XCTFail("the first archive did not finish") }
        context.remove(source)
        guard case let .done(second)? = finish(source) else { return XCTFail("the second archive did not finish") }
        XCTAssertNotEqual(first, second)
        XCTAssertEqual([first, second].map { FileManager.default.fileExists(atPath: $0.path) }, [false, true])
        try? FileManager.default.removeItem(at: second)
    }

    func testArchivesLeftForADayAreRemovedWhenARunStartsButNotThoseOfRunsThatAreKept() throws {
        let tag = UUID().uuidString, day: TimeInterval = 24 * 60 * 60
        let stale = try leftover("tarchive-\(tag)-stale.zip", age: 2 * day)
        let fresh = try leftover("tarchive-\(tag)-fresh.zip", age: day / 2)
        let foreign = try leftover("other-\(tag).zip", age: 2 * day)
        let notZip = try leftover("tarchive-\(tag).txt", age: 2 * day)
        let folder = URL(fileURLWithPath: NSTemporaryDirectory() + "tarchive-\(tag)-folder.zip")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try setAge(2 * day, of: folder)
        let first = try source(4), second = try source(5)
        guard case let .done(kept)? = finish(first) else { return XCTFail("the first archive did not finish") }
        try setAge(2 * day, of: kept)
        guard case let .done(last)? = finish(second) else { return XCTFail("the second archive did not finish") }
        let exists = [stale, fresh, foreign, notZip, folder, kept, last].map { FileManager.default.fileExists(atPath: $0.path) }
        XCTAssertEqual(exists, [false, true, true, true, true, true, true])
        for url in [stale, fresh, foreign, notZip, folder, kept, last] { try? FileManager.default.removeItem(at: url) }
    }

    func testACancelledRunLeavesNoFileAndTheNextRunOfTheSameSourceFinishes() throws {
        let chunk = Data((0 ..< 65536).map { _ in UInt8.random(in: 0 ... 255) })
        for index in 0 ..< 400 { try chunk.write(to: root.appendingPathComponent("file\(index)")) }
        let id = Int64.random(in: 1 ... Int64.max), context = self.context, cancelled = DispatchSemaphore(value: 0)
        let source = ArchiveSource.resource(LocalFileArchiveMediaResource(randomId: id, path: root.path, isStagingDirectory: true))
        var asked = false
        let disposable = context.archive(source, startIfNeeded: true).start(next: { status in
            guard case let .progress(value) = status, value > 0, !asked else { return }
            asked = true
            context.remove(source)
            cancelled.signal()
        })
        defer { disposable.dispose() }
        XCTAssertEqual(cancelled.wait(timeout: .now() + 20), .success)
        let deadline = Date().addingTimeInterval(20)
        while !archives(of: id).isEmpty, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(archives(of: id), [])
        guard case let .done(url)? = finish(source) else { return XCTFail("the next archive did not finish") }
        XCTAssertEqual(archives(of: id), [url.lastPathComponent])
        try? FileManager.default.removeItem(at: url)
    }
}
