import Foundation
import PlatformServices
import TelegramLinks
@testable import TelegramStart
import XCTest

final class StartLinksTests: XCTestCase {
    private typealias Held = (lock: PlatformFileLock, listener: AnyObject?)

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("start-links-" + UUID().uuidString)
    private var opened: [[String]] = [], shown = 0, arrives: XCTestExpectation?

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func start(_ links: [String] = []) throws -> Held {
        try StartLinks.hold(folder, links: links, openLinks: { [unowned self] in opened.append($0); arrives?.fulfill() }, shown: { [unowned self] in shown += 1 }, warn: { XCTFail($0) })
    }

    private func startAgain(_ links: [String], while work: () -> Void = {}, isOver: @escaping (Result<Held, Error>) -> Bool) {
        let ends = expectation(description: "the second start ends as it should"), begins = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [folder] in
            begins.signal()
            if isOver(Result { try StartLinks.hold(folder, links: links, openLinks: { _ in XCTFail("wrong copy") }, warn: { XCTFail($0) }) }) { ends.fulfill() }
        }
        begins.wait()
        work()
        wait(for: [ends], timeout: 10)
    }

    private func isAlreadyRunning(_ result: Result<Held, Error>) -> Bool {
        if case let .failure(error) = result { return error is StartAccounts.AlreadyRunning }
        return false
    }

    private func isHandedOver(_ result: Result<Held, Error>) -> Bool {
        if case let .failure(error) = result { return error is TelegramStart.LinksHandedOver }
        return false
    }

    func testASecondStartAsksTheFirstToShowItsWindowWithOrWithoutALink() throws {
        let first = try start(["tg://own"])
        for links in [[], ["tg://resolve?domain=a"]] {
            let arrived = expectation(description: "the hand-over arrives")
            arrives = arrived
            startAgain(links, isOver: isHandedOver)
            wait(for: [arrived], timeout: 10)
        }
        XCTAssertEqual(opened, [[], ["tg://resolve?domain=a"]])
        XCTAssertEqual(shown, 2)
        withExtendedLifetime(first) {}
    }

    #if !os(Windows)
    func testAFolderThatCannotBeUsedIsNamedInTheFailureAndTheCauseIsLogged() throws {
        try XCTSkipIf(geteuid() == 0, "the owner can write to any folder")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path) }
        var logged: [String] = []
        XCTAssertThrowsError(try StartAccounts.opening(folder, warn: { logged.append($0) }) { try start() }) { error in
            XCTAssertTrue(error is StartAccounts.FolderUnavailable)
            XCTAssertTrue(StartFailure(error).info.contains(folder.path), StartFailure(error).info)
        }
        XCTAssertEqual(logged.count, 1, "\(logged)")
    }
    #endif

    func testWithoutAnAnswerTheSecondStartStopsAndLeavesTheFolderAlone() throws {
        let lock = try PlatformFileLock.hold(folder.appendingPathComponent("lock").path)
        startAgain(["tg://a"], isOver: isAlreadyRunning)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["lock"])
        withExtendedLifetime(lock) {}
    }

    func testTheSecondStartTakesOverWhenTheFirstQuits() throws {
        var lock = try PlatformFileLock.hold(folder.appendingPathComponent("lock").path)
        XCTAssertNotNil(lock)
        startAgain(["tg://a"], while: {
            Thread.sleep(forTimeInterval: 0.3)
            lock = nil
        }, isOver: { (try? $0.get())?.listener != nil })
    }

    func testAStartMakesTheProgramOpenTelegramLinks() throws {
        let entry = folder.appendingPathComponent("applications/org.telegram.LinkHandler.tg.desktop")
        let list = folder.appendingPathComponent("mimeapps.list")
        func run() throws {
            let program = Process()
            program.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram")
            program.arguments = ["--root", folder.appendingPathComponent("root").path, "--sample", folder.path, "--wait", "1", "--shot", folder.appendingPathComponent("shot.png").path]
            program.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path, "XDG_DATA_DIRS": folder.path]) { $1 }
            try program.run()
            program.waitUntilExit()
            XCTAssertEqual(program.terminationStatus, 0)
        }
        try run()
        XCTAssertTrue(try String(contentsOf: entry, encoding: .utf8).contains("/Telegram %u\n"))
        let written = try String(contentsOf: list, encoding: .utf8)
        XCTAssertTrue(written.contains("[Default Applications]\nx-scheme-handler/tg=org.telegram.LinkHandler.tg.desktop;\n"), written)
        try run()
        XCTAssertEqual(try String(contentsOf: list, encoding: .utf8), written)
    }

    func testATakenWebAddressOpensAsATelegramLink() {
        for address in ["https://t.me/durov", "HTTP://Telegram.Me/durov", "https://telegram.dog/durov"] {
            var arguments = [address]
            let links = TelegramStart.takeLinks(from: &arguments)
            guard let link = links.first, case let .followResolvedName(_, username, _, _, _) = parseInAppLink(link as NSString, options: .init(hasContext: true, hasOpenInfo: true)) else {
                XCTFail(address)
                continue
            }
            XCTAssertEqual(username, "durov")
        }
    }

    func testOnlyALinkToTelegramIsTaken() {
        func take(_ arguments: String...) -> [[String]] {
            var rest = arguments
            return [TelegramStart.takeLinks(from: &rest), rest]
        }
        XCTAssertEqual(take("tg://resolve?domain=a"), [["tg://resolve?domain=a"], []])
        XCTAssertEqual(take("TG:resolve", "--wait", "1"), [["TG:resolve"], ["--wait", "1"]])
        XCTAssertEqual(take("--type", "tg://a"), [[], ["--type", "tg://a"]])
        XCTAssertEqual(take("https://t.me/a", "--day"), [["https://t.me/a"], ["--day"]])
        XCTAssertEqual(["http://T.me/a", "https://telegram.me/a", "https://telegram.dog/a?b=c", "https://name.t.me"].map { take($0)[1] }, [[], [], [], []])
        XCTAssertEqual(["https://t.me.example.org/a", "https://example.org/t.me", "t.me/a", "file://t.me/a"].map { take($0)[0] }, [[], [], [], []])
        XCTAssertEqual(take("tg"), [[], ["tg"]])
        XCTAssertEqual(take(), [[], []])
    }

    func testAnUpdateNeverTurnsTheTextAfterTheMarkIntoOptions() {
        let options = ["--root", "/own", "--day"], link = "tg://resolve?domain=a"
        XCTAssertEqual(TelegramStart.restartArguments(options + ["--", link, "--remove-data", "--root", "/other"], links: [link]), options)
        XCTAssertEqual(TelegramStart.restartArguments(["--", "--remove-data"], links: []), [])
        XCTAssertEqual(TelegramStart.restartArguments(options + ["--share", "/home/a.txt"], links: []), options)
        XCTAssertEqual(TelegramStart.restartArguments(options + [link], links: [link]), options)
    }

    func testNothingBehindTheMarkOfTheWindowsCommandIsAnOption() {
        func take(_ arguments: String...) -> [[String]] {
            var rest = arguments
            return [TelegramStart.takeMarkedLinks(from: &rest), rest]
        }
        XCTAssertEqual(take("--", "tg://resolve?domain=a"), [["tg://resolve?domain=a"], []])
        XCTAssertEqual(take("--day", "--", "TG:resolve"), [["TG:resolve"], ["--day"]])
        XCTAssertEqual(take("--", "https://t.me/a", "HTTP://Telegram.Dog/b", "http://telegram.me/c"), [["https://t.me/a", "HTTP://Telegram.Dog/b", "http://telegram.me/c"], []])
        XCTAssertEqual(take("--", "https://example.com/a", "/home/user/a"), [[], []])
        XCTAssertEqual(take("--day", "--", "--root", "/other", "--production"), [[], ["--day"]])
        XCTAssertEqual(take("tg://a", "--day"), [[], ["tg://a", "--day"]])
        XCTAssertEqual(take("--"), [[], []])
    }
}
