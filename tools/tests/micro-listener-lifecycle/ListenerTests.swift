import Foundation
import SwiftSignalKit
import XCTest

typealias AudioUnit = OpaquePointer
typealias OSStatus = Int32
let noErr: OSStatus = 0
var stoppedUnits = 0
func AudioOutputUnitStop(_ unit: AudioUnit) -> OSStatus { stoppedUnits += 1; return noErr }
func AudioUnitUninitialize(_ unit: AudioUnit) -> OSStatus { noErr }
func AudioComponentInstanceDispose(_ unit: AudioUnit) -> OSStatus { noErr }

final class Queue {
    func isCurrent() -> Bool { true }
}
protocol RecoderContextRenderer: AnyObject {}
var holders: Set<Int32> = []
var contexts: Set<Int32> = []
func getNextRecorderContextId() -> Int32 { 7 }
func addAudioRecorderContext(_ id: Int32, _ context: RecoderContextRenderer) { contexts.insert(id) }
func removeAudioRecorderContext(_ id: Int32) { contexts.remove(id) }
func addAudioUnitHolder(_ id: Int32, _ queue: Queue, _ audioUnit: Atomic<AudioUnit?>) { holders.insert(id) }
func removeAudioUnitHolder(_ id: Int32) { holders.remove(id) }

final class AVCaptureDevice: Equatable {
    let uniqueID: String
    init(_ uniqueID: String) { self.uniqueID = uniqueID }
    static func ==(lhs: AVCaptureDevice, rhs: AVCaptureDevice) -> Bool { lhs.uniqueID == rhs.uniqueID }
}
struct Devices { let audioInput: [AVCaptureDevice] }
final class DevicesContext {
    let pipe = ValuePipe<Devices>()
    var signal: Signal<Devices, NoError> { pipe.signal() }
}
enum TelegramAccountManagerTypes {}
final class AccountManager<T> {}
struct VoiceCallSettings { let audioInputDeviceId: String? }
func voiceCallSettings(_ accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<VoiceCallSettings, NoError> { .single(VoiceCallSettings(audioInputDeviceId: nil)) }
func requestMicrophonePermission() -> Signal<Bool, NoError> { .single(true) }
func combineLatest<A, B, C>(queue: Queue, _ a: Signal<A, NoError>, _ b: Signal<B, NoError>, _ c: Signal<C, NoError>) -> Signal<(A, B, C), NoError> {
    combineLatest(a, b, c)
}

final class MicroListenerContextObject: RecoderContextRenderer {
    private let devicesDisposable = MetaDisposable()
    private let devices: DevicesContext
    private let accountManager: AccountManager<TelegramAccountManagerTypes>
    private var device: AVCaptureDevice?
    private var onSpeaking: ((Float) -> Void)?
    private var always: Bool = false
    private var paused: Bool = true
    private let id: Int32
    private let audioUnit = Atomic<AudioUnit?>(value: nil)
    private let queue: Queue
    var starts = 0

    private func start(_ device: AVCaptureDevice) {
        if self.device != device {
            self.device = device
            starts += 1
            _ = self.audioUnit.swap(OpaquePointer(bitPattern: 1))
        }
    }

__METHODS__
}

final class ListenerTests: XCTestCase {
    let devices = DevicesContext()
    let mic = AVCaptureDevice("mic")

    override func setUp() {
        super.setUp()
        holders = []
        contexts = []
        stoppedUnits = 0
    }

    func makeListener() -> MicroListenerContextObject {
        let listener = MicroListenerContextObject(queue: Queue(), devices: devices, accountManager: AccountManager())
        listener.resume(onSpeaking: { _ in }, always: true)
        devices.pipe.putNext(Devices(audioInput: [mic]))
        return listener
    }

    func testMeterKeepsItsRenderHolderWhenTheMicComesBack() {
        let listener = makeListener()
        devices.pipe.putNext(Devices(audioInput: []))
        devices.pipe.putNext(Devices(audioInput: [mic]))
        XCTAssertEqual(listener.starts, 2)
        XCTAssertTrue(holders.contains(7))
    }

    func testPauseAfterTheMicWasLostStopsListening() {
        let listener = makeListener()
        devices.pipe.putNext(Devices(audioInput: []))
        listener.pause()
        devices.pipe.putNext(Devices(audioInput: [mic]))
        XCTAssertEqual(listener.starts, 1)
    }

    func testLosingTheMicStopsTheUnit() {
        _ = makeListener()
        devices.pipe.putNext(Devices(audioInput: []))
        XCTAssertEqual(stoppedUnits, 1)
    }

    func testReleasedListenerUnregistersItsHolder() {
        var listener: MicroListenerContextObject? = makeListener()
        XCTAssertTrue(holders.contains(7))
        listener?.stop()
        listener = nil
        XCTAssertFalse(holders.contains(7))
        XCTAssertFalse(contexts.contains(7))
    }
}
