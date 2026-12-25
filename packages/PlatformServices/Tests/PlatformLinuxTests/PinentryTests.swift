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

    private func ask(_ question: SecurityKeyQuestion? = nil, limit: TimeInterval = 10) throws -> [UInt8]? {
        let end = PlatformClock.now + limit
        let reply = try Pinentry(folders: ["relative", folder.path]).ask(question ?? self.question) {
            if PlatformClock.now >= end { throw SecurityKeyFailure.timedOut }
        }
        guard case let .accepted(answer) = reply else { return nil }
        return answer.bytes
    }

    private func assertFails(_ failure: SecurityKeyFailure, limit: TimeInterval = 10, line: UInt = #line) {
        XCTAssertThrowsError(try ask(limit: limit), line: line) { XCTAssertEqual($0 as? SecurityKeyFailure, failure, line: line) }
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
        try install(answering: "exec sleep 60")
        assertFails(.timedOut, limit: 0.3)
        let text = try String(contentsOf: folder.appendingPathComponent("log.pid"), encoding: .utf8)
        let program = try XCTUnwrap(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines))), end = PlatformClock.now + 5
        while kill(program, 0) == 0, PlatformClock.now < end { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertNotEqual(kill(program, 0), 0)
    }
}
#endif
