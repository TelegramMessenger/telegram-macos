import CoreAudio
import Foundation
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacCallSoundTests: XCTestCase {
    private func streams(_ sounds: [(channels: UInt32, samples: [Float])], includesMicrophone: Bool) -> [PlatformCallStream] {
        let copies = sounds.map { NSMutableData(bytes: $0.samples, length: $0.samples.count * MemoryLayout<Float>.size) }
        let buffers = zip(sounds, copies).map { AudioBuffer(mNumberChannels: $0.channels, mDataByteSize: UInt32($1.length), mData: $1.mutableBytes) }
        return withExtendedLifetime(copies) { MacCallSound.streams(buffers, tapIndex: sounds.count - 1, includesMicrophone: includesMicrophone) }
    }

    func testTheTapIsTheRemoteSideAndTheMicrophoneIsLeftOutOnRequest() {
        let sounds: [(channels: UInt32, samples: [Float])] = [(1, [0.5, -0.5]), (2, [0.1, 0.2, 0.3, 0.4])]
        let microphone = PlatformCallStream(samples: [0.5, -0.5], channels: 1, isRemote: false)
        let remote = PlatformCallStream(samples: [0.1, 0.2, 0.3, 0.4], channels: 2, isRemote: true)
        XCTAssertEqual(streams(sounds, includesMicrophone: true), [microphone, remote])
        XCTAssertEqual(streams(sounds, includesMicrophone: false), [remote])
    }

    func testBuffersWithoutChannelsAreSkippedAndPartialFramesAreCut() {
        let sounds: [(channels: UInt32, samples: [Float])] = [(0, [0.5]), (2, [0.1, 0.2, 0.3])]
        XCTAssertEqual(streams(sounds, includesMicrophone: true), [PlatformCallStream(samples: [0.1, 0.2], channels: 2, isRemote: true)])
    }

    func testTheCallIsHeardFromTheSystemThatCanTapAProcess() {
        let sound = (MacPlatform() as PlatformServicing).callSound
        if #available(macOS 14.2, *) {
            XCTAssertTrue(sound.isSupported)
        } else {
            XCTAssertFalse(sound.isSupported)
        }
    }
}
