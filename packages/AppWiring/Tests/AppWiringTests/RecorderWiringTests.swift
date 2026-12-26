import AppWiring
import InputDataUI
import MediaRecorder
import XCTest

final class RecorderWiringTests: WiringTestCase {
    func testARecordingThatCouldNotBeStoredIsToldOnEverySystem() throws {
        let context = try account()
        var told: [String] = []
        let previous = AlertsLoomScreens.makeAlert
        AlertsLoomScreens.makeAlert = { told.append($0.data.info); return nil }
        defer { AlertsLoomScreens.makeAlert = previous }
        AppHooks.installMediaRecorder()
        MediaRecorderHooks.shared.recordingNotStored(context, nil)
        MediaRecorderHooks.shared.videoNotStored(context, 4.2, true)
        waitUntil("Both warnings are shown") { told.count == 2 }
        XCTAssertFalse(told.contains(""))
        XCTAssertNotEqual(told[0], told[1])
    }
}
