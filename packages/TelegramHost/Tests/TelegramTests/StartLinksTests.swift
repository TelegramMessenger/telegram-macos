import Foundation
import PlatformServices
@testable import TelegramStart
import XCTest

final class StartLinksTests: XCTestCase {
    private typealias Held = (lock: PlatformFileLock, listener: AnyObject?)

    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("start-links-" + UUID().uuidString)
    private var opened: [[String]] = [], arrives: XCTestExpectation?

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func start(_ links: [String] = []) throws -> Held {
        try StartLinks.hold(folder, links: links, openLinks: { [unowned self] in opened.append($0); arrives?.fulfill() }, warn: { XCTFail($0) })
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

    func testASecondStartHandsItsLinksOverAndStopsWithoutLinks() throws {
        let first = try start(["tg://own"])
        startAgain([], isOver: isAlreadyRunning)
        let link = expectation(description: "the link arrives")
        arrives = link
        startAgain(["tg://resolve?domain=a"]) {
            if case let .failure(error) = $0 { return error is TelegramStart.LinksHandedOver }
            return false
        }
        wait(for: [link], timeout: 10)
        XCTAssertEqual(opened, [["tg://resolve?domain=a"]])
        withExtendedLifetime(first) {}
    }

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

    func testOnlyALinkThatTheDesktopPassesIsTaken() {
        func take(_ arguments: String...) -> [[String]] {
            var rest = arguments
            return [TelegramStart.takeLinks(from: &rest), rest]
        }
        XCTAssertEqual(take("tg://resolve?domain=a"), [["tg://resolve?domain=a"], []])
        XCTAssertEqual(take("TG:resolve", "--wait", "1"), [["TG:resolve"], ["--wait", "1"]])
        XCTAssertEqual(take("--type", "tg://a"), [[], ["--type", "tg://a"]])
        XCTAssertEqual(take("https://t.me/a"), [[], ["https://t.me/a"]])
        XCTAssertEqual(take("tg"), [[], ["tg"]])
        XCTAssertEqual(take(), [[], []])
    }

    func testNothingBehindTheMarkOfTheWindowsCommandIsAnOption() {
        func take(_ arguments: String...) -> [[String]] {
            var rest = arguments
            return [TelegramStart.takeMarkedLinks(from: &rest), rest]
        }
        XCTAssertEqual(take("--", "tg://resolve?domain=a"), [["tg://resolve?domain=a"], []])
        XCTAssertEqual(take("--day", "--", "TG:resolve"), [["TG:resolve"], ["--day"]])
        XCTAssertEqual(take("--day", "--", "--root", "/other", "--production"), [[], ["--day"]])
        XCTAssertEqual(take("tg://a", "--day"), [[], ["tg://a", "--day"]])
        XCTAssertEqual(take("--"), [[], []])
    }
}
