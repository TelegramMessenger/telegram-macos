import XCTest
import QuartzCore
import LoomCore
@testable import WalletUI

private struct LegacyAddressReveal {
    let startTime: Double
    let scrambleDuration: Double
    let speed: Double
    private var scramble = WalletRecipientAddressScramble()
    private var lastTime: Double?

    init(startTime: Double, scrambleDuration: Double, speed: Double) {
        self.startTime = startTime
        self.scrambleDuration = scrambleDuration
        self.speed = speed
        scramble.beginScramble()
    }

    var isFinished: Bool {
        return scramble.phase == .ready
    }

    var step: (tick: Int, reveal: Double) {
        let tick = Int(scramble.animationElapsed / walletRecipientScrambleFlipDuration)
        switch scramble.phase {
        case .loading: return (tick, -1)
        case .revealing: return (tick, scramble.revealElapsed / walletRecipientScrambleSweepDuration)
        case .ready: return (tick, 2)
        }
    }

    mutating func advance(to now: Double) {
        let delta = now - (lastTime ?? now)
        lastTime = now
        guard now >= startTime else {
            return
        }
        if scramble.phase == .loading, now - startTime >= scrambleDuration {
            scramble.beginReveal()
        }
        scramble.advance(by: delta * speed)
    }
}

@available(macOS 10.15, *)
final class WalletTransactionAddressScrambleTests: XCTestCase {
    private func step(_ milliseconds: Double, pace: Double) -> (phase: String, tick: Int, reveal: Double)? {
        guard case let .record(record) = WalletTransactionIntroLoom.scrambleIntro([.double(milliseconds), .double(pace)]) else {
            return nil
        }
        return (record["phase"]?.text ?? "", record["tick"]?.asInt ?? -1, record["reveal"]?.asDouble ?? -2)
    }

    func testClockFollowsTheLegacyRevealFrameByFrame() throws {
        let frame = 1.0 / 60.0
        for pace in [1.0, 0.72, 0.5] {
            let speed = WalletTransactionIntro.addressRevealSpeed / pace
            var legacy = LegacyAddressReveal(startTime: 100, scrambleDuration: WalletTransactionIntro.addressScrambleDuration * pace, speed: speed)
            legacy.advance(to: 100)
            var legacyFinish: Int?
            var clockFinish: Int?
            for index in 1 ... 240 {
                legacy.advance(to: 100 + Double(index) * frame)
                let now = try XCTUnwrap(step(Double(index) * frame * 1000, pace: pace))
                if legacyFinish == nil, legacy.isFinished {
                    legacyFinish = index
                }
                if clockFinish == nil, now.phase == "" {
                    clockFinish = index
                }
                guard !legacy.isFinished, now.phase == "reveal" else {
                    continue
                }
                XCTAssertLessThanOrEqual(abs(legacy.step.tick - now.tick), 1, "tick at frame \(index), pace \(pace)")
                if legacy.step.reveal >= 0, now.reveal >= 0 {
                    let lead = legacy.step.reveal - now.reveal
                    XCTAssertGreaterThanOrEqual(lead, -1e-9, "reveal at frame \(index), pace \(pace)")
                    XCTAssertLessThanOrEqual(lead, frame * speed / walletRecipientScrambleSweepDuration + 1e-9, "reveal at frame \(index), pace \(pace)")
                }
            }
            let legacyIndex = try XCTUnwrap(legacyFinish)
            let clockIndex = try XCTUnwrap(clockFinish)
            XCTAssertTrue((0 ... 1).contains(clockIndex - legacyIndex), "finish \(clockIndex) vs \(legacyIndex), pace \(pace)")
        }
    }

    func testClockScramblesEverythingWhileLoadingThenSweepsAndSettles() throws {
        let loading = try XCTUnwrap(step(0, pace: 1))
        XCTAssertEqual(loading.phase, "reveal")
        XCTAssertEqual(loading.reveal, -1)
        XCTAssertEqual(loading.tick, 0)
        let sweeping = try XCTUnwrap(step(WalletTransactionIntro.addressScrambleDuration * 1000 + 100, pace: 1))
        XCTAssertEqual(sweeping.phase, "reveal")
        XCTAssertGreaterThan(sweeping.reveal, 0)
        let settled = try XCTUnwrap(step(1000, pace: 1))
        XCTAssertEqual(settled.phase, "")
    }

    func testClockStretchesWithThePace() throws {
        let total = (WalletTransactionIntro.addressScrambleDuration + walletRecipientScrambleSettleDuration / WalletTransactionIntro.addressRevealSpeed) * 1000
        XCTAssertEqual(try XCTUnwrap(step(total * 0.99, pace: 1)).phase, "reveal")
        XCTAssertEqual(try XCTUnwrap(step(total * 1.01, pace: 1)).phase, "")
        XCTAssertEqual(try XCTUnwrap(step(total * 0.99 * 0.5, pace: 0.5)).phase, "reveal")
        XCTAssertEqual(try XCTUnwrap(step(total * 1.01 * 0.5, pace: 0.5)).phase, "")
    }

    func testScrambleIntroToleratesMissingArguments() {
        XCTAssertNotNil(step(-5, pace: 0))
        guard case .record = WalletTransactionIntroLoom.scrambleIntro([]) else {
            return XCTFail("a record is expected")
        }
    }

    private func phase(_ value: Value) -> String {
        guard case let .record(record) = value else {
            return ""
        }
        return record["phase"]?.text ?? ""
    }

    private func phase(_ host: WalletTransactionIntroLoom) -> String {
        return phase(host.record)
    }

    private func pause(_ seconds: Double) {
        let done = expectation(description: "pause")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
            done.fulfill()
        }
        wait(for: [done], timeout: seconds + 2)
    }

    private func makeHost() -> WalletTransactionIntroLoom {
        return WalletTransactionIntroLoom(intro: WalletOpenIntro(rollDuration: 1, minimumRollDuration: 0, duration: 1))
    }

    func testHostPublishesPhasesOnceEachAndLeavesTheRevealAtTheEnd() {
        let host = makeHost()
        host.prepareIntro()
        XCTAssertEqual(phase(host), "pending")
        host.playIntro(at: CACurrentMediaTime() + 0.05, pace: 1)
        XCTAssertEqual(phase(host), "roll")
        pause(0.2)
        XCTAssertEqual(phase(host), "reveal")
        pause(0.6)
        XCTAssertEqual(phase(host), "")
    }

    func testCancelledIntroNeverReveals() {
        let host = makeHost()
        host.prepareIntro()
        host.playIntro(at: CACurrentMediaTime() + 0.1, pace: 1)
        host.cancelIntro()
        pause(0.3)
        XCTAssertEqual(phase(host), "")
    }

    func testResubscribingCatchesUpAndRearmsTheEnd() {
        let host = makeHost()
        var phases: [String] = []
        let dispose = host.source { phases.append(self.phase($0)) }
        host.playIntro(at: CACurrentMediaTime() + 0.1, pace: 1)
        XCTAssertEqual(phases.last, "roll")
        dispose()
        pause(0.3)
        XCTAssertEqual(phase(host), "roll")
        phases = []
        let second = host.source { phases.append(self.phase($0)) }
        XCTAssertEqual(phases.first, "reveal")
        pause(0.5)
        XCTAssertEqual(phases.last, "")
        second()
    }
}
