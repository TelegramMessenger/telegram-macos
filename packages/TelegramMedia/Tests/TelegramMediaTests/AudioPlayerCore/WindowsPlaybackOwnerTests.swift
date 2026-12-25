#if MEDIA_CONTROLS_ONLY
import Foundation
import MediaPlaybackControls
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsPlaybackOwnerTests: XCTestCase {
    private final class Host: WindowsMediaHost {
        var event: ((WindowsMediaEvent) -> Void)?
        var states: [WindowsMediaState] = []
        var clears = 0

        func apply(_ state: WindowsMediaState, changes: WindowsMediaChanges) -> Bool {
            states.append(state)
            return true
        }

        func clear() { clears += 1 }

        func observe(_ handler: @escaping (WindowsMediaEvent) -> Void) -> PlatformObservation {
            event = handler
            return PlatformBlockObservation { [weak self] in self?.event = nil }
        }
    }

    private func item(_ title: String, _ state: PlatformNowPlaying.State) -> PlatformNowPlaying {
        PlatformNowPlaying(title: title, kind: .audio, state: state, duration: 60, elapsed: 3,
                           rate: state == .playing ? 1 : 0)
    }

    func testReleasingPlaybackOwnerCancelsRefreshStillBeingScheduled() {
        let saved = Platform.current, host = Host(), owner = MediaPlaybackControlCenter()
        var onSchedule: (() -> Void)? = { owner.clearNowPlaying() }
        var scheduled = 0, cancelled = 0
        let controls = WindowsMediaControls(host: host, now: { 0 }) { delay, _ in
            XCTAssertEqual(delay, WindowsMediaControls.timelineInterval)
            scheduled += 1
            let action = onSchedule
            onSchedule = nil
            action?()
            return PlatformBlockObservation { cancelled += 1 }
        }
        Platform.install(Platform.headless(mediaControls: controls))
        defer { owner.clearNowPlaying(); Platform.install(saved) }

        owner.activate()
        owner.setupNowPlaying(item("Voice message", .playing))

        XCTAssertEqual(host.states.map(\.status), [.playing])
        XCTAssertEqual(host.clears, 1)
        XCTAssertEqual(scheduled, 1)
        XCTAssertEqual(cancelled, 1)
    }

    func testWindowsPauseQueuedForPreviousOwnerDoesNotPauseReplacement() {
        let saved = Platform.current, host = Host()
        let previous = MediaPlaybackControlCenter(), current = MediaPlaybackControlCenter()
        let controls = WindowsMediaControls(host: host, now: { 0 }) { _, _ in PlatformBlockObservation {} }
        Platform.install(Platform.headless(mediaControls: controls))
        defer { current.clearNowPlaying(); previous.clearNowPlaying(); Platform.install(saved) }
        var calls: [String] = []
        let paused = expectation(description: "Windows pause delivered to current owner")
        previous.pause = { calls.append("previous"); return true }
        let stopped = item("Voice message", .paused)
        current.pause = { [weak current] in
            calls.append("current")
            current?.setupNowPlaying(stopped)
            paused.fulfill()
            return true
        }

        previous.activate()
        previous.setupNowPlaying(item("Song", .playing))
        host.event?(.button(WindowsMediaButton.pause.rawValue))
        current.activate()
        current.setupNowPlaying(item("Voice message", .playing))
        host.event?(.button(WindowsMediaButton.pause.rawValue))
        wait(for: [paused], timeout: 2)

        XCTAssertEqual(calls, ["current"])
        XCTAssertEqual(host.states.last?.display.title, "Voice message")
        XCTAssertEqual(host.states.last?.status, .paused)
    }
}
#endif
