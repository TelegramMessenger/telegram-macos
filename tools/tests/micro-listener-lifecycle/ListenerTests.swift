import AudioToolbox
import CoreAudio
import Foundation
import SwiftSignalKit
import XCTest

public final class DevicesContext {
    let changes = ValuePipe<Void>()

    var signal: Signal<Void, NoError> { changes.signal() }

    func update() { changes.putNext(()) }
}

private final class AudioFixture {
    var authorized = true
    var deviceID = AudioDeviceID(77)
    var sampleRate: Float64 = 44_100
    var bindSucceeds = true
    var startSucceeds = true
    var requestedUIDs: [String] = []
    var selectedDevices: [AudioDeviceID] = []
    var configuredRates: [Float64] = []
    var starts = 0
    var stops = 0
    var uninitializes = 0
    var disposes = 0
    var holders: [Int32: Atomic<AudioUnit?>] = [:]
    var contexts: Set<Int32> = []
}

private var audio = AudioFixture()

private func requestMicrophonePermission() -> Signal<Bool, NoError> { .single(audio.authorized) }

private protocol RecoderContextRenderer: AnyObject {
    func processAndDisposeAudioBuffer(_ buffer: AudioBuffer)
}

private func getNextRecorderContextId() -> Int32 { 7 }

private func addAudioRecorderContext(_ id: Int32, _ context: RecoderContextRenderer) {
    audio.contexts.insert(id)
}

private func removeAudioRecorderContext(_ id: Int32) {
    audio.contexts.remove(id)
}

private func addAudioUnitHolder(_ id: Int32, _ queue: Queue, _ audioUnit: Atomic<AudioUnit?>) {
    audio.holders[id] = audioUnit
}

private func removeAudioUnitHolder(_ id: Int32) {
    audio.holders.removeValue(forKey: id)
}

private func audioRecorderNativeStreamDescription(_ sampleRate: Float64) -> AudioStreamBasicDescription {
    var format = AudioStreamBasicDescription()
    format.mSampleRate = sampleRate
    return format
}

private func rendererInputProc(refCon: UnsafeMutableRawPointer, ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, inTimeStamp: UnsafePointer<AudioTimeStamp>, inBusNumber: UInt32, inNumberFrames: UInt32, ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    noErr
}

private func checkSize<T>(_ size: UInt32, for type: T.Type, file: StaticString = #filePath, line: UInt = #line) -> Bool {
    let expected = UInt32(MemoryLayout<T>.size)
    XCTAssertEqual(size, expected, file: file, line: line)
    return size == expected
}

private func AudioObjectGetPropertyData(_ object: AudioObjectID, _ address: UnsafePointer<AudioObjectPropertyAddress>, _ qualifierSize: UInt32, _ qualifier: UnsafeRawPointer?, _ size: UnsafeMutablePointer<UInt32>, _ result: UnsafeMutableRawPointer) -> OSStatus {
    XCTAssertEqual(address.pointee.mScope, kAudioObjectPropertyScopeGlobal)
    XCTAssertEqual(address.pointee.mElement, kAudioObjectPropertyElementMain)
    switch address.pointee.mSelector {
    case kAudioHardwarePropertyTranslateUIDToDevice:
        XCTAssertEqual(object, AudioObjectID(kAudioObjectSystemObject))
        XCTAssertNotNil(qualifier)
        guard let qualifier, checkSize(qualifierSize, for: CFString.self), checkSize(size.pointee, for: AudioDeviceID.self) else { return -1 }
        audio.requestedUIDs.append(qualifier.load(as: CFString.self) as String)
        result.storeBytes(of: audio.deviceID, as: AudioDeviceID.self)
    case kAudioDevicePropertyNominalSampleRate:
        XCTAssertEqual(object, audio.deviceID)
        XCTAssertEqual(qualifierSize, 0)
        XCTAssertNil(qualifier)
        guard checkSize(size.pointee, for: Float64.self) else { return -1 }
        result.storeBytes(of: audio.sampleRate, as: Float64.self)
    default:
        XCTFail("Unexpected CoreAudio property \(address.pointee.mSelector)")
        return -1
    }
    return noErr
}

private func AudioObjectSetPropertyData(_ object: AudioObjectID, _ address: UnsafePointer<AudioObjectPropertyAddress>, _ qualifierSize: UInt32, _ qualifier: UnsafeRawPointer?, _ size: UInt32, _ data: UnsafeRawPointer) -> OSStatus {
    XCTFail("The microphone preview wrote to a hardware property")
    return -1
}

private func AudioComponentFindNext(_ component: AudioComponent?, _ description: UnsafePointer<AudioComponentDescription>) -> AudioComponent? {
    XCTAssertEqual(description.pointee.componentSubType, kAudioUnitSubType_HALOutput)
    return AudioComponent(bitPattern: 1)
}

private func AudioComponentInstanceNew(_ component: AudioComponent, _ instance: UnsafeMutablePointer<AudioComponentInstance?>) -> OSStatus {
    instance.pointee = AudioComponentInstance(bitPattern: 2)
    return noErr
}

private func AudioComponentInstanceDispose(_ instance: AudioComponentInstance) -> OSStatus {
    audio.disposes += 1
    return noErr
}

private func AudioUnitSetProperty(_ unit: AudioUnit, _ property: AudioUnitPropertyID, _ scope: AudioUnitScope, _ bus: AudioUnitElement, _ value: UnsafeRawPointer, _ size: UInt32) -> OSStatus {
    switch property {
    case kAudioOutputUnitProperty_CurrentDevice:
        XCTAssertEqual(scope, kAudioUnitScope_Global)
        XCTAssertEqual(bus, 0)
        guard checkSize(size, for: AudioDeviceID.self) else { return -1 }
        audio.selectedDevices.append(value.load(as: AudioDeviceID.self))
        if !audio.bindSucceeds { return -1 }
    case kAudioUnitProperty_StreamFormat:
        XCTAssertEqual(scope, kAudioUnitScope_Output)
        XCTAssertEqual(bus, 1)
        guard checkSize(size, for: AudioStreamBasicDescription.self) else { return -1 }
        audio.configuredRates.append(value.load(as: AudioStreamBasicDescription.self).mSampleRate)
    default:
        break
    }
    return noErr
}

private func AudioUnitInitialize(_ unit: AudioUnit) -> OSStatus { noErr }

private func AudioUnitUninitialize(_ unit: AudioUnit) -> OSStatus {
    audio.uninitializes += 1
    return noErr
}

private func AudioOutputUnitStart(_ unit: AudioUnit) -> OSStatus {
    audio.starts += 1
    return audio.startSucceeds ? noErr : -1
}

private func AudioOutputUnitStop(_ unit: AudioUnit) -> OSStatus {
    audio.stops += 1
    return noErr
}

final class ListenerTests: XCTestCase {
    private let listenerQueue = Queue(name: "micro-listener-tests")
    private let devices = DevicesContext()
    private let microphoneUID = "usb-microphone"

    override func setUp() {
        super.setUp()
        audio = AudioFixture()
    }

    private func makeListener(onSpeaking: @escaping (Float) -> Void = { _ in }) -> MicroListenerContextObject {
        let listener = MicroListenerContextObject(queue: listenerQueue, devices: devices, deviceUID: microphoneUID)
        listener.resume(onSpeaking: onSpeaking, always: true)
        devices.update()
        return listener
    }

    func testMeterKeepsItsRenderHolderWhenTheMicComesBack() {
        listenerQueue.sync {
            var levels: [Float] = []
            let listener = makeListener(onSpeaking: { levels.append($0) })
            audio.deviceID = kAudioObjectUnknown
            devices.update()
            XCTAssertEqual(levels, [0])
            XCTAssertTrue(audio.holders.keys.contains(7))
            XCTAssertNil(audio.holders[7]?.with { $0 })

            audio.deviceID = 81
            devices.update()
            devices.update()
            XCTAssertEqual(audio.selectedDevices, [77, 81])
            XCTAssertEqual(audio.starts, 2)
            XCTAssertNotNil(audio.holders[7]?.with { $0 })
            withExtendedLifetime(listener) {}
        }
    }

    func testPauseAfterTheMicWasLostStopsListening() {
        listenerQueue.sync {
            let listener = makeListener()
            audio.deviceID = kAudioObjectUnknown
            devices.update()
            listener.pause()
            audio.deviceID = 77
            devices.update()
            XCTAssertEqual(audio.starts, 1)
            XCTAssertEqual(audio.requestedUIDs, [microphoneUID, microphoneUID])
            withExtendedLifetime(listener) {}
        }
    }

    func testLosingTheMicStopsTheUnit() {
        listenerQueue.sync {
            let listener = makeListener()
            audio.deviceID = kAudioObjectUnknown
            devices.update()
            XCTAssertEqual(audio.stops, 1)
            XCTAssertEqual(audio.uninitializes, 1)
            XCTAssertEqual(audio.disposes, 1)
            withExtendedLifetime(listener) {}
        }
    }

    func testReleasedListenerUnregistersItsHolder() {
        listenerQueue.sync {
            var listener: MicroListenerContextObject? = makeListener()
            XCTAssertNotNil(listener)
            XCTAssertTrue(audio.holders.keys.contains(7))
            listener = nil
            XCTAssertFalse(audio.holders.keys.contains(7))
            XCTAssertFalse(audio.contexts.contains(7))
            XCTAssertEqual(audio.disposes, 1)
        }
    }

    func testBindsTheRequestedUIDUsingTheDevicesNominalRate() {
        listenerQueue.sync {
            let listener = makeListener()
            XCTAssertEqual(audio.requestedUIDs, [microphoneUID])
            XCTAssertEqual(audio.selectedDevices, [77])
            XCTAssertEqual(audio.configuredRates, [44_100])
            withExtendedLifetime(listener) {}
        }
    }

    func testDeniedPermissionDoesNotResolveOrBindTheUID() {
        listenerQueue.sync {
            audio.authorized = false
            let listener = makeListener()
            XCTAssertTrue(audio.requestedUIDs.isEmpty)
            XCTAssertTrue(audio.selectedDevices.isEmpty)
            XCTAssertEqual(audio.starts, 0)
            withExtendedLifetime(listener) {}
        }
    }

    func testFailedBindingDisposesTheUnitAndRetriesOnDeviceUpdate() {
        listenerQueue.sync {
            audio.bindSucceeds = false
            let listener = makeListener()
            XCTAssertEqual(audio.disposes, 1)
            XCTAssertEqual(audio.uninitializes, 0)
            XCTAssertEqual(audio.starts, 0)
            XCTAssertNil(audio.holders[7]?.with { $0 })

            audio.bindSucceeds = true
            devices.update()
            XCTAssertEqual(audio.selectedDevices, [77, 77])
            XCTAssertEqual(audio.starts, 1)
            XCTAssertNotNil(audio.holders[7]?.with { $0 })
            withExtendedLifetime(listener) {}
        }
    }

    func testFailedStartUninitializesTheUnitAndRetriesOnDeviceUpdate() {
        listenerQueue.sync {
            audio.startSucceeds = false
            let listener = makeListener()
            XCTAssertEqual(audio.stops, 1)
            XCTAssertEqual(audio.uninitializes, 1)
            XCTAssertEqual(audio.disposes, 1)
            XCTAssertNil(audio.holders[7]?.with { $0 })

            audio.startSucceeds = true
            devices.update()
            XCTAssertEqual(audio.starts, 2)
            XCTAssertNotNil(audio.holders[7]?.with { $0 })
            withExtendedLifetime(listener) {}
        }
    }
}
