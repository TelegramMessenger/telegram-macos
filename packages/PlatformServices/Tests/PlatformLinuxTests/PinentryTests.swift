#if os(Linux)
import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class PinentryTests: XCTestCase {
    private var folder: URL!
    private let question = SecurityKeyQuestion(command: "GETPIN", settings: ["SETDESC": "100 %\nBYE", "SETPROMPT": "PIN:"])

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private func install(_ name: String = "pinentry", answering answer: String, greeting: String = "echo OK") throws {
        let program = folder.appendingPathComponent(name), log = folder.appendingPathComponent("log").path
        try """
        #!/bin/sh
        echo $$ > '\(log).pid'
        \(greeting)
        while IFS= read -r line; do
            printf '%s\\n' "$line" >> '\(log)'
            case "$line" in
                GETPIN|CONFIRM) \(answer) ;;
                SETPROMPT*) echo 'ERR 536871187 Unknown IPC command <User defined source 1>' ;;
                *) echo '# a comment'; echo OK ;;
            esac
        done
        """.write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: program.path)
    }

    private func ask(_ question: SecurityKeyQuestion? = nil, until isOver: () -> Bool = { false }) throws -> [UInt8]? {
        let end = PlatformClock.now + 10
        let reply = try Pinentry(folders: ["relative", folder.path]).ask(question ?? self.question) {
            if isOver() || PlatformClock.now >= end { throw SecurityKeyFailure.timedOut }
        }
        guard case let .accepted(answer) = reply else { return nil }
        return answer.bytes
    }

    private func assertFails(_ failure: SecurityKeyFailure, until isOver: () -> Bool = { false }, line: UInt = #line) {
        XCTAssertThrowsError(try ask(until: isOver), line: line) { XCTAssertEqual($0 as? SecurityKeyFailure, failure, line: line) }
    }

    func testAsksForThePIN() throws {
        try install(answering: "echo 'S PASSWORD_FROM_CACHE'; echo 'D 12%2534%0a%C3'; echo 'D %a9 5%'; echo OK")
        XCTAssertEqual(try ask(), [UInt8]("12%34\n\u{e9} 5%".utf8))
        let lines = try String(contentsOf: folder.appendingPathComponent("log"), encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.sorted(), ["GETPIN", "SETDESC 100 %25%0ABYE", "SETPROMPT PIN:"])
        XCTAssertEqual(lines.last, "GETPIN")
    }

    func testReadsTheAnswerToAQuestion() throws {
        try install(answering: "echo OK")
        XCTAssertEqual(try ask(SecurityKeyQuestion(command: "CONFIRM", settings: [:])), [])
        try install(answering: "echo 'ERR 83886194 Not confirmed <Pinentry>'")
        XCTAssertNil(try ask(SecurityKeyQuestion(command: "CONFIRM", settings: [:])))
        try install(answering: "echo 'ERR 83886179 Operation cancelled <Pinentry>'")
        assertFails(.cancelled)
    }

    func testFailsWithoutAWorkingProgram() throws {
        assertFails(.noPINProgram)
        try install(answering: "echo 'ERR 83918950 Inappropriate ioctl for device <Pinentry>'")
        assertFails(.noPINProgram)
        try install(answering: "exit 0")
        assertFails(.noPINProgram)
        try install(answering: "", greeting: "exit 1")
        assertFails(.noPINProgram)
        try install(answering: "yes S")
        assertFails(.noPINProgram)
        try Data("text".utf8).write(to: folder.appendingPathComponent("pinentry"))
        assertFails(.noPINProgram)
    }

    func testFindsTheProgramOfADesktop() throws {
        try install("pinentry-gnome3", answering: "echo 'D 1234'; echo OK")
        XCTAssertEqual(try ask(), [UInt8]("1234".utf8))
        try install(answering: "echo 'D 5678'; echo OK")
        XCTAssertEqual(try ask(), [UInt8]("5678".utf8))
    }

    func testEndsTheProgramWhenTimeIsUp() throws {
        try install(answering: "sleep 60 & echo $! > '\(folder.appendingPathComponent("child").path)'; wait")
        wait(for: [failsOnAQueue(.timedOut) { self.identifier(in: "child") != nil }], timeout: 15)
        let end = PlatformClock.now + 5
        while try state(of: "log.pid") != nil || state(of: "child") == "S", PlatformClock.now < end { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertNil(try state(of: "log.pid"))
        XCTAssertNotEqual(try state(of: "child"), "S")
    }

    func testTheSessionCanEndTheProgram() throws {
        try install(answering: "exec sleep 60")
        let ended = failsOnAQueue(.noPINProgram), end = PlatformClock.now + 5
        while identifier(in: "log.pid") == nil, PlatformClock.now < end { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(kill(try XCTUnwrap(identifier(in: "log.pid")), SIGTERM), 0)
        wait(for: [ended], timeout: 15)
    }

    private func failsOnAQueue(_ failure: SecurityKeyFailure, until isOver: @escaping () -> Bool = { false }, line: UInt = #line) -> XCTestExpectation {
        let ended = expectation(description: "ended")
        DispatchQueue.global().async {
            let blocked = self.blockedSignals
            self.assertFails(failure, until: isOver, line: line)
            XCTAssertEqual(self.blockedSignals, blocked, line: line)
            ended.fulfill()
        }
        return ended
    }

    private var blockedSignals: String? {
        let status = try? String(contentsOfFile: "/proc/thread-self/status", encoding: .utf8)
        return status?.components(separatedBy: "\n").first { $0.hasPrefix("SigBlk") }
    }

    private func identifier(in file: String) -> Int32? {
        let text = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8)
        return text.flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private func state(of file: String) throws -> Character? {
        let program = try XCTUnwrap(identifier(in: file))
        return try? String(contentsOfFile: "/proc/\(program)/stat", encoding: .utf8).components(separatedBy: ") ").last?.first
    }
}
#endif
