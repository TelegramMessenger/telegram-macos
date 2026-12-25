import Foundation
import PlatformServices
import XCTest
#if LOOM_PORTABLE
@testable import MediaPlaybackControls
#else
import MediaPlayerCore
@testable import TelegramMedia
#endif

final class MediaPlaybackControlCenterTests: XCTestCase {
    private final class SleepWorkspace: PlatformWorkspace {
        private let lock = NSLock()
        private var handlers: [UUID: (PlatformWorkspaceEvent, () -> Void)] = [:]

        func count(_ event: PlatformWorkspaceEvent) -> Int {
            lock.withLock { handlers.values.filter { $0.0 == event }.count }
        }

        func fire(_ event: PlatformWorkspaceEvent) {
            let list = lock.withLock { handlers.values.filter { $0.0 == event }.map(\.1) }
            list.forEach { $0() }
        }

        func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { nil }
        var frontmostApplication: PlatformRunningApplication? { nil }
        func open(_ url: URL) -> Bool { false }
        func open(_ urls: [URL], withApplicationAt application: URL) {}
        func openFile(_ path: String) -> Bool { false }
        func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { false }
        func activateFileViewerSelecting(_ urls: [URL]) {}
        func urlForApplication(withBundleIdentifier bundleIdentifier: String) -> URL? { nil }
        func urlForApplication(toOpen url: URL) -> URL? { nil }
        func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { nil }
        func iconImage(forFileExtension fileExtension: String, pixelSize: CGSize) -> PlatformImage? { nil }
        func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { completion?([:], nil) }
        func markDownloaded(_ file: URL) {}
        func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {}
        func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
            let id = UUID()
            lock.withLock { handlers[id] = (event, handler) }
            return PlatformBlockObservation { [weak self] in
                _ = self?.lock.withLock { self?.handlers.removeValue(forKey: id) }
            }
        }
    }

    private var owners: [MediaPlaybackControlCenter] = []
    private var previous: PlatformServicing!
    private var workspace: SleepWorkspace!
    private var center: MemoryMediaControls!
    private var title: String? { center.item?.title }
    private var rate: Double? { center.item?.rate }
    private var elapsed: Double? { center.item?.elapsed }
    private var duration: Double? { center.item?.duration }

    override func setUp() {
        super.setUp()
        XCTAssertTrue(Thread.isMainThread)
        previous = Platform.current
        workspace = SleepWorkspace()
        Platform.install(Platform.headless(windows: HeadlessWindows(), workspace: workspace))
        center = Platform.current.mediaControls as? MemoryMediaControls
    }

    override func tearDown() {
        owners.forEach { $0.clearNowPlaying() }
        owners.removeAll()
        Platform.install(previous)
        super.tearDown()
    }

    private func owner() -> MediaPlaybackControlCenter { let o = MediaPlaybackControlCenter(); owners.append(o); return o }
    #if !LOOM_PORTABLE
    private func status(_ playback: MediaPlayerPlaybackStatus = .playing, ts: Double = 12, dur: Double = 60, rate: Double = 1.5, vol: Float = 1) -> MediaPlayerStatus {
        MediaPlayerStatus(generationTimestamp: 0, duration: dur, dimensions: CGSize(width: 96, height: 64), timestamp: ts, baseRate: rate, volume: vol, seekId: 0, status: playback)
    }
    #endif
    private func update(_ owner: MediaPlaybackControlCenter, _ title: String, _ state: PlatformNowPlaying.State = .playing, ts: Double = 12, dur: Double = 60, rate: Double = 1.5) {
        #if LOOM_PORTABLE
        owner.setupNowPlaying(PlatformNowPlaying(title: title, kind: .video, state: state, duration: dur, elapsed: ts, rate: state == .playing ? rate : 0))
        #else
        owner.setupNowPlaying(videoTitle: title, status: status(state == .playing ? .playing : .paused, ts: ts, dur: dur, rate: rate))
        #endif
    }
    private func activate(_ o: MediaPlaybackControlCenter, title: String = "Video") {
        o.activate(); o.updateControlsAvaiability(nextEnabled: false, prevEnabled: false, seekEnabled: false); update(o, title)
    }
    private func toggle(_ o: MediaPlaybackControlCenter, gen: UUID? = nil) -> Bool {
        o.performCommand(generation: gen ?? o.commandGeneration) { $0.togglePlayPause() }
    }

    func testUnselectedVideoAndMetadataPublication() {
        activate(owner(), title: "Selected")
        XCTAssertEqual(center.item?.kind, .video)
        XCTAssertEqual(duration, 60); XCTAssertEqual(elapsed, 12); XCTAssertEqual(rate, 1.5); XCTAssertEqual(center.item?.state, .playing)
        XCTAssertEqual(center.available, [])
        let preloaded = owner(); var invoked = false
        preloaded.togglePlayPause = { invoked = true; return true }
        update(preloaded, "Preloaded")
        XCTAssertFalse(toggle(preloaded)); XCTAssertFalse(invoked); XCTAssertEqual(title, "Selected")
    }

    func testPauseResumeOwnershipAndReplacementIsolation() {
        let video = owner(); activate(video, title: "Previous")
        var calls: [String] = []
        video.pause = { calls.append("pause"); return true }
        video.play = { calls.append("play"); return true }
        video.togglePlayPause = { calls.append("oldToggle"); return true }
        let oldGen = video.commandGeneration
        XCTAssertTrue(video.performCommand(generation: oldGen) { $0.pause() })
        update(video, "Previous", .paused)
        XCTAssertEqual(center.item?.state, .paused); XCTAssertEqual(rate, 0)
        XCTAssertTrue(video.performCommand(generation: oldGen) { $0.play() })
        XCTAssertEqual(calls, ["pause", "play"])

        let current = owner(); var currentCalls = 0
        current.togglePlayPause = { currentCalls += 1; return true }
        activate(current, title: "Current")
        update(video, "Late status", .paused)
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: true)
        video.clearNowPlaying()
        XCTAssertFalse(toggle(video, gen: oldGen)); XCTAssertTrue(toggle(current))
        XCTAssertEqual(calls, ["pause", "play"]); XCTAssertEqual(currentCalls, 1)
        XCTAssertEqual(title, "Current"); XCTAssertEqual(center.item?.state, .playing); XCTAssertEqual(center.available, [])
    }

    func testAudioRestorationLifecycleAndCommandAvailability() {
        let audio = owner(); var playCalls = 0, restored = 0
        audio.play = { playCalls += 1; return true }
        audio.restoreNowPlaying = { [weak audio] in
            guard let audio else { return false }
            restored += 1
            self.update(audio, "Paused audio", .paused)
            audio.updateControlsAvaiability(nextEnabled: true, prevEnabled: false)
            return true
        }
        activate(audio, title: "Paused audio")
        audio.updateControlsAvaiability(nextEnabled: true, prevEnabled: true)
        update(audio, "Paused audio", .paused)

        let first = owner(), second = owner()
        activate(first); activate(second)
        first.clearNowPlaying(); XCTAssertEqual(restored, 0)
        second.clearNowPlaying()
        XCTAssertEqual(restored, 1); XCTAssertEqual(playCalls, 0)
        XCTAssertEqual(center.item?.state, .paused); XCTAssertEqual(title, "Paused audio")
        XCTAssertEqual(center.available, [.nextTrack, .seek])
        XCTAssertTrue(audio.performCommand(generation: audio.commandGeneration) { $0.play() }); XCTAssertEqual(playCalls, 1)

        var ephemeral: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        activate(ephemeral!); ephemeral = nil
        XCTAssertEqual(restored, 2); XCTAssertEqual(center.item?.state, .paused); XCTAssertEqual(title, "Paused audio")

        let manual = owner(); activate(manual); manual.clearNowPlaying()
        audio.activate(); audio.updateControlsAvaiability(nextEnabled: true, prevEnabled: false)
        update(audio, "Restored owner")
        XCTAssertEqual(center.available, [.nextTrack, .seek])
        XCTAssertEqual(title, "Restored owner")
    }

    func testRestorationSkippedWhenBackgroundAudioClearedOrUnavailable() {
        let audio = owner(); var restored = false
        audio.restoreNowPlaying = { restored = true; return true }
        activate(audio); let video = owner(); activate(video)
        audio.clearNowPlaying(); XCTAssertEqual(center.item?.state, .playing)
        video.clearNowPlaying(); XCTAssertFalse(restored); XCTAssertNil(center.item)

        let unavailable = owner(); unavailable.restoreNowPlaying = { false }
        activate(unavailable); let v2 = owner(); activate(v2); v2.clearNowPlaying()
        XCTAssertNil(center.item)
        XCTAssertFalse(unavailable.performCommand(generation: unavailable.commandGeneration) { $0.play() })
    }

    func testGenerationReactivationClearingAndDeinit() {
        let first = owner(); activate(first); let gen1 = first.commandGeneration
        activate(first); XCTAssertEqual(first.commandGeneration, gen1)
        var calls = 0; first.togglePlayPause = { calls += 1; return true }
        XCTAssertTrue(toggle(first, gen: gen1)); XCTAssertEqual(calls, 1)

        activate(owner()); activate(first)
        XCTAssertNotEqual(first.commandGeneration, gen1)
        XCTAssertFalse(toggle(first, gen: gen1)); XCTAssertEqual(calls, 1)
        XCTAssertTrue(toggle(first)); XCTAssertEqual(calls, 2)

        let gen2 = first.commandGeneration
        first.clearNowPlaying(); update(first, "Late update")
        XCTAssertFalse(toggle(first, gen: gen2)); XCTAssertEqual(calls, 2)
        XCTAssertNil(center.item)

        var previous: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        activate(previous!, title: "Previous")
        let current = owner(); activate(current, title: "Current"); previous = nil
        XCTAssertEqual(title, "Current"); XCTAssertEqual(center.item?.state, .playing); current.clearNowPlaying()

        var transient: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        weak var weakOwner = transient; activate(transient!); transient = nil
        XCTAssertNil(weakOwner); XCTAssertNil(center.item)
    }

    func testBufferingMutedClampingBackgroundDispatchAndSeekHelpers() {
        let video = owner(); activate(video)
        XCTAssertFalse(toggle(video))
        #if !LOOM_PORTABLE
        video.setupNowPlaying(videoTitle: "Video", status: status(.buffering(initial: true, whilePlaying: true)))
        XCTAssertEqual(center.item?.state, .playing); XCTAssertEqual(rate, 0)
        video.setupNowPlaying(videoTitle: "Video", status: status(.buffering(initial: false, whilePlaying: false)))
        XCTAssertEqual(center.item?.state, .paused)

        video.setupNowPlaying(videoTitle: "Muted", status: status(vol: 0))
        #endif
        video.togglePlayPause = { XCTAssertTrue(Thread.isMainThread); return true }
        XCTAssertTrue(toggle(video)); XCTAssertEqual(center.item?.state, .playing)

        for (ts, dur, r) in [(Double.nan, Double.infinity, Double.nan), (-5, -10, -2)] {
            update(video, "Video", ts: ts, dur: dur, rate: r)
            XCTAssertEqual([duration, elapsed, rate], [0, 0, 0])
        }
        update(video, "Video", ts: 100, dur: 60); XCTAssertEqual(elapsed, 60)

        let gen = video.commandGeneration; let done = expectation(description: "command")
        DispatchQueue.global().async { XCTAssertTrue(self.toggle(video, gen: gen)); done.fulfill() }
        wait(for: [done], timeout: 5)

        #if !LOOM_PORTABLE
        let sought = apItemStatusAfterSeek(MediaPlayerStatus(generationTimestamp: 100, duration: 100, dimensions: .zero, timestamp: 10, baseRate: 1, volume: 1, seekId: 2, status: .playing), progress: 0.5)
        XCTAssertEqual(sought.timestamp, 50, accuracy: 0.001); XCTAssertEqual(sought.generationTimestamp, 0)
        XCTAssertEqual([apItemProgress(timestamp: 5, duration: 0), apItemProgress(timestamp: 0, duration: 0), apItemProgress(timestamp: 30, duration: 60)], [0, 0, 0.5])
        #endif
    }

    func testSteadyPlaybackTicksSkipRedundantNowPlayingAndControlsWrites() {
        var clock = 100.0; let video = owner(); video.now = { clock }; video.activate()
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: false, seekEnabled: true)
        update(video, "Clip", .playing, ts: 10, dur: 120, rate: 1)
        XCTAssertEqual([video.nowPlayingPublishCount, video.controlsUpdateCount], [1, 1])
        for step in 1 ... 20 {
            clock = 100.0 + Double(step) * 0.1
            update(video, "Clip", .playing, ts: 10 + Double(step) * 0.1, dur: 120, rate: 1)
            video.updateControlsAvaiability(nextEnabled: true, prevEnabled: false, seekEnabled: true)
        }
        XCTAssertEqual([video.nowPlayingPublishCount, video.controlsUpdateCount], [1, 1])
        update(video, "Clip", .playing, ts: 45, dur: 120, rate: 1)
        XCTAssertEqual(video.nowPlayingPublishCount, 2); XCTAssertEqual(elapsed, 45)
        update(video, "Clip", .paused, ts: 45, dur: 120, rate: 1)
        XCTAssertEqual(video.nowPlayingPublishCount, 3); XCTAssertEqual(center.item?.state, .paused)
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: true, seekEnabled: true)
        XCTAssertEqual(video.controlsUpdateCount, 2); XCTAssertTrue(center.available.contains(.previousTrack))
    }

    func testCommandsReachTheOwnerOnTheMainThreadWithTheirPosition() {
        let video = owner(); activate(video)
        video.updateControlsAvaiability(nextEnabled: true, prevEnabled: true)
        var calls: [String] = []
        func note(_ name: String) -> Bool { XCTAssertTrue(Thread.isMainThread); calls.append(name); return true }
        video.play = { note("play") }; video.pause = { note("pause") }; video.togglePlayPause = { note("toggle") }
        video.nextTrack = { note("next") }; video.prevTrack = { note("previous") }; video.seek = { note("seek \($0)") }
        let sent = expectation(description: "sent")
        let controls = center!
        DispatchQueue.global().async {
            for command in [.play, .pause, .togglePlayPause, .nextTrack, .previousTrack, .seek(7.5)] as [PlatformMediaCommand] { XCTAssertTrue(controls.send(command)) }
            XCTAssertFalse(controls.send(.seek(.nan)))
            DispatchQueue.main.async { sent.fulfill() }
        }
        wait(for: [sent], timeout: 5)
        XCTAssertEqual(calls, ["play", "pause", "toggle", "next", "previous", "seek 7.5"])
        XCTAssertEqual(center.handlers.count, 1)
        activate(owner())
        XCTAssertEqual(center.handlers.count, 1)
        owners.forEach { $0.clearNowPlaying() }
        XCTAssertEqual(center.handlers.count, 0)
        XCTAssertFalse(center.send(.play))
    }

    func testActiveOwnerPausesOnSleepAndStaleOrDeallocatedOwnersDoNot() {
        let first = owner()
        var firstPauses = 0
        var firstPlays = 0
        first.pause = { XCTAssertTrue(Thread.isMainThread); firstPauses += 1; return true }
        first.play = { firstPlays += 1; return true }
        activate(first, title: "Track")
        XCTAssertEqual(workspace.count(.willSleep), 1)
        workspace.fire(.willSleep)
        workspace.fire(.didWake)
        XCTAssertEqual(firstPauses, 1)
        XCTAssertEqual(firstPlays, 0)

        let bgDone = expectation(description: "background sleep")
        let ws = workspace!
        DispatchQueue.global().async {
            ws.fire(.willSleep)
            DispatchQueue.main.async { bgDone.fulfill() }
        }
        wait(for: [bgDone], timeout: 5)
        XCTAssertEqual(firstPauses, 2)

        let second = owner()
        var secondPauses = 0
        second.pause = { XCTAssertTrue(Thread.isMainThread); secondPauses += 1; return true }
        activate(second, title: "Replacement")
        XCTAssertEqual(workspace.count(.willSleep), 1)
        workspace.fire(.willSleep)
        XCTAssertEqual(firstPauses, 2)
        XCTAssertEqual(secondPauses, 1)

        second.clearNowPlaying()
        XCTAssertEqual(workspace.count(.willSleep), 0)
        workspace.fire(.willSleep)
        XCTAssertEqual(secondPauses, 1)

        var ephemeral: MediaPlaybackControlCenter? = MediaPlaybackControlCenter()
        activate(ephemeral!, title: "Ephemeral")
        XCTAssertEqual(workspace.count(.willSleep), 1)
        ephemeral = nil
        XCTAssertEqual(workspace.count(.willSleep), 0)
    }
}
