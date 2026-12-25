import Foundation
import XCTest
@testable import GalleryPlayer

final class HLSNativePlayerSourceTests: XCTestCase {
    private var events: [String] = []

    private func makeSource() -> HLSNativePlayerSource {
        let source = HLSNativePlayerSource()
        source.onSeek = { self.events.append("seek \($0)") }
        source.onPlaybackState = { self.events.append("\($1 ? "play" : "pause") \($0)") }
        return source
    }

    private func report(_ states: [(position: Double, isPlaying: Bool)], to source: HLSNativePlayerSource) {
        states.forEach { source.updatePlaybackState(seekTimestamp: 0, position: $0.position, isPlaying: $0.isPlaying) }
    }

    private func delivered() -> [String] {
        let main = expectation(description: "the main queue is drained")
        DispatchQueue.main.async { main.fulfill() }
        wait(for: [main], timeout: 5)
        defer { events = [] }
        return events
    }

    func testThePositionIsReportedOnceItMovesAQuarterOfASecond() {
        let source = makeSource()
        report([(1, true), (1.1, true), (1.24, true), (1.25, true), (1.4, true), (1, true)], to: source)
        XCTAssertEqual(events, [])
        XCTAssertEqual(delivered(), ["play 1.0", "play 1.25", "play 1.0"])
    }

    func testAPauseAndASeekAreReportedAtOnce() {
        let source = makeSource()
        report([(1, true), (1, false), (1, false)], to: source)
        source.seek(id: 1, position: 1.1)
        report([(1.1, false)], to: source)
        XCTAssertEqual(delivered(), ["play 1.0", "pause 1.0", "seek 1.1", "pause 1.1"])
    }
}
