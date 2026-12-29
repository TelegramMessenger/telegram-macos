import Foundation
import PlatformServices
import TelegramLinks
@testable import TelegramStart
import XCTest

final class StartLinksTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws { folder = try newFolder() }

    private func startAgain(_ links: [String], files: [String] = [], expecting expected: Error.Type? = nil, while work: () -> Void = {}) {
        let ends = expectation(description: "the second start ends as it should"), begins = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { [folder = folder!] in
            begins.signal()
            defer { ends.fulfill() }
            do {
                let held = try StartLinks.hold(folder, links: links, files: files, openLinks: { _ in XCTFail("wrong copy") }, warn: { XCTFail($0) })
                XCTAssertNil(expected)
                XCTAssertNotNil(held.listener)
            } catch { XCTAssertTrue(type(of: error) == expected, "\(error)") }
        }
        begins.wait()
        work()
        wait(for: [ends], timeout: 10)
    }

    private func take(_ arguments: [String], _ parse: (inout [String]) -> [String] = TelegramStart.takeLinks) -> [[String]] {
        var rest = arguments
        return [parse(&rest), rest]
    }

    func testASecondStartAsksTheFirstToShowItsWindowWithOrWithoutALink() throws {
        var opened: [[String]] = [], shown = 0, arrives: XCTestExpectation?
        let first = try StartLinks.hold(folder, links: ["tg://own"], openLinks: { opened.append($0); arrives?.fulfill() }, shown: { shown += 1 }, warn: { XCTFail($0) })
        for links in [[], ["tg://resolve?domain=a"]] {
            let arrived = expectation(description: "the hand-over arrives")
            arrives = arrived
            startAgain(links, expecting: TelegramStart.LinksHandedOver.self) { if links.isEmpty { Thread.sleep(forTimeInterval: 3) } }
            wait(for: [arrived], timeout: 10)
        }
        XCTAssertEqual(opened, [[], ["tg://resolve?domain=a"]])
        XCTAssertEqual(shown, 2)
        withExtendedLifetime(first) {}
    }

    func testAFolderThatCannotBeUsedIsNamedAndOtherFailuresStayAsTheyAre() throws {
        let place = folder.appendingPathComponent("taken")
        try Data().write(to: place)
        var logged: [String] = []
        for open in [{ try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true) }, { _ = try StartLinks.hold(place, links: [], openLinks: { _ in }, warn: { _ in }) }] {
            XCTAssertThrowsError(try StartAccounts.opening(place, warn: { logged.append($0) }, open)) { XCTAssertTrue(StartFailure($0).info.contains(place.path), "\($0)") }
        }
        XCTAssertEqual(logged.count, 2, "\(logged)")
        XCTAssertThrowsError(try StartAccounts.opening(place, warn: { XCTFail($0) }) { throw CocoaError(.propertyListReadCorrupt) }) { XCTAssertTrue($0 is CocoaError) }
    }

    func testWithoutAnAnswerTheSecondStartStopsAndLeavesTheFolderAlone() throws {
        let lock = try PlatformFileLock.hold(folder.appendingPathComponent("lock").path)
        startAgain(["tg://a"], expecting: StartAccounts.AlreadyRunning.self)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["lock"])
        withExtendedLifetime(lock) {}
    }

    func testTheSecondStartTakesOverWhenTheFirstQuits() throws {
        var requests = [(links: ["tg://a"], files: [String]())]
        #if os(Windows)
        requests.append((links: [], files: [folder.path]))
        #endif
        let path = folder.appendingPathComponent("lock").path
        for (links, files) in requests {
            var lock = try PlatformFileLock.hold(path)
            XCTAssertNotNil(lock)
            startAgain(links, files: files) {
                Thread.sleep(forTimeInterval: 0.3)
                lock = nil
            }
        }
    }

    func testAStartMakesTheProgramOpenTelegramLinksButNotWithTheSampleAccount() throws {
        let entry = folder.appendingPathComponent("applications/org.telegram.LinkHandler.tg.desktop"), list = folder.appendingPathComponent("mimeapps.list")
        func run(_ options: String...) throws {
            let arguments = ["--root", folder.appendingPathComponent("root\(options.count)").path, "--wait", "1", "--shot", folder.appendingPathComponent("shot.png").path]
            let program = telegram(arguments + options, home: folder, ["XDG_DATA_DIRS": folder.path])
            let log = try finish(program)
            XCTAssertEqual(program.terminationStatus, 0, log)
        }
        try run("--sample", folder.path)
        XCTAssertEqual([entry.path, list.path].filter(FileManager.default.fileExists), [])
        try run()
        XCTAssertTrue(try String(contentsOf: entry, encoding: .utf8).contains("/Telegram %u\n"))
        let written = try String(contentsOf: list, encoding: .utf8)
        XCTAssertTrue(written.contains("[Default Applications]\nx-scheme-handler/tg=org.telegram.LinkHandler.tg.desktop;\n"), written)
        try run()
        XCTAssertEqual(try String(contentsOf: list, encoding: .utf8), written)
    }

    func testATakenWebAddressOpensAsATelegramLink() {
        for address in ["https://t.me/durov", "HTTP://Telegram.Me/durov", "https://telegram.dog/durov"] {
            guard case .followResolvedName(_, "durov", _, _, _) = parseInAppLink((take([address], TelegramStart.takeLinks)[0].first ?? "") as NSString, options: .init(hasContext: true, hasOpenInfo: true)) else { return XCTFail(address) }
        }
    }

    func testOnlyALinkToTelegramIsTaken() {
        XCTAssertEqual(take(["tg://resolve?domain=a"]), [["tg://resolve?domain=a"], []])
        XCTAssertEqual(take(["TG:resolve", "--wait", "1"]), [["TG:resolve"], ["--wait", "1"]])
        XCTAssertEqual(take(["--type", "tg://a"]), [[], ["--type", "tg://a"]])
        for address in ["https://t.me/a", "http://T.me/a", "https://telegram.me/a", "https://telegram.dog/a?b=c", "https://name.t.me"] {
            XCTAssertEqual(take([address, "--day"]), [[address], ["--day"]])
        }
        XCTAssertEqual(["https://t.me.example.org/a", "https://example.org/t.me", "t.me/a", "file://t.me/a"].map { take([$0])[0] }, [[], [], [], []])
        for arguments in [["tg"], []] { XCTAssertEqual(take(arguments), [[], arguments]) }
    }

    func testAnUpdateNeverTurnsTheTextAfterTheMarkIntoOptions() {
        let options = ["--root", "/own", "--day"], link = "tg://resolve?domain=a"
        XCTAssertEqual(TelegramStart.restartArguments(options + ["--", link, "--remove-data", "--root", "/other"], links: [link]), options)
        XCTAssertEqual(TelegramStart.restartArguments(["--", "--remove-data"], links: []), [])
        XCTAssertEqual(TelegramStart.restartArguments(options + ["--share", "/home/a.txt"], links: []), options)
        XCTAssertEqual(TelegramStart.restartArguments(options + [link], links: [link]), options)
    }

    func testTryAgainKeepsTheRequestSeparateFromTheOptions() {
        let options = ["--root", "/own"], link = "tg://settings", file = "/home/a b.txt"
        XCTAssertEqual(TelegramStart.retryArguments(options, links: [link], files: []), options + ["--", link])
        XCTAssertEqual(TelegramStart.retryArguments(options, links: [], files: [file]), options + ["--share", file])
        XCTAssertEqual(TelegramStart.retryArguments(options + ["--size", "1200x800"], links: [link], files: [file]), [link] + options + ["--size", "1200x800", "--share", file])
        XCTAssertEqual(TelegramStart.retryArguments(options, links: [], files: []), options)
    }

    func testNothingBehindTheMarkOfTheWindowsCommandIsAnOption() {
        func take(_ arguments: String...) -> [[String]] { self.take(arguments, TelegramStart.takeMarkedLinks) }
        XCTAssertEqual(take("--", "tg://resolve?domain=a"), [["tg://resolve?domain=a"], []])
        XCTAssertEqual(take("--day", "--", "TG:resolve"), [["TG:resolve"], ["--day"]])
        XCTAssertEqual(take("--", "https://t.me/a", "HTTP://Telegram.Dog/b", "http://telegram.me/c"), [["https://t.me/a", "HTTP://Telegram.Dog/b", "http://telegram.me/c"], []])
        XCTAssertEqual(take("--", "https://example.com/a", "/home/user/a"), [[], []])
        XCTAssertEqual(take("--day", "--", "--root", "/other", "--production"), [[], ["--day"]])
        XCTAssertEqual(take("tg://a", "--day"), [[], ["tg://a", "--day"]])
        XCTAssertEqual(take("--"), [[], []])
    }
}
