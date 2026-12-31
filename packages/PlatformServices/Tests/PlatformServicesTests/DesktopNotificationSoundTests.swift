import PlatformServices
import XCTest

final class DesktopNotificationSoundTests: XCTestCase {
    private func request(_ sound: String?) -> PlatformNotificationRequest {
        PlatformNotificationRequest(identifier: "a", title: "", body: "", soundName: sound)
    }

    func testAToneIsAFileWithEverySystemsPaths() {
        for path in ["/tones/1.m4a", "C:\\tones\\1.m4a", "C:/tones/1.m4a", "\\\\server\\tones\\1.m4a"] { XCTAssertEqual(request(path).soundFile, path) }
        for name in [nil, "", "default", "note", "a/b", "/tones/1\0.m4a"] { XCTAssertNil(request(name).soundFile) }
    }
}
