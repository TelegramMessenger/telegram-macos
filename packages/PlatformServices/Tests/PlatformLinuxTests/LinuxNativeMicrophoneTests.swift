import PlatformLinux
import PlatformServices
import XCTest

final class LinuxNativeMicrophoneTests: XCTestCase {
    private final class Library {
        var answer: Int32 = 0
        var asked: [Int32] = []
        var closed: [UInt32] = []
        var blocks: [Int: [UInt8]] = [:]
        var isLost = false
        var changed: LinuxNativeMicrophone.Changed = { _ in }
        private(set) var id: UInt32 = 0
        private var next = 0

        func microphone() -> LinuxNativeMicrophone {
            LinuxNativeMicrophone(open: { id, device, changed in
                (self.id, self.changed) = (id, changed)
                self.asked.append(device)
                return self.answer
            }, take: { _, samples in
                guard let block = self.blocks[self.next] else { return self.isLost ? -1 : 0 }
                self.next += 1
                samples.replaceSubrange(0 ..< block.count, with: block)
                return block.count
            }, close: { self.closed.append($0) })
        }
    }

    private let library = Library()
    private var heard: [PlatformMicrophoneEvent] = []

    private func record(_ device: UInt32? = nil) throws -> PlatformObservation { try library.microphone().record(device: device) { [weak self] in self?.heard.append($0) } }

    func testEveryWaitingBlockIsReadOnOneCall() throws {
        library.blocks = [0: [1, 2], 1: [3, 4, 5, 6]]
        let recording = try record()
        library.changed(library.id)
        XCTAssertEqual(heard, [.sound([1, 2]), .sound([3, 4, 5, 6])])
        XCTAssertEqual(library.asked, [-1])
        recording.cancel()
        library.blocks[2] = [7, 8]
        library.changed(library.id)
        XCTAssertEqual(heard.count, 2)
        XCTAssertEqual(library.closed, [library.id])
    }

    func testALostMicrophoneIsToldAfterItsLastSound() throws {
        (library.blocks, library.isLost) = ([0: [1, 0]], true)
        let recording = try record(515)
        library.changed(library.id)
        XCTAssertEqual(heard, [.sound([1, 0]), .lost])
        XCTAssertEqual(library.asked, [515])
        recording.cancel()
    }

    func testARefusedMicrophoneIsClosedAndKeepsNoReader() {
        for (answer, expected) in [(1, .denied), (2, .unavailable)] as [(Int32, PlatformMicrophoneError)] {
            library.answer = answer
            XCTAssertThrowsError(try record()) { XCTAssertEqual($0 as? PlatformMicrophoneError, expected) }
            XCTAssertEqual(library.closed.last, library.id)
            library.blocks = [0: [1, 0]]
            library.changed(library.id)
        }
        XCTAssertEqual(library.closed.count, 2)
        XCTAssertEqual(heard, [])
    }

    func testRecordingsDoNotHearEachOther() throws {
        let other = Library()
        var otherHeard: [PlatformMicrophoneEvent] = []
        let first = try record(), second = try other.microphone().record(device: nil) { otherHeard.append($0) }
        XCTAssertNotEqual(library.id, other.id)
        other.blocks = [0: [9, 0]]
        other.changed(other.id)
        XCTAssertEqual(heard, [])
        XCTAssertEqual(otherHeard, [.sound([9, 0])])
        first.cancel()
        second.cancel()
    }
}
