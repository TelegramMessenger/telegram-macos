import XCTest
@testable import AIAssistantUI

final class AIDuckDictationReporterTests: XCTestCase {
    private func state(_ x: CGFloat) -> AIDuckDictationReporter.State {
        AIDuckDictationReporter.State(shown: true, open: false, mouth: CGPoint(x: x, y: 0), screen: CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    func testAMoveWithinTheIntervalWaitsOnTheDefaultClock() {
        let reporter = AIDuckDictationReporter(send: { _ in true }, deliver: { _ in })
        reporter.update(self, state(1))
        reporter.update(self, state(5), now: ProcessInfo.processInfo.systemUptime + AIDuckDictationReporter.interval / 2)
        XCTAssertEqual(reporter.sent, state(1))
        reporter.update(self, state(9), now: ProcessInfo.processInfo.systemUptime + AIDuckDictationReporter.interval * 2)
        XCTAssertEqual(reporter.sent, state(9))
    }
}
