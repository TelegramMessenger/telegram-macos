import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest
#if os(Windows)
import WinSDK
#endif

final class WindowsSingleCopyTests: XCTestCase {
    func testAUserIdentifierIsReadFromItsBytes() {
        let bytes: [UInt8] = [1, 5, 0, 0, 0, 0, 0, 5, 21, 0, 0, 0, 1, 2, 3, 4, 255, 255, 255, 255, 0, 0, 0, 0, 244, 1, 0, 0]
        XCTAssertEqual(WindowsUserIdentifier(bytes[...])?.text, "S-1-5-21-67305985-4294967295-0-500")
        XCTAssertEqual(WindowsUserIdentifier(([9, 9] + bytes + [7])[2...])?.text, "S-1-5-21-67305985-4294967295-0-500")
        XCTAssertNil(WindowsUserIdentifier(bytes.dropLast()))
        XCTAssertNil(WindowsUserIdentifier([]))
        XCTAssertNil(WindowsUserIdentifier([2, 1, 0, 0, 0, 0, 0, 5, 18, 0, 0, 0]))
        XCTAssertNil(WindowsUserIdentifier([1, 0, 0, 0, 0, 0, 0, 5]))
        let head: [UInt8] = [1, 0, 0, 0x80, 20, 0, 0, 0] + [UInt8](repeating: 0, count: 12)
        XCTAssertEqual(WindowsUserIdentifier(ownerOf: head + bytes)?.text, "S-1-5-21-67305985-4294967295-0-500")
        for (index, value) in [(4, 200), (4, 0), (7, 255), (3, 0)] as [(Int, UInt8)] {
            var damaged = head + bytes
            damaged[index] = value
            XCTAssertNil(WindowsUserIdentifier(ownerOf: damaged))
        }
        XCTAssertNil(WindowsUserIdentifier(ownerOf: head))
    }

    #if os(Windows)
    private final class Inbox {
        private let lock = NSCondition()
        private var received: [[String]] = []

        func add(_ links: [String]) {
            lock.lock()
            received.append(links)
            lock.broadcast()
            lock.unlock()
        }

        func wait(_ count: Int) -> [[String]] {
            lock.lock()
            defer { lock.unlock() }
            let end = Date(timeIntervalSinceNow: 20)
            while received.count < count, lock.wait(until: end) {}
            return received
        }
    }

    private static let variable = "TELEGRAM_SINGLE_COPY_TEST"
    private var root = URL(fileURLWithPath: "")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Копия \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    private func folder(_ name: String) throws -> String {
        let folder = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.path
    }

    private func start(_ parts: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["PlatformWindowsTests.WindowsSingleCopyTests/testTheOtherCopy"]
        process.environment = ProcessInfo.processInfo.environment.merging([Self.variable: parts.joined(separator: "|")]) { $1 }
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        return process
    }

    private func wait(for file: String) -> Bool {
        let end = Date(timeIntervalSinceNow: 20)
        while !FileManager.default.fileExists(atPath: file) {
            guard Date() < end else { return false }
            Sleep(20)
        }
        return true
    }

    func testTheOtherCopy() throws {
        guard let parts = ProcessInfo.processInfo.environment[Self.variable]?.components(separatedBy: "|") else { return }
        switch parts[0] {
        case "send": exit(WindowsLinkSender.send(Array(parts.dropFirst(2)), folder: parts[1]) ? 10 : 11)
        case "hold":
            guard let lock = try WindowsFolderLock.hold(parts[1] + "/lock") else { exit(12) }
            let receiver = WindowsLinkReceiver(folder: parts[1]) { links in FileManager.default.createFile(atPath: parts[1] + "/links", contents: Data(links.joined(separator: " ").utf8)) }
            FileManager.default.createFile(atPath: parts[1] + "/ready", contents: nil)
            Sleep(60000)
            withExtendedLifetime((lock, receiver)) {}
            exit(13)
        case "silent":
            let handle = WindowsInstance.pipeName(parts[1]).flatMap { WindowsInstance.connect($0) }
            FileManager.default.createFile(atPath: parts[1] + "/\(parts[2])", contents: nil)
            Sleep(60000)
            exit(handle == nil ? 14 : 15)
        default: exit(16)
        }
    }

    func testLinksReachTheRunningCopy() throws {
        let folder = try folder("a"), inbox = Inbox()
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        let links = ["tg://resolve?domain=telegram", "https://t.me/durov"]
        for (sent, count) in [(links, 1), ([], 2)] {
            let process = try start(["send", folder] + sent)
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 10)
            XCTAssertEqual(inbox.wait(count).last, sent)
        }
    }

    func testManyCopiesAtOnce() throws {
        let folder = try folder("a"), inbox = Inbox()
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        let processes = try (0 ..< 12).map { try start(["send", folder, "tg://\($0)"]) }
        processes.forEach { $0.waitUntilExit() }
        XCTAssertEqual(processes.map(\.terminationStatus), Array(repeating: 10, count: 12))
        XCTAssertEqual(Set(inbox.wait(12).flatMap { $0 }), Set((0 ..< 12).map { "tg://\($0)" }))
    }

    func testTwoFoldersAreTwoCopies() throws {
        let first = try folder("a"), second = try folder("b"), inbox = Inbox()
        let a = try XCTUnwrap(WindowsLinkReceiver(folder: first) { inbox.add(["a"] + $0) }), b = try XCTUnwrap(WindowsLinkReceiver(folder: second) { inbox.add(["b"] + $0) })
        defer { (a.stop(), b.stop()) }
        XCTAssertNil(WindowsLinkReceiver(folder: first + "/missing") { _ in })
        XCTAssertTrue(WindowsLinkSender.send(["tg://1"], folder: second))
        XCTAssertEqual(inbox.wait(1).count, 1)
        XCTAssertTrue(WindowsLinkSender.send(["tg://2"], folder: first.uppercased() + "/"))
        XCTAssertEqual(inbox.wait(2), [["b", "tg://1"], ["a", "tg://2"]])
        let one = try XCTUnwrap(WindowsFolderLock.hold(first + "/lock")), two = try XCTUnwrap(WindowsFolderLock.hold(second + "/lock"))
        withExtendedLifetime((one, two)) {}
    }

    func testACopyThatCrashedLeavesNothingBehind() throws {
        let folder = try folder("a"), other = try start(["hold", folder])
        XCTAssertTrue(wait(for: folder + "/ready"))
        XCTAssertNil(try WindowsFolderLock.hold(folder + "/lock"))
        XCTAssertTrue(WindowsLinkSender.send(["tg://1"], folder: folder))
        let end = Date(timeIntervalSinceNow: 20)
        while FileManager.default.contents(atPath: folder + "/links") != Data("tg://1".utf8), Date() < end { Sleep(20) }
        XCTAssertEqual(FileManager.default.contents(atPath: folder + "/links"), Data("tg://1".utf8))
        other.terminate()
        other.waitUntilExit()
        XCTAssertFalse(WindowsLinkSender.send(["tg://2"], folder: folder, within: 0.2))
        let lock = try XCTUnwrap(WindowsFolderLock.hold(folder + "/lock")), receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { _ in })
        XCTAssertNil(try WindowsFolderLock.hold(folder + "/lock"))
        receiver.stop()
        withExtendedLifetime(lock) {}
    }

    func testTheSenderWaitsForACopyThatIsStillStarting() throws {
        let folder = try folder("a"), inbox = Inbox()
        let process = try start(["send", folder, "tg://1"])
        Sleep(500)
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 10)
        XCTAssertEqual(inbox.wait(1), [["tg://1"]])
    }

    func testSilentClientsDoNotBlockTheCopy() throws {
        let folder = try folder("a"), inbox = Inbox()
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        let silent = try (0 ..< 3).map { try self.start(["silent", folder, "silent\($0)"]) }
        defer { silent.forEach { $0.terminate() } }
        for index in 0 ..< 3 { XCTAssertTrue(wait(for: folder + "/silent\(index)")) }
        let began = Date()
        XCTAssertTrue(WindowsLinkSender.send(["tg://1"], folder: folder))
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
        XCTAssertEqual(inbox.wait(1), [["tg://1"]])
    }

    func testOtherMessagesAreRefused() throws {
        let folder = try folder("a"), inbox = Inbox(), name = try XCTUnwrap(WindowsInstance.pipeName(folder))
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        for (bytes, reply) in [(Array("hello".utf8), [0] as [UInt8]?), ([UInt8](repeating: 0x61, count: PlatformLinkMessage.byteLimit + 1), nil)] {
            let handle = try XCTUnwrap(WindowsInstance.connect(name))
            defer { CloseHandle(handle) }
            var mode = DWORD(PIPE_READMODE_MESSAGE)
            XCTAssertTrue(SetNamedPipeHandleState(handle, &mode, nil, nil))
            _ = WindowsInstance.write(bytes, to: handle)
            XCTAssertEqual(WindowsInstance.message(from: handle, limit: 1, until: WindowsInstance.now + 5), reply)
        }
        XCTAssertTrue(WindowsLinkSender.send(["tg://1"], folder: folder))
        XCTAssertEqual(inbox.wait(1), [["tg://1"]])
        XCTAssertFalse(WindowsLinkSender.send(["tg://a\nb"], folder: folder))
        XCTAssertFalse(WindowsLinkSender.send(["tg://1"], folder: folder + "/missing"))
    }

    func testClientsThatNeverCloseAreCutOff() throws {
        let folder = try folder("a"), inbox = Inbox(), name = try XCTUnwrap(WindowsInstance.pipeName(folder))
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        var held: [HANDLE] = []
        let end = Date(timeIntervalSinceNow: 10)
        while held.count < 12, Date() < end { if let handle = WindowsInstance.connect(name) { held.append(handle) } else { Sleep(10) } }
        defer { held.forEach { CloseHandle($0) } }
        XCTAssertEqual(held.count, 12)
        XCTAssertTrue(WindowsLinkSender.send(["tg://1"], folder: folder, within: 10))
        XCTAssertEqual(inbox.wait(1), [["tg://1"]])
    }

    func testOnlyThisUserOwnsThePipe() throws {
        let folder = try folder("a"), name = try XCTUnwrap(WindowsInstance.pipeName(folder))
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { _ in })
        defer { receiver.stop() }
        let handle = try XCTUnwrap(WindowsInstance.connect(name))
        defer { CloseHandle(handle) }
        XCTAssertNotNil(WindowsInstance.user)
        XCTAssertEqual(WindowsInstance.owner(of: handle), WindowsInstance.user)
    }

    func testAStoppedCopyFreesItsFolder() throws {
        let folder = try folder("a"), inbox = Inbox()
        for index in 0 ..< 20 {
            let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
            XCTAssertTrue(WindowsLinkSender.send(["tg://\(index)"], folder: folder))
            receiver.stop()
            receiver.stop()
        }
        XCTAssertEqual(Set(inbox.wait(20).flatMap { $0 }), Set((0 ..< 20).map { "tg://\($0)" }))
    }

    func testStoppingDoesNotWaitForSilentClients() throws {
        let folder = try folder("a"), inbox = Inbox(), name = try XCTUnwrap(WindowsInstance.pipeName(folder))
        let old = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { _ in XCTFail() })
        let handle = try XCTUnwrap(WindowsInstance.connect(name))
        defer { CloseHandle(handle) }
        old.stop()
        let receiver = try XCTUnwrap(WindowsLinkReceiver(folder: folder) { inbox.add($0) })
        defer { receiver.stop() }
        XCTAssertTrue(WindowsLinkSender.send(["tg://1"], folder: folder))
        XCTAssertEqual(inbox.wait(1), [["tg://1"]])
    }

    func testOnlyAFileCanBeTheLock() throws {
        let folder = try folder("a")
        XCTAssertThrowsError(try WindowsFolderLock.hold(folder))
        XCTAssertThrowsError(try WindowsFolderLock.hold(folder + "/missing/lock"))
    }
    #endif
}
