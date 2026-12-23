@testable import ClientSecurity
import Foundation
import XCTest

final class ClientLockTests: XCTestCase {
    private let start = Date(timeIntervalSinceReferenceDate: 0)

    func testLocksOnceTheUserWasAwayForTheTimeout() {
        var autolock = ClientAutolock()
        for second in stride(from: 0.0, to: 300, by: 10) { XCTAssertFalse(autolock.expired(after: 300, idle: second, now: start + second)) }
        XCTAssertTrue(autolock.expired(after: 300, idle: 300, now: start + 300))
    }

    func testInputKeepsItOpen() {
        var autolock = ClientAutolock()
        for second in stride(from: 0.0, to: 3600, by: 10) { XCTAssertFalse(autolock.expired(after: 60, idle: 9, now: start + second)) }
    }

    func testLocksAfterTheMachineSlept() {
        var autolock = ClientAutolock()
        XCTAssertFalse(autolock.expired(after: 300, idle: 0, now: start))
        XCTAssertTrue(autolock.expired(after: 300, idle: 0, now: start + 301))
        autolock.restart()
        XCTAssertFalse(autolock.expired(after: 300, idle: 0, now: start + 9000))
    }

    func testDisabledTimeoutNeverLocks() {
        var autolock = ClientAutolock()
        for timeout in [nil, 0, -1] as [TimeInterval?] { XCTAssertFalse(autolock.expired(after: timeout, idle: 1_000_000, now: start)) }
    }

    func testLockingDismissesOpenDialogs() {
        let gate = ClientGate<String>()
        var answers: [String] = []
        gate.ask("delete chat?", by: .account) { answers.append("first " + $0) }
        gate.ask("log out?", by: .account) { answers.append("second " + $0) }
        XCTAssertEqual(gate.question, "delete chat?")
        gate.set(locked: true)
        XCTAssertNil(gate.question)
        XCTAssertNil(gate.next())
        XCTAssertEqual(answers, ["first cancel", "second cancel"])
    }

    func testAClosedAccountTakesOnlyItsOwnQuestionsAway() {
        let gate = ClientGate<String>()
        var answers: [String] = []
        gate.ask("delete chat?", by: .account) { answers.append($0) }
        gate.clear()
        XCTAssertNil(gate.question)
        gate.set(locked: true)
        gate.ask("erase everything?", by: .lock) { answers.append($0) }
        gate.clear()
        XCTAssertEqual(gate.question, "erase everything?")
        XCTAssertEqual(answers, [])
    }

    func testTheAccountCannotAskWhileLocked() {
        let gate = ClientGate<String>()
        var answers: [String] = []
        gate.ask("first", by: .account) { _ in gate.ask("from the answer", by: .account) { answers.append($0) } }
        gate.set(locked: true)
        gate.ask("message from Mira", by: .account) { answers.append($0) }
        XCTAssertNil(gate.question)
        XCTAssertEqual(answers, ["cancel", "cancel"])
        gate.ask("erase everything?", by: .lock) { answers.append($0) }
        XCTAssertEqual(gate.question, "erase everything?")
        gate.next()?("ok")
        XCTAssertEqual(answers.last, "ok")
        gate.set(locked: false)
        gate.ask("later", by: .account) { _ in }
        XCTAssertEqual(gate.question, "later")
    }

    func testAnswersArriveInOrder() {
        let gate = ClientGate<Int>()
        var answers: [String] = []
        for index in 0 ..< 3 { gate.ask(index, by: .account) { answers.append("\(index) \($0)") } }
        for value in ["ok", "third"] { gate.next()?(value) }
        XCTAssertEqual(answers, ["0 ok", "1 third"])
        XCTAssertEqual(gate.question, 2)
    }
}
