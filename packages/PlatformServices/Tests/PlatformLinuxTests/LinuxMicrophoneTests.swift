import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxMicrophoneTests: XCTestCase {
    private final class FakeBus: LinuxMicrophoneBus, PlatformObservation {
        var asked: [UInt32?] = []
        var askedSources: [String] = []
        var sources: [LinuxSoundSource]?
        var closed = 0
        var refusal: PlatformMicrophoneError?
        var beforeReturn: (() -> Void)?
        var early: [PlatformMicrophoneEvent] = []
        private(set) var send: (PlatformMicrophoneEvent) -> Void = { _ in }

        func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
            asked.append(device)
            send = handler
            if let refusal { throw refusal }
            early.forEach(handler)
            beforeReturn?()
            return self
        }

        func record(source: String, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation {
            askedSources.append(source)
            send = handler
            if let refusal { throw refusal }
            return self
        }

        func cancel() { closed += 1 }
    }

    private let bus = FakeBus()
    private let queue = DispatchQueue(label: "linux-microphone-tests")
    private var heard: [PlatformMicrophoneEvent] = []

    private func start(_ uniqueID: String? = nil, _ devices: LinuxCaptureDevices? = nil) throws -> PlatformMicrophone {
        try (devices ?? LinuxCaptureDevices(microphone: bus)).startMicrophone(uniqueID: uniqueID, on: queue) { [weak self] in self?.heard.append($0) }
    }

    private func error(_ uniqueID: String? = nil, _ devices: LinuxCaptureDevices? = nil) -> PlatformMicrophoneError? {
        do { _ = try start(uniqueID, devices); return nil } catch { return error as? PlatformMicrophoneError }
    }

    private func delivered() -> [PlatformMicrophoneEvent] { queue.sync { heard } }

    func testStoppingCanReleaseAnOwnerThatStopsTheSameMicrophone() throws {
        let stopped = expectation(description: "Microphone stopped")
        weak var owner: PlatformMicrophone?
        let microphone = try LinuxCaptureDevices(microphone: bus).startMicrophone(uniqueID: nil, on: queue) { [token = PlatformBlockObservation { owner?.stop() }] _ in
            token.cancel()
        }
        owner = microphone
        queue.async { microphone.stop(); stopped.fulfill() }
        wait(for: [stopped], timeout: 3)
        XCTAssertEqual(bus.closed, 1)
    }

    func testTheDefaultMicrophoneIsLeftToTheServer() throws {
        let microphone = try start()
        XCTAssertEqual(bus.asked, [nil])
        XCTAssertEqual(microphone.sampleRate, 48000)
        XCTAssertEqual(delivered(), [])
        microphone.stop()
        microphone.stop()
        XCTAssertEqual(bus.closed, 1)
    }

    func testTheMicrophonesWithoutACardFollowThoseOfTheCards() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("proc/asound"), withIntermediateDirectories: true)
        try " 0 [PCH            ]: HDA-Intel - HDA Intel PCH\n".write(to: folder.appendingPathComponent("proc/asound/cards"), atomically: true, encoding: .utf8)
        try "00-00: ALC : ALC : playback 1 : capture 1\n".write(to: folder.appendingPathComponent("proc/asound/pcm"), atomically: true, encoding: .utf8)
        let devices = LinuxCaptureDevices(root: folder, microphone: bus)
        XCTAssertEqual(devices.microphones.map(\.uniqueID), ["hw:CARD=PCH,DEV=0"])
        bus.sources = []
        XCTAssertEqual(devices.microphones.map(\.uniqueID), ["hw:CARD=PCH,DEV=0"])
        bus.sources = [LinuxSoundSource(name: "bluez_input.headset", title: "Headset"), LinuxSoundSource(name: "virtual", title: "Virtual")]
        XCTAssertEqual(devices.microphones.map(\.uniqueID), ["hw:CARD=PCH,DEV=0", "pulse:bluez_input.headset", "pulse:virtual"])
        XCTAssertEqual(devices.microphones.map(\.localizedName), ["HDA Intel PCH", "Headset", "Virtual"])
        XCTAssertNil(devices.defaultMicrophone)
        try start("hw:CARD=PCH,DEV=0", devices).stop()
        XCTAssertEqual(bus.asked, [0])
    }

    func testAMicrophoneOfTheSoundServerOpensByItsName() throws {
        let microphone = try start("pulse:bluez_input.headset")
        XCTAssertEqual(bus.askedSources, ["bluez_input.headset"])
        XCTAssertEqual(bus.asked, [])
        bus.send(.sound([1, 2]))
        XCTAssertEqual(delivered(), [.sound([1, 2])])
        microphone.stop()
        XCTAssertEqual(bus.closed, 1)
        bus.refusal = .denied
        XCTAssertEqual(error("pulse:gone"), .denied)
        XCTAssertEqual(error("pulse:gone", LinuxCaptureDevices(microphone: nil)), .unavailable)
    }

    func testTheHostGivesTheMicrophoneOnce() throws {
        LinuxCaptureDevices.hostMicrophone = bus
        defer { LinuxCaptureDevices.hostMicrophone = nil }
        try start(nil, LinuxCaptureDevices()).stop()
        XCTAssertEqual(bus.asked, [nil])
        XCTAssertEqual(bus.closed, 1)
    }

    func testAChosenMicrophoneIsNeverReplacedByTheDefault() throws {
        let listings = [
            ["proc/asound/cards": " 2 [C920           ]: USB-Audio - HD Pro Webcam C920\n", "proc/asound/pcm": "02-03: USB Audio : USB Audio : capture 1\n"],
            ["sys/class/sound/card2/id": "C920\n", "sys/class/sound/pcmC2D3c/dev": "116:3\n"],
        ]
        for files in listings {
            bus.asked = []
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            for (path, text) in files {
                let file = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
            let devices = LinuxCaptureDevices(root: root, microphone: bus)
            try start(XCTUnwrap(devices.microphones.first).uniqueID, devices).stop()
            XCTAssertEqual(bus.asked, [2 << 8 | 3])
            XCTAssertEqual(error("hw:CARD=PCH,DEV=0", devices), .unavailable)
            XCTAssertEqual(bus.asked.count, 1)
        }
    }

    func testSoundArrivesInOrderOnTheQueueOfTheCaller() throws {
        let key = DispatchSpecificKey<Bool>()
        queue.setSpecific(key: key, value: true)
        var isOnQueue: [Bool] = []
        let microphone = try LinuxCaptureDevices(microphone: bus).startMicrophone(uniqueID: nil, on: queue) { [weak self] in
            isOnQueue.append(DispatchQueue.getSpecific(key: key) == true)
            self?.heard.append($0)
        }
        let blocks = (0 ..< 500).map { PlatformMicrophoneEvent.sound([UInt8($0 & 255), UInt8($0 >> 8)]) }
        blocks.forEach(bus.send)
        XCTAssertEqual(delivered(), blocks)
        XCTAssertEqual(isOnQueue, Array(repeating: true, count: 500))
        microphone.stop()
    }

    func testAnUnpluggedMicrophoneSaysSoOnceAfterItsLastSound() throws {
        let microphone = try start()
        [.sound([1, 0]), .sound([2, 0]), .lost, .sound([3, 0]), .lost].forEach(bus.send)
        XCTAssertEqual(delivered(), [.sound([1, 0]), .sound([2, 0]), .lost])
        XCTAssertEqual(bus.closed, 1)
        microphone.stop()
        XCTAssertEqual(bus.closed, 1)
    }

    func testARefusalIsThrownAndNothingArrives() {
        for refusal in [PlatformMicrophoneError.denied, .unavailable] {
            bus.refusal = refusal
            XCTAssertEqual(error(), refusal)
            bus.send(.lost)
        }
        XCTAssertEqual(error(nil, LinuxCaptureDevices()), .unavailable)
        XCTAssertEqual(delivered(), [])
    }

    func testAMicrophoneLostWhileItStartsIsClosed() throws {
        bus.beforeReturn = { [queue] in queue.sync {} }
        bus.early = [.sound([1, 0]), .lost]
        var microphone: PlatformMicrophone? = try start()
        XCTAssertNotNil(microphone)
        XCTAssertEqual(delivered(), bus.early)
        withExtendedLifetime(microphone) { XCTAssertEqual(bus.closed, 1) }
        microphone = nil
        XCTAssertEqual(bus.closed, 1)
    }

    func testStoppingInACallbackDropsWhatIsStillQueued() throws {
        var microphone: PlatformMicrophone?
        try queue.sync {
            microphone = try LinuxCaptureDevices(microphone: bus).startMicrophone(uniqueID: nil, on: queue) { [weak self] in
                self?.heard.append($0)
                microphone?.stop()
            }
            [.sound([1, 0]), .sound([2, 0]), .lost].forEach(bus.send)
        }
        XCTAssertEqual(delivered(), [.sound([1, 0])])
        XCTAssertEqual(bus.closed, 1)
        bus.send(.sound([4, 0]))
        XCTAssertEqual(delivered(), [.sound([1, 0])])
    }

    func testReleasingTheMicrophoneStopsIt() throws {
        var microphone: PlatformMicrophone? = try start()
        XCTAssertNotNil(microphone)
        microphone = nil
        bus.send(.sound([1, 0]))
        XCTAssertEqual(delivered(), [])
        XCTAssertEqual(bus.closed, 1)
    }
}
