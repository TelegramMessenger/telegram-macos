import PlatformServices
@testable import TelegramStart
import XCTest

final class StartSoundTests: XCTestCase {
    func testTheAppPlaysThroughTheSoundServerOfTheDesktop() {
        defer { Platform.installAudio(nil) }
        XCTAssertTrue(StartSound.install())
        XCTAssertEqual(String(describing: type(of: Platform.current.audio)), "LinuxAudio")
    }
}
