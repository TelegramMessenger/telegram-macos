import Foundation
import PlatformServices
@testable import PlatformLinux
import XCTest

final class DesktopNotificationCallTests: XCTestCase {
    private final class StubCursorHost: LinuxCursorHost {
        func applyCursor(_ cursor: LinuxCursorName) {}
        func setCursorVisible(_ visible: Bool) {}
    }

    private final class StubSoundHost: LinuxSoundHost {
        private final class DummySound: PlatformSound {
            var volume: Float = 1
            func play() -> Bool { true }
            func stop() -> Bool { true }
        }

        var requestedNames: [String] = []
        var requestedURLs: [URL] = []

        func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
        func bell() {}
        func playSystemSound(fileURL: URL) -> Bool { requestedURLs.append(fileURL); return true }
        func makeSound(named name: String) -> LinuxSoundPlayback? { requestedNames.append(name); return DummySound() }
        func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback? { requestedURLs.append(fileURL); return DummySound() }
        func makeSound(data: Data) -> LinuxSoundPlayback? { DummySound() }
    }

    private final class StubIconTheme: LinuxIconTheme {
        var queried: [String] = []
        func mimeType(forFileName name: String) -> String? { queried.append(name); return "image/png" }
        func icons(named name: String) -> [LinuxThemeIcon] { [] }
    }

    private final class StubMprisBus: MprisBus {
        var exported: [MprisPlayer] = []
        func export(_ player: MprisPlayer, reply: @escaping (Bool) -> Void) { exported.append(player); reply(true) }
        func update(_ player: MprisPlayer, changed: Set<MprisProperty>) { exported.append(player) }
        func seeked(to position: Int64) {}
        func withdraw() {}
        func observe(_ handler: @escaping (MprisEvent) -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    }

    func testPortalFeedbackBlocksCombiningMarkSlashAndNul() {
        let sounds = StubSoundHost()
        let feedback = LinuxFeedback(cursorHost: StubCursorHost(), soundHost: sounds)
        XCTAssertNil(feedback.sound(named: "../\u{0301}etc/passwd"))
        XCTAssertNil(feedback.sound(named: "ping\0\u{0301}"))
        XCTAssertNotNil(feedback.sound(named: "ping"))
        XCTAssertEqual(sounds.requestedNames, ["ping"])

        let nulURL = URL(fileURLWithPath: "/tmp/a\0\u{0301}.wav")
        XCTAssertNil(feedback.sound(contentsOf: nulURL, byReference: true))
        XCTAssertTrue(sounds.requestedURLs.isEmpty)
    }

    func testLinuxFileIconsRejectsCombiningMarkNulAndSeparators() {
        let theme = StubIconTheme()
        XCTAssertEqual(LinuxFileIcons.Input.path("/tmp/a\0\u{0301}.png").names(in: theme, database: .init(["XDG_DATA_DIRS": "/none"], home: "/none")), [])
        XCTAssertEqual(LinuxFileIcons.Input.fileExtension("png/\u{0301}x").names(in: theme, database: .init(["XDG_DATA_DIRS": "/none"], home: "/none")), [])
        XCTAssertEqual(LinuxFileIcons.Input.fileExtension("png\\\u{0301}x").names(in: theme, database: .init(["XDG_DATA_DIRS": "/none"], home: "/none")), [])
        XCTAssertEqual(LinuxFileIcons.Input.fileExtension("png\0\u{0301}").names(in: theme, database: .init(["XDG_DATA_DIRS": "/none"], home: "/none")), [])
        XCTAssertTrue(theme.queried.isEmpty)
    }

    func testMprisMediaControlsStripsCombiningMarkNul() {
        let bus = StubMprisBus()
        let controls = MprisMediaControls(bus: bus, now: { 1 })
        controls.publish(PlatformNowPlaying(title: "T\0\u{0301}itle", artist: "A\0\u{0301}rtist", kind: .audio, state: .playing, duration: 10, elapsed: 0, rate: 1))
        let player = bus.exported.last
        XCTAssertEqual(player?.metadata.title, "T\u{0301}itle")
        XCTAssertEqual(player?.metadata.artists, ["A\u{0301}rtist"])
        XCTAssertFalse(player?.metadata.title.utf8.contains(0) ?? true)
        XCTAssertFalse(player?.metadata.artists.first?.utf8.contains(0) ?? true)
    }
}
