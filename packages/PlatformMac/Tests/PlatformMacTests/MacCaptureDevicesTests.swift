import AVFoundation
import CoreAudio
import ObjectiveC
import PlatformServices
import UniformTypeIdentifiers
import XCTest
@testable import PlatformMac

private final class VideoCamera: AVCaptureDevice {
    static let shared = class_createInstance(VideoCamera.self, 0) as! VideoCamera
    override func hasMediaType(_ mediaType: AVMediaType) -> Bool { mediaType == .video }
    override func value(forKey key: String) -> Any? { nil }
}

private final class MuxedCamera: AVCaptureDevice {
    static let shared = class_createInstance(MuxedCamera.self, 0) as! MuxedCamera
    override func hasMediaType(_ mediaType: AVMediaType) -> Bool { mediaType == .muxed }
}

final class MacCaptureDevicesTests: XCTestCase {
    private let devices = MacCaptureDevices()

    func testOnlyVideoCamerasAreMirrored() {
        XCTAssertTrue(VideoCamera.shared.mirrorsPreview)
        XCTAssertFalse(MuxedCamera.shared.mirrorsPreview)
    }

    func testListsMatchTheSystem() {
        let usable = { (type: AVMediaType) in AVCaptureDevice.devices(for: type).filter { $0.isConnected && !$0.isSuspended }.map(\.uniqueID) }
        XCTAssertEqual(devices.cameras(includingMuxed: false).map { $0.uniqueID }, usable(.video))
        XCTAssertEqual(devices.cameras(includingMuxed: true).map { $0.uniqueID }, usable(.video) + usable(.muxed))
        XCTAssertEqual(devices.microphones.map { $0.uniqueID }, AVCaptureDevice.devices(for: .audio).map(\.uniqueID))
        XCTAssertEqual(devices.defaultCamera?.uniqueID, AVCaptureDevice.default(for: .video)?.uniqueID)
        for output in devices.audioOutputs {
            XCTAssertEqual(MacAudioObject.uniqueID(output.id), output.uniqueID)
        }
    }

    func testTheDefaultMicrophoneIsFoundWithoutAskingTheSystemToCreateIt() {
        let id = MacAudioObject.defaultDevice(kAudioHardwarePropertyDefaultInputDevice).map(MacAudioObject.uniqueID)
        let microphones = devices.microphones.map { $0.uniqueID }
        XCTAssertEqual(devices.defaultMicrophone?.uniqueID, microphones.first { $0 == id } ?? microphones.first)
    }

    func testDeviceChangesArriveUntilTheObservationIsCancelled() {
        let queue = DispatchQueue(label: "devices")
        var changes = 0
        let observation = devices.observeChanges(on: queue) { changes += 1 }
        queue.sync {}
        let before = changes
        for name in [Notification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            NotificationCenter.default.post(name: name, object: nil)
        }
        XCTAssertGreaterThanOrEqual(changes, before + 2)
        observation.cancel()
        let after = changes
        NotificationCenter.default.post(name: .AVCaptureDeviceWasConnected, object: nil)
        XCTAssertEqual(changes, after)
    }

    func testARepeatingSoundKeepsItsRepeatCountAndRejectsAMissingFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("tone.wav")
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410))
        buffer.frameLength = 4410
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) }
        for repeats in [-1, 1, 3] {
            let sound = try XCTUnwrap(MacFeedback().repeatingSound(contentsOf: url, repeats: repeats) as? MacRepeatingSound)
            XCTAssertEqual(sound.player.numberOfLoops, repeats)
        }
        XCTAssertNil(MacFeedback().repeatingSound(contentsOf: folder.appendingPathComponent("missing.wav"), repeats: 1))
    }

    @available(macOS 13.0, *)
    private func photo(_ file: URL, _ type: UTType) -> MacPhoto {
        let provider = NSItemProvider()
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(file, false, nil)
            return nil
        }
        return MacPhoto(provider)
    }

    func testPhotosAreCopiedWithAnExtensionThatMatchesTheirType() throws {
        guard #available(macOS 13.0, *) else { throw XCTSkip("needs macOS 13") }
        XCTAssertEqual(MacPhoto.mediaType(for: ["public.heic", "com.apple.quicktime-movie"]), .quickTimeMovie)
        XCTAssertEqual(MacPhoto.mediaType(for: ["com.apple.live-photo", "public.heic", "com.apple.quicktime-movie"]), .heic)
        XCTAssertNil(MacPhoto.mediaType(for: ["public.plain-text"]))
        XCTAssertEqual(MacPhoto.fileExtension(of: URL(fileURLWithPath: "/a.JPG"), as: .jpeg), "JPG")
        XCTAssertEqual(MacPhoto.fileExtension(of: URL(fileURLWithPath: "/a.txt"), as: .png), "png")
        XCTAssertEqual(MacPhoto.fileExtension(of: URL(fileURLWithPath: "/a"), as: .movie), "mov")
        XCTAssertEqual(MacPhoto.fileExtension(of: URL(fileURLWithPath: "/a"), as: .image), "jpg")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.png")
        try Data([1, 2, 3]).write(to: source)
        let copied = expectation(description: "copied")
        var result: URL?
        let request = photo(source, .png).copy(into: folder) { result = $0; copied.fulfill() }
        wait(for: [copied], timeout: 10)
        withExtendedLifetime(request) {}
        let url = try XCTUnwrap(result)
        XCTAssertEqual(url.pathExtension, "png")
        XCTAssertNotEqual(url, source)
        XCTAssertEqual(try Data(contentsOf: url), Data([1, 2, 3]))

        var rejected: [URL?] = []
        XCTAssertNil(photo(source, .plainText).copy(into: folder) { rejected.append($0) })
        XCTAssertEqual(rejected, [nil])
    }
}
