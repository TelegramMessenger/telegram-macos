import InAppSettings
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

final class LoomCallDevicesTests: XCTestCase {
    private let source = HeadlessCaptureDevices(microphones: ["built-in", "headset"].map { HeadlessMicrophoneInput(uniqueID: $0) })
    private lazy var manager: AccountManager<TelegramAccountManagerTypes> = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        initializeAccountManagement()
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: folder.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        addTeardownBlock {
            let opened = XCTestExpectation(description: "Account manager opened")
            let request = combineLatest(manager.transaction { _ in () }, manager.mediaBox.storageBox.all(), manager.mediaBox.cacheStorageBox.all()).start(completed: { opened.fulfill() })
            XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 10), .completed)
            request.dispose()
            try? FileManager.default.removeItem(at: folder)
        }
        return manager
    }()
    private lazy var devices = LoomAppDataCallDevices(manager, source: source, cameras: nil)

    private let platform = Platform.current

    override func setUp() { Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .granted]))) }
    override func tearDown() { Platform.install(platform) }

    private func wait(_ what: String, until isDone: @escaping () -> Bool) {
        let done = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in isDone() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 5), .completed, what)
    }

    private func choose(_ id: String?) {
        _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { $0.withUpdatedAudioInputDeviceId(id) }.start()
    }

    func testThePageListsDevicesAndFollowsChangesAndTheChoice() {
        var last: Value = .null
        let stop = devices.start(LoomReadRequest(.callDevices, [])!) { last = $0.value }
        func field(_ value: Value, _ name: String) -> Value {
            guard case let .record(fields) = value else { return .null }
            return fields[name] ?? .null
        }
        func ids() -> [Value] {
            guard case let .list(inputs) = field(last, "input") else { return [] }
            return inputs.map { field($0, "id") }
        }
        wait("both") { ids() == ["built-in", "headset"] }
        choose("headset")
        wait("the choice") { field(field(last, "selected"), "input") == "headset" }
        source.makeDefault("headset")
        wait("the default first") { ids() == ["headset", "built-in"] && field(last, "defaultInput") == "headset" }
        XCTAssertEqual(field(last, "camera"), .list([]))
        stop()
    }

    func testACallUsesTheChosenMicrophoneWhileItIsThere() {
        var inputs: [String] = []
        let watching = devices.chosen.start(next: { inputs.append($0.input) })
        wait("the default") { inputs == ["built-in"] }
        choose("headset")
        wait("the headset") { inputs == ["built-in", "headset"] }
        source.unplug("headset")
        wait("the default again") { inputs == ["built-in", "headset", "built-in"] }
        watching.dispose()
    }

    func testCamerasComeFromTheirOwnServiceAndTheChosenOneIsUsed() {
        let cameras = HeadlessCaptureDevices()
        cameras.cameras = ["built-in", "usb"].map { HeadlessMicrophoneInput(uniqueID: $0) }
        let devices = LoomAppDataCallDevices(manager, source: source, cameras: cameras)
        var seen: [String?] = []
        let watching = devices.chosen.start(next: { seen.append($0.camera) })
        wait("the default") { seen == ["built-in"] }
        _ = updateVoiceCallSettingsSettingsInteractively(accountManager: manager) { $0.withUpdatedCameraInputDeviceId("usb") }.start()
        wait("the chosen one") { seen == ["built-in", "usb"] }
        cameras.cameras = []
        cameras.makeDefault("built-in")
        wait("none") { seen == ["built-in", "usb", nil] }
        watching.dispose()
    }

    func testTheLevelFollowsTheMicrophoneUntilThePageStops() {
        var levels: [Float] = []
        let stop = devices.start(LoomReadRequest(.callInputLevel, ["headset"])!) { levels.append(Float($0.value.asDouble ?? -1)) }
        wait("open") { self.source.opened.map(\.uniqueID) == ["headset"] }
        guard source.opened.count == 1 else { return }
        source.opened[0].playTone(seconds: 0.03, amplitude: 4000)
        wait("sound") { levels == [0, 1] }
        source.unplug("headset")
        wait("silence") { levels == [0, 1, 0] }
        source.microphones.append(HeadlessMicrophoneInput(uniqueID: "headset"))
        source.makeDefault("built-in")
        wait("open again") { self.source.opened.map(\.isStopped) == [true, false] }
        stop()
        wait("stopped") { self.source.opened.map(\.isStopped) == [true, true] }
    }

    func testAMicrophoneIsNotOpenedWithoutPermission() {
        Platform.install(Platform.headless(capturePermissions: HeadlessCapturePermissions(statuses: [.audio: .denied])))
        source.isMicrophoneDenied = true
        let stop = devices.start(LoomReadRequest(.callInputLevel, ["headset"])!) { XCTAssertEqual($0.value.asDouble, 0) }
        source.makeDefault("built-in")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
        XCTAssertTrue(source.opened.isEmpty)
        stop()
    }
}
