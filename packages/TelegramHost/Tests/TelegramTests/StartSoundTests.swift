import Foundation
import PlatformServices
@testable import TelegramStart
import XCTest

final class StartSoundTests: XCTestCase {
    func testTheAppPlaysThroughTheSoundServerOfTheDesktop() {
        defer { Platform.installAudio(nil) }
        let isLinux = FileManager.default.fileExists(atPath: "/proc/self")
        XCTAssertEqual(StartSound.install(), isLinux)
        XCTAssertEqual(String(describing: type(of: Platform.current.audio)) == "LinuxAudio", isLinux)
    }
}
