import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift').read_text()
if 'isolatedDirectPlayer' not in source:
    from beta_scope import verify_beta
    verify_beta('packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift')
    raise SystemExit(0)
baseline = subprocess.check_output(['git', '-C', str(root), 'show', '8c4109ea0:packages/TelegramMedia/Sources/ChunkMediaPlayerV2.swift'], text=True)

def method(text, signature):
    a = text.index(signature)
    b = text.index('{', a) + 1
    depth = 1
    while depth:
        depth += (text[b] == '{') - (text[b] == '}')
        b += 1
    return text[a:b]

names = ['public func setVolume(', 'public func play()', 'public func pause()', 'public func togglePlayPause(', 'public func setSoundMuted(', 'public func playOnceWithSound(', 'public func continuePlayingWithoutSound(', 'public func setBaseRate(']
seek_body = method(source, '    private func seek(timestamp: Double, play: Bool?, notify: Bool)')
seek_body = seek_body[:seek_body.index('        let currentTimestamp: CMTime')] + '        seeks.append((timestamp, play))\n    }'
seek_body = seek_body.replace('private func seek', 'func seek')
methods = '\n'.join(method(source, signature) for signature in names)
old_methods = '\n'.join(method(baseline, signature) for signature in names)
a = source.index('        case let .directFetch(resource):', source.index('    public init(\n'))
b = source.index('        case let .custom(source):', a)
setup = source[a + len('        case let .directFetch(resource):'):b]
context_source = (root / 'packages/TelegramMedia/Sources/MediaPlayer.swift').read_text()
sound = method(context_source, '    fileprivate func setSoundEnabled(')
common = '''
    var isolatedDirectPlayer: MediaPlayer?
    var volume: Float = 1
    var isMuted = false
    var isPlaying = false
    var hasFailed = false
    var isSoundEnabled = true
    var stoppedAtEnd = false
    var baseRate: Double = 1
    var updates = 0
    var resets = 0
    var seeks: [(Double, Bool?)] = []
    let audioRenderer: AudioRenderer? = AudioRenderer()
    func resetMediaDataStarvation() { resets += 1 }
    func updateInternalState() { updates += 1 }
    func seek(timestamp: Double, play: Bool?) { seeks.append((timestamp, play)) }
'''
with tempfile.TemporaryDirectory(prefix='media-direct-controls-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    (directory / 'Package.swift').write_text('// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "MediaDirectControls", platforms: [.macOS(.v10_13)], targets: [.testTarget(name: "Tests", path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import Foundation
struct Resource { let size: Int64? = nil }
struct Reference { let resource = Resource() }
struct ResourceDescription {
    let postbox = 0; let userLocation = 0; let userContentType = 0; let reference = Reference(); let size: Int64 = 2048; let fetchAutomatically = true
}
struct Signal { static func never() -> Signal { Signal() } }
class ChunkMediaPlayerExternalSourceImpl { init(partsState: Signal) {} }
final class AudioRenderer { var volume: Float = 1; var isMuted = false }
enum MediaPlayerSeek { case none, automatic, start, timecode(Double) }
final class MediaPlayer {
    var events: [String] = []
    var seeks: [(Double, Bool?)] = []
    let resourceSize: Int64?
    init(postbox: Int = 0, userLocation: Int = 0, userContentType: Int = 0, reference: Reference = Reference(), streamable: Bool = true, video: Bool = true, preferSoftwareDecoding: Bool = false, playAutomatically: Bool = false, enableSound: Bool = true, baseRate: Double = 1, volume: Float = 1, fetchAutomatically: Bool = true, playAndRecord: Bool = false, keepAudioSessionWhilePaused: Bool = false, isolateDecoder: Bool = false, resourceSize: Int64? = nil) {
        self.resourceSize = resourceSize
        events.append("volume:\\(volume)")
    }
    func attachPlayerView(_ view: Int) { events.append("attach") }
    func play() { events.append("play") }
    func pause() { events.append("pause") }
    func togglePlayPause() { events.append("toggle") }
    func setVolume(_ volume: Float) { events.append("volume:\\(volume)") }
    func setBaseRate(_ rate: Double) { events.append("rate:\\(rate)") }
    func setSoundEnabled(_ value: Bool, playAndRecord: Bool? = nil) { events.append("enabled:\(value)") }
    func playOnceWithSound(playAndRecord: Bool) { events.append("sound:\\(playAndRecord)") }
    func continuePlayingWithoutSound() { events.append("silent") }
    func seek(timestamp: Double, play: Bool?) { seeks.append((timestamp, play)) }
}
final class Controls {
''' + common + methods + '\n' + seek_body + '''
    var source: ChunkMediaPlayerExternalSourceImpl?
    var onSeeked: (() -> Void)?
    func installDirect(resource: ResourceDescription) {
        let video = true
        let playAutomatically = true
        let enableSound = true
        let soundMuted = true
        let playAndRecord = false
        let keepAudioSessionWhilePaused = true
        let playerNode = 0
''' + setup + '''
    }
}
final class BaselineControls {
''' + common + old_methods + '''
}
enum PlayerState { case empty, loaded }
struct Queue { func isCurrent() -> Bool { true } }
final class SoundContext {
    let queue = Queue()
    var state = PlayerState.empty
    var enableSound = false
    var playAndRecord = false
    var toggles = 0
    func toggleSoundEnabled() { if case .loaded = state { enableSound.toggle(); toggles += 1 } }
''' + sound + '''
}
final class DirectControlsTests: XCTestCase {
    func testTerminalChunkCannotRestartThroughPlaybackControls() {
        let controls = Controls()
        controls.hasFailed = true
        controls.play()
        controls.togglePlayPause(faded: false)
        controls.playOnceWithSound(playAndRecord: false, seek: .automatic)
        controls.continuePlayingWithoutSound(seek: .none)
        controls.seek(timestamp: 2, play: true, notify: true)
        XCTAssertFalse(controls.isPlaying)
        XCTAssertTrue(controls.seeks.isEmpty)
        XCTAssertEqual(controls.updates, 0)
        XCTAssertEqual(controls.resets, 0)
    }
    func testExplicitDirectSeekPreservesRequestedNotification() {
        let controls = Controls()
        let player = MediaPlayer()
        controls.isolatedDirectPlayer = player
        var notified = 0
        controls.onSeeked = { notified += 1 }
        controls.seek(timestamp: 3, play: false, notify: false)
        XCTAssertEqual(notified, 0)
        controls.seek(timestamp: 4, play: true, notify: true)
        XCTAssertEqual(notified, 1)
        XCTAssertEqual(player.seeks.map { $0.0 }, [3, 4])
        XCTAssertEqual(player.seeks.map { $0.1 }, [false, true])
    }
    func testSoundEnablementBeforeFirstPlaybackUsesRequestedMode() {
        let context = SoundContext()
        context.setSoundEnabled(true)
        XCTAssertTrue(context.enableSound)
        XCTAssertEqual(context.toggles, 0)
        context.setSoundEnabled(false)
        XCTAssertFalse(context.enableSound)
        context.state = .loaded
        context.setSoundEnabled(true)
        XCTAssertTrue(context.enableSound)
        XCTAssertEqual(context.toggles, 1)
    }
    func testDirectSetupPreservesKnownSizeWithoutResourceMetadata() {
        let controls = Controls()
        controls.installDirect(resource: ResourceDescription())
        XCTAssertEqual(controls.isolatedDirectPlayer?.resourceSize, 2048)
        XCTAssertEqual(controls.isolatedDirectPlayer?.events, ["volume:0.0", "attach"])
    }
    func testDirectControlsForwardWithoutMutatingTheLegacyEngine() {
        let controls = Controls()
        let player = MediaPlayer()
        controls.isolatedDirectPlayer = player
        controls.play()
        controls.pause()
        controls.togglePlayPause(faded: false)
        controls.setBaseRate(1.5)
        controls.setSoundMuted(soundMuted: true)
        controls.setVolume(volume: 0.7)
        controls.setSoundMuted(soundMuted: false)
        controls.playOnceWithSound(playAndRecord: true, seek: .timecode(7))
        controls.continuePlayingWithoutSound(seek: .start)
        XCTAssertEqual(player.events, ["volume:1.0", "play", "pause", "toggle", "rate:1.5", "volume:0.0", "volume:0.0", "volume:0.7", "enabled:true", "play", "enabled:false", "play"])
        XCTAssertEqual(player.seeks.map { $0.0 }, [7, 0])
        XCTAssertTrue(player.seeks.allSatisfy { $0.1 == true })
        XCTAssertEqual(controls.updates, 0)
        XCTAssertEqual(controls.resets, 0)
        XCTAssertTrue(controls.seeks.isEmpty)
    }
    func testSoundModeChangesExplicitlyResumeWithoutSeekingUnlessRequested() {
        for seek: MediaPlayerSeek in [.none, .automatic] {
            let controls = Controls()
            let player = MediaPlayer()
            controls.isolatedDirectPlayer = player
            controls.playOnceWithSound(playAndRecord: false, seek: seek)
            controls.continuePlayingWithoutSound(seek: seek)
            XCTAssertEqual(player.events, ["volume:1.0", "enabled:true", "play", "enabled:false", "play"])
            XCTAssertTrue(player.seeks.isEmpty)
        }
    }
    func testPartPlaybackControlsMatchTheUnchangedEngine() {
        let current = Controls()
        let baseline = BaselineControls()
        current.play(); baseline.play()
        current.pause(); baseline.pause()
        current.togglePlayPause(faded: false); baseline.togglePlayPause(faded: false)
        current.setVolume(volume: 0.4); baseline.setVolume(volume: 0.4)
        current.setSoundMuted(soundMuted: true); baseline.setSoundMuted(soundMuted: true)
        current.setBaseRate(1.5); baseline.setBaseRate(1.5)
        current.playOnceWithSound(playAndRecord: false, seek: .timecode(3)); baseline.playOnceWithSound(playAndRecord: false, seek: .timecode(3))
        current.continuePlayingWithoutSound(seek: .none); baseline.continuePlayingWithoutSound(seek: .none)
        XCTAssertEqual(current.isPlaying, baseline.isPlaying)
        XCTAssertEqual(current.isSoundEnabled, baseline.isSoundEnabled)
        XCTAssertEqual(current.audioRenderer?.volume, baseline.audioRenderer?.volume)
        XCTAssertEqual(current.audioRenderer?.isMuted, baseline.audioRenderer?.isMuted)
        XCTAssertEqual(current.baseRate, baseline.baseRate)
        XCTAssertEqual(current.updates, baseline.updates)
        XCTAssertEqual(current.resets, baseline.resets)
        XCTAssertEqual(current.seeks.map { $0.0 }, baseline.seeks.map { $0.0 })
        XCTAssertEqual(current.seeks.map { $0.1 }, baseline.seeks.map { $0.1 })
    }
    func testReplayAfterEndMatchesUnchangedEngine() {
        let current = Controls()
        let baseline = BaselineControls()
        current.stoppedAtEnd = true; baseline.stoppedAtEnd = true
        current.play(); baseline.play()
        current.togglePlayPause(faded: true); baseline.togglePlayPause(faded: true)
        XCTAssertEqual(current.seeks.map { $0.0 }, [0, 0])
        XCTAssertEqual(current.seeks.map { $0.0 }, baseline.seeks.map { $0.0 })
        XCTAssertEqual(current.seeks.map { $0.1 }, baseline.seeks.map { $0.1 })
    }
}
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
