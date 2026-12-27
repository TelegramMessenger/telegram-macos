import AccountTestSupport
import InAppSettings
import LoomCore
import LoomTelegramAPI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramEngineBackend

extension XCTestCase {
    func temporaryAccountManager() -> AccountManager<TelegramAccountManagerTypes> {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = OfflineAccount.manager(at: folder.path, folder: nil, isTemporary: true, useCaches: false)
        addTeardownBlock {
            let opened = XCTestExpectation(description: "Account manager opened")
            let request = combineLatest(manager.transaction { _ in () }, manager.mediaBox.storageBox.all(), manager.mediaBox.cacheStorageBox.all()).start(completed: { opened.fulfill() })
            XCTAssertEqual(XCTWaiter.wait(for: [opened], timeout: 10), .completed)
            request.dispose()
            try? FileManager.default.removeItem(at: folder)
        }
        return manager
    }
}

final class LoomCallDevicesTests: XCTestCase {
    private let source = HeadlessCaptureDevices(microphones: ["built-in", "headset"].map { HeadlessMicrophoneInput(uniqueID: $0) })
    private lazy var manager = temporaryAccountManager()
    private lazy var devices = LoomAppDataCallDevices(manager, source: source)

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

    func testThePageOffersEveryDeviceOfTheSystem() {
        Platform.install(Platform.headless(captureDevices: SystemDevices()))
        var offered: [String] = []
        let stop = LoomAppDataCallDevices(manager).start(LoomReadRequest(.callDevices, [])!) {
            guard case let .record(fields) = $0.value else { return }
            offered = ["camera", "input", "output"].flatMap { kind -> [String] in
                guard case let .list(devices)? = fields[kind] else { return [] }
                return devices.compactMap { if case let .record(device) = $0, case let .string(id)? = device["id"] { id } else { nil } }
            }
        }
        wait("camera, microphone and speakers") { offered == ["webcam", "headset", "headphones"] }
        stop()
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

private final class SystemDevices: PlatformCaptureDevices {
    let microphones: [PlatformCaptureInput] = [HeadlessMicrophoneInput(uniqueID: "headset")]
    let audioOutputs = [PlatformAudioOutput(id: 1, uniqueID: "headphones", localizedName: "Headphones")]
    let defaultCamera: PlatformCaptureInput? = nil, defaultMicrophone: PlatformCaptureInput? = nil, defaultAudioOutputID = ""
    func cameras(includingMuxed: Bool) -> [PlatformCaptureInput] { [HeadlessMicrophoneInput(uniqueID: "webcam")] }
    func observeChanges(on queue: DispatchQueue, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func observeSampleRates(of outputs: [PlatformAudioOutput], _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    func cameraPreview(uniqueID: String, mirrored: Bool?, fills: Bool) -> PlatformCameraPreview? { nil }
    func afterCameraPreviewChanges(_ action: @escaping () -> Void) {}
}
