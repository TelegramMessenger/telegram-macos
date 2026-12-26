import Foundation
import PlatformServices
@testable import TelegramStart
import XCTest

final class StartShareTests: XCTestCase {
    #if os(Windows)
    private static let program = "Telegram.exe"
    #else
    private static let program = "Telegram"
    #endif

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("start-share-" + UUID().uuidString)
    private static let lineBreakName: String = {
        #if os(Windows)
        "line break.txt"
        #else
        "line\nbreak.txt"
        #endif
    }()

    private var work: URL { folder.appendingPathComponent("work") }
    private var root: URL { folder.appendingPathComponent("root") }
    private var links: [[String]] = [], shared: [[String]] = []
    private var share: StartShare?

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func make(_ name: String, _ text: String = "x") throws -> String {
        let url = work.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url.path
    }

    private func firstCopy() throws -> (lock: PlatformFileLock, listener: AnyObject?) {
        let share = StartShare(warn: { _ in }, activate: {})
        share.connect { [unowned self] in shared.append($0.map(\.path)) }
        self.share = share
        return try StartLinks.hold(root, links: [], openLinks: { [unowned self] in links.append($0) }, openFiles: { share.receive($0) }, warn: { XCTFail($0) })
    }

    private func secondCopy(_ arguments: [String], in directory: URL? = nil) throws -> (status: Int32, log: String) {
        let output = Pipe(), process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent(Self.program)
        process.arguments = ["--root", root.path] + arguments
        process.currentDirectoryURL = directory ?? work
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path]) { $1 }
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (process.terminationStatus, log)
    }

    private func start(_ arguments: [String], in directory: URL? = nil, takes count: Int = 1) throws -> (status: Int32, log: String) {
        let arrives = expectation(description: "the files arrive"), ends = expectation(description: "the second copy ends")
        arrives.isInverted = count == 0
        arrives.expectedFulfillmentCount = max(1, count)
        share?.connect { [unowned self] in
            shared.append($0.map(\.path))
            arrives.fulfill()
        }
        var result: (status: Int32, log: String)?
        DispatchQueue.global().async { [self] in
            result = try? secondCopy(arguments, in: directory)
            ends.fulfill()
        }
        wait(for: [ends], timeout: 60)
        wait(for: [arrives], timeout: count == 0 ? 1 : 30)
        return try XCTUnwrap(result)
    }

    func testASecondStartHandsOverExactlyTheFilesItNames() throws {
        let first = try firstCopy()
        let one = try make("one.txt"), two = try make("sub/two three.png"), newline = try make(Self.lineBreakName), folderPath = work.appendingPathComponent("a folder").path
        try FileManager.default.createDirectory(atPath: folderPath, withIntermediateDirectories: true)
        let second = try start(["--share", "one.txt", "sub/two three.png", Self.lineBreakName, "a folder", "missing.txt"], takes: 1)
        XCTAssertEqual(second.status, 0, second.log)
        XCTAssertEqual(shared, [[one, two, newline, folderPath]])
        XCTAssertEqual(links, [])
        withExtendedLifetime(first) {}
    }

    func testTheRunningCopyGetsTheFolderOfTheSecondStartNotItsOwn() throws {
        let first = try firstCopy(), other = folder.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: other.appendingPathComponent("here.txt"))
        let second = try start(["--share", "here.txt"], in: other)
        XCTAssertEqual(second.status, 0, second.log)
        XCTAssertEqual(shared, [[other.appendingPathComponent("here.txt").path]])
        withExtendedLifetime(first) {}
    }

    func testALinkNeverTravelsAsAFile() throws {
        let first = try firstCopy(), file = try make("real.txt")
        _ = try make("tg:resolve")
        for arguments in [["--share", "tg://resolve?domain=a"], ["--share", "tg:resolve"], ["--share", "TG://msg", "https://t.me/a", "file:///etc/passwd"]] {
            let second = try start(arguments, takes: 0)
            XCTAssertEqual(second.status, 1, "\(arguments): \(second.log)")
            XCTAssertTrue(second.log.contains("is a link, not a file"), second.log)
        }
        let mixed = try start(["--share", "tg://resolve?domain=a", "real.txt"])
        XCTAssertEqual(mixed.status, 0, mixed.log)
        XCTAssertTrue(mixed.log.contains("is a link, not a file"), mixed.log)
        XCTAssertEqual(shared, [[file]])
        XCTAssertEqual(links, [])
        withExtendedLifetime(first) {}
    }

    func testALinkOfTheDesktopStaysALinkWhenFilesComeAlong() throws {
        let first = try firstCopy(), file = try make("real.txt")
        let second = try start(["tg://resolve?domain=a"], takes: 0)
        XCTAssertEqual(second.status, 0, second.log)
        XCTAssertEqual(shared, [])
        let marked = try start(["--", "tg://resolve?domain=a"], takes: 0)
        XCTAssertEqual(marked.status, 0, marked.log)
        let option = try start(["--", "--share", file], takes: 0)
        XCTAssertEqual(option.status, 0, option.log)
        XCTAssertEqual(shared, [])
        XCTAssertEqual(links, [["tg://resolve?domain=a"], ["tg://resolve?domain=a"], []])
        withExtendedLifetime(first) {}
    }

    func testAListThatIsTooLongIsAnsweredAndNothingArrives() throws {
        let first = try firstCopy()
        let names = try (0 ..< 40).map { try make(String(repeating: "n", count: 200) + String($0) + ".txt") }
        XCTAssertGreaterThan(names.joined(separator: "\0").utf8.count * 9, PlatformShareMessage.byteLimit)
        let arguments = ["--share"] + Array(repeating: names, count: 9).flatMap { $0 }
        let second = try start(arguments, takes: 0)
        XCTAssertEqual(second.status, 1, second.log)
        XCTAssertTrue(second.log.contains("Too many files to hand over at once"), second.log)
        XCTAssertEqual(shared, [])
        let fitting = try start(["--share"] + names.prefix(20), takes: 1)
        XCTAssertEqual(fitting.status, 0, fitting.log)
        XCTAssertEqual(shared, [Array(names.prefix(20))])
        withExtendedLifetime(first) {}
    }

    func testWithoutAFileTheSecondStartSaysSoAndSendsNothing() throws {
        let first = try firstCopy()
        for arguments in [["--share"], ["--share", "missing.txt"], ["--share", ""]] {
            let second = try start(arguments, takes: 0)
            XCTAssertEqual(second.status, 1, "\(arguments): \(second.log)")
            XCTAssertTrue(second.log.contains("No file to share"), second.log)
        }
        XCTAssertEqual(shared, [])
        withExtendedLifetime(first) {}
    }

    func testTheFirstStartKeepsItsFilesAndACopyThatDoesNotAnswerIsAnError() throws {
        let file = try make("real.txt")
        XCTAssertFalse(try TelegramStart.handOver(files: [file], to: root), "nobody runs: this start takes the files itself")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), ["lock"], "the folder is left as it was found")
        let lock = try XCTUnwrap(PlatformFileLock.hold(root.appendingPathComponent("lock").path))
        XCTAssertThrowsError(try TelegramStart.handOver(files: [file], to: root)) { XCTAssertTrue($0 is StartAccounts.AlreadyRunning, "\($0)") }
        withExtendedLifetime(lock) {}
    }

    func testOnlyWhatThePersonNamedAfterTheOptionIsTaken() {
        func take(_ arguments: String...) -> (rest: [String], files: [String]?) {
            var rest = arguments
            let files = TelegramStart.takeShare(from: &rest)
            return (rest, files)
        }
        XCTAssertTrue(take("--day", "--share", "a", "--b", "tg://c").files == ["a", "--b", "tg://c"])
        XCTAssertEqual(take("--day", "--share", "a").rest, ["--day"])
        XCTAssertTrue(take("--share", "--", "-x").files == ["-x"])
        XCTAssertTrue(take("--share").files == [])
        XCTAssertTrue(take(root.path, "b").files == [root.path, "b"], "files that were dropped on the program")
        XCTAssertNil(take("--day", "a").files)
        XCTAssertNil(take("--", "--share", "a").files, "after the mark of the desktop everything is data")
        XCTAssertEqual(take("--", "--share", "a").rest, ["--", "--share", "a"])
        XCTAssertNil(take("--day", "--", "x", "--share").files)
    }

    private func received(_ share: StartShare, _ lists: [String]..., settles: Int? = nil) {
        for list in lists { share.receive(list) }
        let end = Date(timeIntervalSinceNow: 10)
        while Date() < end, share.waitingLists < (settles ?? lists.count) { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
    }

    func testFilesThatCameBeforeTheWindowIsReadyWaitForIt() throws {
        let a = try make("a.txt"), b = try make("b.txt")
        var activated = 0, warnings: [String] = [], got: [[String]] = []
        let share = StartShare(warn: { warnings.append($0) }, activate: { activated += 1 })
        received(share, [a, "/no/such/file"], [b])
        XCTAssertTrue(share.isWaiting)
        XCTAssertEqual(activated, 2)
        XCTAssertEqual(warnings, ["Not shared: /no/such/file does not exist"])
        share.connect { got.append($0.map(\.path)) }
        XCTAssertEqual(Set(got), [[a], [b]], "two lists may be looked at in either order")
        XCTAssertEqual(got.count, 2)
        XCTAssertFalse(share.isWaiting)
        share.receive(["/no/such/file"])
        share.receive([a])
        let end = Date(timeIntervalSinceNow: 10)
        while Date() < end, got.count < 3 { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(got.last, [a])
        XCTAssertEqual(got.count, 3)
        XCTAssertEqual(activated, 3, "a list without a file doesn't bring the window forward")
    }

    func testTheMenusOfTheSystemAreOfferedOnlyWhenSomethingTakesTheFiles() {
        let share = StartShare(warn: { _ in }, activate: {})
        var written = 0
        share.whenConnected { written += 1 }
        XCTAssertEqual(written, 0, "nothing takes the files: a menu entry would do nothing")
        XCTAssertFalse(share.isConnected)
        share.connect { _ in }
        XCTAssertTrue(share.isConnected)
        share.whenConnected { written += 1 }
        XCTAssertEqual(written, 1)
    }

    func testListsThatNobodyTakesAreKeptOnlyUpToTheLimit() throws {
        let a = try make("a.txt")
        var warnings: [String] = []
        let share = StartShare(warn: { warnings.append($0) }, activate: {})
        for _ in 0 ..< StartShare.waitingLimit + 3 { share.receive([a]) }
        let end = Date(timeIntervalSinceNow: 10)
        while Date() < end, warnings.count < 3 { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(share.waitingLists, StartShare.waitingLimit)
        XCTAssertEqual(warnings.count, 3)
        XCTAssertTrue(warnings.allSatisfy { $0.contains("the oldest was dropped") }, "\(warnings)")
    }

    func testAPathThatDoesNotAnswerFreezesNothingAndIsGivenUp() throws {
        let a = try make("a.txt"), stuck = DispatchSemaphore(value: 0), hanging = work.appendingPathComponent("on-a-dead-drive").path
        defer { stuck.signal() }
        var warnings: [String] = [], got: [[String]] = []
        let share = StartShare(warn: { warnings.append($0) }, activate: {}, inspect: { $0 == hanging ? (stuck.wait(timeout: .now() + 30) == .success ? nil : "never") : StartShare.problem($0) }, within: 0.5)
        share.connect { got.append($0.map(\.path)) }
        let begin = Date()
        share.receive([hanging, a])
        XCTAssertLessThan(Date().timeIntervalSince(begin), 0.2, "receive must not wait for the paths")
        let end = Date(timeIntervalSinceNow: 10)
        while Date() < end, got.isEmpty { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(got, [[a]])
        XCTAssertGreaterThan(Date().timeIntervalSince(begin), 0.4, "the time to answer is waited for")
        XCTAssertEqual(warnings, ["Not shared: \(hanging) did not answer in time"])
    }

    func testOnlyTheFirstFilesOfAVeryLongListAreLookedAt() throws {
        let a = try make("a.txt")
        var warnings: [String] = [], got: [[String]] = []
        let share = StartShare(warn: { warnings.append($0) }, activate: {})
        share.connect { got.append($0.map(\.path)) }
        share.receive(Array(repeating: a, count: StartShare.pathLimit + 5))
        let end = Date(timeIntervalSinceNow: 20)
        while Date() < end, got.isEmpty { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(got.first?.count, StartShare.pathLimit)
        XCTAssertEqual(warnings, ["Not shared: only the first \(StartShare.pathLimit) of \(StartShare.pathLimit + 5) files are taken"])
    }

    #if !os(Windows)
    func testOnlyAnAbsolutePathThatCanBeReadIsAFile() throws {
        #if !os(Windows)
        XCTAssertEqual(StartShare.problem("/dev/null"), "/dev/null is neither a file nor a folder")
        #endif
        let file = try make("ok.txt"), unreadable = try make("locked.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: unreadable) }
        let result = StartShare.readable([file, "relative.txt", "tg://resolve?domain=a", work.path, work.appendingPathComponent("gone").path] + (getuid() == 0 ? [] : [unreadable]))
        XCTAssertEqual(result.urls.map(\.path), [file, work.path])
        XCTAssertEqual(result.problems.count, getuid() == 0 ? 3 : 4, "\(result.problems)")
    }
    #endif
}
