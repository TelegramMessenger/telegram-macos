import PlatformServices
import XCTest

final class DesktopNotificationSoundTests: XCTestCase {
    private final class Sounds: PlatformSounds, PlatformSound {
        private(set) var log: [String] = []
        var volume: Float = 1

        func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
        func beep() {}
        func playSystemSound(contentsOf url: URL) -> Bool { log.append("file \(url.lastPathComponent)"); return true }
        func sound(named name: String) -> PlatformSound? { log.append("named \(name)"); return self }
        func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? { nil }
        func sound(data: Data) -> PlatformSound? { nil }
        func play() -> Bool { log.append("play"); return true }
        func stop() -> Bool { true }
    }

    private func played(_ names: [String?], defaultSound: String?, pause: TimeInterval = 0) -> [String] {
        let sounds = Sounds()
        let center = DesktopNotifications(label: "sounds", isolate: { $0() }, deliver: { $0() }, sounds: { sounds }, soundPause: pause)
        for name in names { center.playSound(of: request(name), defaultSound: defaultSound) }
        return sounds.log
    }

    private func request(_ sound: String?) -> PlatformNotificationRequest {
        PlatformNotificationRequest(identifier: "a", title: "", body: "", soundName: sound)
    }

    func testTheAppPlaysAChosenFileAndASystemPlaysItsOwnDefaultSound() {
        XCTAssertEqual(played(["/tone.m4a"], defaultSound: nil), ["file tone.m4a"])
        XCTAssertEqual(played(["/tone.m4a"], defaultSound: "message"), ["file tone.m4a"])
        XCTAssertEqual(played(["default"], defaultSound: nil), [])
        XCTAssertEqual(played(["default"], defaultSound: "message"), ["named message", "play"])
        XCTAssertEqual(played([nil], defaultSound: "message"), [])
    }

    func testSeveralMessagesMakeOneSound() {
        XCTAssertEqual(played(["/first.m4a", "/second.m4a", "default"], defaultSound: "message", pause: 60), ["file first.m4a"])
        XCTAssertEqual(played([nil, "/second.m4a"], defaultSound: nil, pause: 60), ["file second.m4a"])
        XCTAssertEqual(played(["default", "/second.m4a"], defaultSound: nil, pause: 60), ["file second.m4a"])
    }

    func testAToneIsAFileWithEverySystemsPaths() {
        for path in ["/tones/1.m4a", "C:\\tones\\1.m4a", "C:/tones/1.m4a", "\\\\server\\tones\\1.m4a"] { XCTAssertEqual(request(path).soundFile, path) }
        for name in [nil, "", "default", "note", "a/b", "/tones/1\0.m4a"] { XCTAssertNil(request(name).soundFile) }
    }
}
