import Foundation
import PlatformServices
@testable import PlatformWindows
import XCTest

final class WindowsScalarSanitizationTests: XCTestCase {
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
        for allowed in ["C:\\COM四.txt", "C:\\LPT④.txt", "C:\\COM١.txt", "C:\\COM0", "C:\\COM0.txt", "C:\\LPT0", "C:\\LPT0.log", "C:\\normal\\file.txt"] {
            XCTAssertTrue(WindowsFilePath.isLocalItem(allowed), "expected allowed: \(allowed)")
        }
    }

    func testWindowsHelloStripsCombiningMarkNul() {
        let helloHost = StubHelloHost()
        let verification = WindowsUserVerification(host: helloHost, onMain: { $0() })
        let done = expectation(description: "verified")
        _ = verification.verify(.deviceOwner, reason: "U\0\u{0301}nlock") { _ in done.fulfill() }
        wait(for: [done], timeout: 1)
        XCTAssertEqual(helloHost.messages, ["U\u{0301}nlock"])
    }
}
