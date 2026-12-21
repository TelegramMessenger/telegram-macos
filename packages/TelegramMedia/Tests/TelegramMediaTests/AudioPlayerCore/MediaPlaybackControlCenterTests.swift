import AppKit
import MediaPlayer
import MediaPlayerCore
import XCTest
@testable import TelegramMedia

final class MediaPlaybackControlCenterTests: XCTestCase {
    private var owners: [MediaPlaybackControlCenter] = []
    private var center: MPNowPlayingInfoCenter { .default() }
    private var cmds: MPRemoteCommandCenter { .shared() }
    private var title: String? { center.nowPlayingInfo?[MPMediaItemPropertyTitle] as? String }
    private var rate: Double? { center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? Double }
    private var elapsed: Double? { center.nowPlayingInfo?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double }
    private var duration: Double? { center.nowPlayingInfo?[MPMediaItemPropertyPlaybackDuration] as? Double }

    override func setUp() { super.setUp(); XCTAssertTrue(Thread.isMainThread); _ = NSApplication.shared }
    override func tearDown() { owners.forEach { $0.clearNowPlaying() }; owners.removeAll(); super.tearDown() }

    private func owner() -> MediaPlaybackControlCenter { let o = MediaPlaybackControlCenter(); owners.append(o); return o }
    private func status(_ playback: MediaPlayerPlaybackStatus = .playing, ts: Double = 12, dur: Double = 60, rate: Double = 1.5, vol: Float = 1) -> MediaPlayerStatus {
        MediaPlayerStatus(generationTimestamp: 0, duration: dur, dimensions: CGSize(width: 96, height: 64), timestamp: ts, baseRate: rate, volume: vol, seekId: 0, status: playback)
    }
    private func activate(_ o: MediaPlaybackControlCenter, title: String = "Video") {
        o.activate(); o.updateControlsAvaiability(nextEnabled: false, prevEnabled: false, seekEnabled: false); o.setupNowPlaying(videoTitle: title, status: status())
    }
    private func toggle(_ o: MediaPlaybackControlCenter, gen: UUID? = nil) -> MPRemoteCommandHandlerStatus {
        o.performCommand(generation: gen ?? o.commandGeneration) { $0.togglePlayPause() }
    }

    func testUnselectedVideoAndNativeMetadataPublication() {
        activate(owner(), title: "Selected")
        XCTAssertEqual(center.nowPlayingInfo?[MPNowPlayingInfoPropertyMediaType] as? UInt, MPNowPlayingInfoMediaType.video.rawValue)
        XCTAssertEqual(duration, 60); XCTAssertEqual(elapsed, 12); XCTAssertEqual(rate, 1.5); XCTAssertEqual(center.playbackState, .playing)
        XCTAssertTrue(cmds.playCommand.isEnabled && cmds.pauseCommand.isEnabled && cmds.togglePlayPauseCommand.isEnabled)
        XCTAssertFalse(cmds.nextTrackCommand.isEnabled || cmds.previousTrackCommand.isEnabled || cmds.changePlaybackPositionCommand.isEnabled)
        let preloaded = owner(); var invoked = false
        preloaded.togglePlayPause = { invoked = true; return true }
        preloaded.setupNowPlaying(videoTitle: "Preloaded", status: status())
        XCTAssertEqual(toggle(preloaded), .commandFailed); XCTAssertFalse(invoked); XCTAssertEqual(title, "Selected")
    }

    func testPauseResumeOwnershipAndReplacementIsolation() {
        let video = owner(); activate(video, title: "Previous")
        var calls: [String] = []
        video.pause = { calls.append("pause"); return true }
        video.play = { calls.append("play"); return true }
        video.togglePlayPause = { calls.append("oldToggle"); return true }
        let oldGen = video.commandGeneration
        XCTAssertEqual(video.performCommand(generation: oldGen) { $0.pause() }, .success)
        video.setupNowPlaying(videoTitle: "Previous", status: status(.paused))
        XCTAssertEqual(center.playbackState, .paused); XCTAssertEqual(rate, 0)
        XCTAssertEqual(video.performCommand(generation: oldGen) { $0.play() }, .success)
        XCTAssertEqual(calls, ["pause", "play"])

        let current = owner(); var currentCalls = 0
        current.togglePlayPause = { currentCalls += 1; return true }
        activate(current, title: "Current")
        video.setupNowPlaying(videoTitle: "Late status", status: status(.paused))
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: true)
        video.clearNowPlaying()
        XCTAssertEqual(toggle(video, gen: oldGen), .commandFailed); XCTAssertEqual(toggle(current), .success)
        XCTAssertEqual(calls, ["pause", "play"]); XCTAssertEqual(currentCalls, 1)
        XCTAssertEqual(title, "Current"); XCTAssertEqual(center.playbackState, .playing); XCTAssertFalse(cmds.nextTrackCommand.isEnabled)
    }

    func testAudioRestorationLifecycleAndCommandAvailability() {
        let audio = owner(); var playCalls = 0, restored = 0
        audio.play = { playCalls += 1; return true }
        audio.restoreNowPlaying = { [weak audio] in
            guard let audio else { return false }
            restored += 1
            audio.setupNowPlaying(videoTitle: "Paused audio", status: self.status(.paused))
            audio.updateControlsAvaiability(nextEnabled: true, prevEnabled: false)
            return true
        }
        activate(audio, title: "Paused audio")
        audio.updateControlsAvaiability(nextEnabled: true, prevEnabled: true)
        audio.setupNowPlaying(videoTitle: "Paused audio", status: status(.paused))

        let first = owner(), second = owner()
        activate(first); activate(second)
        first.clearNowPlaying(); XCTAssertEqual(restored, 0)
        second.clearNowPlaying()
        XCTAssertEqual(restored, 1); XCTAssertEqual(playCalls, 0)
        XCTAssertEqual(center.playbackState, .paused); XCTAssertEqual(title, "Paused audio")
        XCTAssertTrue(cmds.nextTrackCommand.isEnabled && !cmds.previousTrackCommand.isEnabled && cmds.changePlaybackPositionCommand.isEnabled)
        XCTAssertEqual(audio.performCommand(generation: audio.commandGeneration) { $0.play() }, .success); XCTAssertEqual(playCalls, 1)

        var ephemeral: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        activate(ephemeral!); ephemeral = nil
        XCTAssertEqual(restored, 2); XCTAssertEqual(center.playbackState, .paused); XCTAssertEqual(title, "Paused audio")

        let manual = owner(); activate(manual); manual.clearNowPlaying()
        audio.activate(); audio.updateControlsAvaiability(nextEnabled: true, prevEnabled: false)
        audio.setupNowPlaying(videoTitle: "Restored owner", status: status())
        XCTAssertTrue(cmds.nextTrackCommand.isEnabled && !cmds.previousTrackCommand.isEnabled && cmds.changePlaybackPositionCommand.isEnabled)
        XCTAssertEqual(title, "Restored owner")
    }

    func testRestorationSkippedWhenBackgroundAudioClearedOrUnavailable() {
        let audio = owner(); var restored = false
        audio.restoreNowPlaying = { restored = true; return true }
        activate(audio); let video = owner(); activate(video)
        audio.clearNowPlaying(); XCTAssertEqual(center.playbackState, .playing)
        video.clearNowPlaying(); XCTAssertFalse(restored); XCTAssertNil(center.nowPlayingInfo)

        let unavailable = owner(); unavailable.restoreNowPlaying = { false }
        activate(unavailable); let v2 = owner(); activate(v2); v2.clearNowPlaying()
        XCTAssertNil(center.nowPlayingInfo)
        XCTAssertEqual(unavailable.performCommand(generation: unavailable.commandGeneration) { $0.play() }, .commandFailed)
    }

    func testGenerationReactivationClearingAndDeinit() {
        let first = owner(); activate(first); let gen1 = first.commandGeneration
        activate(first); XCTAssertEqual(first.commandGeneration, gen1)
        var calls = 0; first.togglePlayPause = { calls += 1; return true }
        XCTAssertEqual(toggle(first, gen: gen1), .success); XCTAssertEqual(calls, 1)

        activate(owner()); activate(first)
        XCTAssertNotEqual(first.commandGeneration, gen1)
        XCTAssertEqual(toggle(first, gen: gen1), .commandFailed); XCTAssertEqual(calls, 1)
        XCTAssertEqual(toggle(first), .success); XCTAssertEqual(calls, 2)

        let gen2 = first.commandGeneration
        first.clearNowPlaying(); first.setupNowPlaying(videoTitle: "Late update", status: status())
        XCTAssertEqual(toggle(first, gen: gen2), .commandFailed); XCTAssertEqual(calls, 2)
        XCTAssertNil(center.nowPlayingInfo); XCTAssertEqual(center.playbackState, .stopped)

        var previous: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        activate(previous!, title: "Previous")
        let current = owner(); activate(current, title: "Current"); previous = nil
        XCTAssertEqual(title, "Current"); XCTAssertEqual(center.playbackState, .playing); current.clearNowPlaying()

        var transient: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        weak var weakOwner = transient; activate(transient!); transient = nil
        XCTAssertNil(weakOwner); XCTAssertNil(center.nowPlayingInfo); XCTAssertEqual(center.playbackState, .stopped)
    }

    func testBufferingMutedClampingBackgroundDispatchAndSeekHelpers() {
        let video = owner(); activate(video)
        XCTAssertEqual(toggle(video), .commandFailed)
        video.setupNowPlaying(videoTitle: "Video", status: status(.buffering(initial: true, whilePlaying: true)))
        XCTAssertEqual(center.playbackState, .playing); XCTAssertEqual(rate, 0)
        video.setupNowPlaying(videoTitle: "Video", status: status(.buffering(initial: false, whilePlaying: false)))
        XCTAssertEqual(center.playbackState, .paused)

        video.setupNowPlaying(videoTitle: "Muted", status: status(vol: 0))
        video.togglePlayPause = { XCTAssertTrue(Thread.isMainThread); return true }
        XCTAssertEqual(toggle(video), .success); XCTAssertEqual(center.playbackState, .playing)

        for (ts, dur, r) in [(Double.nan, Double.infinity, Double.nan), (-5, -10, -2)] {
            video.setupNowPlaying(videoTitle: "Video", status: status(ts: ts, dur: dur, rate: r))
            XCTAssertEqual([duration, elapsed, rate], [0, 0, 0])
        }
        video.setupNowPlaying(videoTitle: "Video", status: status(ts: 100, dur: 60)); XCTAssertEqual(elapsed, 60)

        let gen = video.commandGeneration; let done = expectation(description: "command")
        DispatchQueue.global().async { XCTAssertEqual(self.toggle(video, gen: gen), .success); done.fulfill() }
        wait(for: [done], timeout: 5)

        let sought = apItemStatusAfterSeek(MediaPlayerStatus(generationTimestamp: 100, duration: 100, dimensions: .zero, timestamp: 10, baseRate: 1, volume: 1, seekId: 2, status: .playing), progress: 0.5)
        XCTAssertEqual(sought.timestamp, 50, accuracy: 0.001); XCTAssertEqual(sought.generationTimestamp, 0)
        XCTAssertEqual([apItemProgress(timestamp: 5, duration: 0), apItemProgress(timestamp: 0, duration: 0), apItemProgress(timestamp: 30, duration: 60)], [0, 0, 0.5])
    }

    func testSteadyPlaybackTicksSkipRedundantNowPlayingAndControlsWrites() {
        var clock = 100.0; let video = owner(); video.now = { clock }; video.activate()
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: false, seekEnabled: true)
        video.setupNowPlaying(videoTitle: "Clip", status: status(.playing, ts: 10, dur: 120, rate: 1))
        XCTAssertEqual([video.nowPlayingPublishCount, video.controlsUpdateCount], [1, 1])
        for step in 1 ... 20 {
            clock = 100.0 + Double(step) * 0.1
            video.setupNowPlaying(videoTitle: "Clip", status: status(.playing, ts: 10 + Double(step) * 0.1, dur: 120, rate: 1))
            video.updateControlsAvaiability(nextEnabled: true, prevEnabled: false, seekEnabled: true)
        }
        XCTAssertEqual([video.nowPlayingPublishCount, video.controlsUpdateCount], [1, 1])
        video.setupNowPlaying(videoTitle: "Clip", status: status(.playing, ts: 45, dur: 120, rate: 1))
        XCTAssertEqual(video.nowPlayingPublishCount, 2); XCTAssertEqual(elapsed, 45)
        video.setupNowPlaying(videoTitle: "Clip", status: status(.paused, ts: 45, dur: 120, rate: 1))
        XCTAssertEqual(video.nowPlayingPublishCount, 3); XCTAssertEqual(center.playbackState, .paused)
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: true, seekEnabled: true)
        XCTAssertEqual(video.controlsUpdateCount, 2); XCTAssertTrue(cmds.previousTrackCommand.isEnabled)
    }
}
