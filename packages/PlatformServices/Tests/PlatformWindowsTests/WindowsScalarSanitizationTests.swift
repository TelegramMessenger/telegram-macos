import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsScalarSanitizationTests: XCTestCase {
    private final class StubMediaHost: WindowsMediaHost {
        var applied: [WindowsMediaState] = []
        func apply(_ state: WindowsMediaState, changes: WindowsMediaChanges) -> Bool { applied.append(state); return true }
        func clear() {}
        func observe(_ handler: @escaping (WindowsMediaEvent) -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    }

    private final class StubHelloHost: WindowsHelloHost {
        var messages: [String] = []
        func readState(reply: @escaping (WindowsHelloState) -> Void) {
            reply(WindowsHelloState(availability: WindowsHelloAvailability.available.rawValue, present: .face, enrolled: .face))
        }
        func requestVerification(message: String, reply: @escaping (Int32) -> Void) -> PlatformObservation {
            messages.append(message)
            reply(WindowsHelloResult.verified.rawValue)
            return PlatformBlockObservation({})
        }
    }

    func testFileDialogPromptEscapesAmpersandAndRejectsNulWithCombiningMark() {
        let save = PlatformSavePanelRequest(nameFieldStringValue: "a.txt", message: "m\0\u{0301}sg", prompt: "S&\u{0301}ave")
        let req = WindowsFileDialogRequest(save: save, host: .modal)
        XCTAssertNil(req.title)
        XCTAssertEqual(req.okButtonLabel, "S&&\u{0301}ave")

        let nulPrompt = PlatformSavePanelRequest(nameFieldStringValue: "a.txt", prompt: "Save\0\u{0301}")
        XCTAssertNil(WindowsFileDialogRequest(save: nulPrompt, host: .modal).okButtonLabel)
    }

    func testWindowsIsLocalItemMatchesReservedDeviceNamesAndCombiningMarks() {
        for blocked in [
            "C:\\CON", "C:\\PRN.txt", "C:\\AUX .log", "C:\\NUL",
            "C:\\CONIN$", "C:\\CONOUT$", "C:\\CONIN$.txt", "C:\\conout$ .bin",
            "C:\\COM1", "C:\\COM9.txt", "C:\\COM¹", "C:\\COM²", "C:\\COM³",
            "C:\\LPT1", "C:\\LPT9", "C:\\LPT¹", "C:\\LPT²", "C:\\LPT³",
            "C:\\a<\u{0301}b.txt", "C:\\a:\u{0301}b.txt", "C:\\a\"\u{0301}b.txt", "C:\\a?\u{0301}b.txt", "C:\\a*\u{0301}b.txt",
            "C:\\dir.\\file", "C:\\dir \\file",
        ] {
            XCTAssertFalse(WindowsFilePath.isLocalItem(blocked), "expected rejected: \(blocked)")
        }
        for allowed in ["C:\\COM0", "C:\\COM0.txt", "C:\\LPT0", "C:\\LPT0.log", "C:\\normal\\file.txt"] {
            XCTAssertTrue(WindowsFilePath.isLocalItem(allowed), "expected allowed: \(allowed)")
        }
    }

    func testWindowsMediaControlsAndHelloStripCombiningMarkNul() {
        let mediaHost = StubMediaHost()
        let controls = WindowsMediaControls(host: mediaHost, now: { 1 }, schedule: { _, _ in PlatformBlockObservation({}) })
        controls.publish(PlatformNowPlaying(title: "T\0\u{0301}rack", artist: "A\0\u{0301}rt", kind: .audio, state: .playing, duration: 10, elapsed: 0, rate: 1))
        XCTAssertEqual(mediaHost.applied.last?.display.title, "T\u{0301}rack")
        XCTAssertEqual(mediaHost.applied.last?.display.artist, "A\u{0301}rt")

        let helloHost = StubHelloHost()
        let verification = WindowsUserVerification(host: helloHost, onMain: { $0() })
        let done = expectation(description: "verified")
        _ = verification.verify(.deviceOwner, reason: "U\0\u{0301}nlock") { _ in done.fulfill() }
        wait(for: [done], timeout: 1)
        XCTAssertEqual(helloHost.messages, ["U\u{0301}nlock"])
    }

    func testWindowsToastAudioRejectsCombiningMarkSeparatorsAndTrailingDotSpace() {
        let bad = [
            "Audio\\\u{0301}tone.wav",
            "C:\u{0301}/tone.wav",
            "Audio./\u{0301}tone.wav",
            "Audio /\u{0301}tone.wav",
            "Audio//\u{0301}tone.wav",
            "Audio./tone.wav",
            "Audio /tone.wav",
        ]
        for path in bad {
            let toast = WindowsToast(
                PlatformNotificationRequest(identifier: "1", title: "T", body: "B", soundName: "s"),
                reply: nil,
                picture: nil,
                tag: "t",
                group: "g",
                packagedSounds: ["s": path]
            )
            XCTAssertTrue(toast.xml.contains("ms-winsoundevent:Notification.IM"), "expected fallback for: \(path)")
        }
    }
}
