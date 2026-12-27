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

    func testNotificationBusTextAndMarkupEscapeCombiningMarks() {
        let caps = DesktopNotificationCapabilities(["actions", "body", "body-markup", "inline-reply", "sound"])
        let reply = PlatformNotificationReplyAction(identifier: "r", title: "R\0\u{0301}eply", buttonTitle: "S\0\u{0301}end", placeholder: "P\0\u{0301}lace")
        let request = PlatformNotificationRequest(
            identifier: "id",
            title: "A\0\u{0301}B",
            subtitle: "S<\u{0301}b>",
            body: "x&\u{0301}y>\u{0301}z\0\u{0301}!",
            soundName: "/\u{0301}tmp/a\0\u{0301}.wav",
            dismissButtonTitle: "D\0\u{0301}ismiss"
        )
        let call = DesktopNotificationCall(request, reply: reply, capabilities: caps)
        XCTAssertFalse(call.summary.utf8.contains(0))
        XCTAssertTrue(call.summary.unicodeScalars.contains("\u{FFFD}"))
        XCTAssertFalse(call.body.utf8.contains(0))
        XCTAssertFalse(call.body.utf8.contains(60))
        XCTAssertFalse(call.body.utf8.contains(62))
        XCTAssertTrue(call.body.contains("&lt;\u{0301}b&gt;"))
        XCTAssertTrue(call.body.contains("&amp;\u{0301}y&gt;\u{0301}z\u{FFFD}\u{0301}!"))
        for item in call.actions {
            XCTAssertFalse(item.utf8.contains(0))
        }
        XCTAssertEqual(call.hints["sound-file"], nil)
        XCTAssertEqual(call.hints["sound-name"], .string("message-new-instant"))
    }

    func testNotificationSoundWithLeadingSlashAndCombiningMarkWithoutNulIsAcceptedAsFile() {
        let caps = DesktopNotificationCapabilities(["sound"])
        let soundPath = "/\u{0301}usr/share/sounds/ping.wav"
        let request = PlatformNotificationRequest(identifier: "id", title: "T", body: "B", soundName: soundPath)
        let call = DesktopNotificationCall(request, reply: nil, capabilities: caps)
        XCTAssertEqual(call.hints["sound-file"], .string(soundPath))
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

    func testPortalShortcutRejectsCombiningMarkNul() {
        XCTAssertNil(PortalShortcut(id: "a\0\u{0301}b", description: "ok", preferredTrigger: nil))
        XCTAssertNil(PortalShortcut(id: "ok", description: "a\0\u{0301}b", preferredTrigger: nil))
        XCTAssertNil(PortalShortcut(id: "ok", description: "ok", preferredTrigger: "a\0\u{0301}b"))
        XCTAssertNotNil(PortalShortcut(id: "ok", description: "ok", preferredTrigger: "CTRL+k"))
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
