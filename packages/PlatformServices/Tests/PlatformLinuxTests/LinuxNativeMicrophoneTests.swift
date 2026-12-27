import PlatformLinux
import PlatformServices
import XCTest

final class LinuxNativeMicrophoneTests: XCTestCase {
    private final class Library {
        var answer: Int32 = 0
        var asked: [Int32] = []
        var askedNames: [String] = []
        var listing: [UInt8]? = nil
        var listed: [Int] = []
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
            }, close: { self.closed.append($0) }, list: { bytes in
                self.listed.append(bytes.count)
                guard let listing = self.listing else { return -1 }
                if listing.count <= bytes.count { bytes.replaceSubrange(0 ..< listing.count, with: listing) }
                return listing.count
            }, openNamed: { id, name, changed in
                (self.id, self.changed) = (id, changed)
                self.askedNames.append(name)
                return self.answer
            })
        }
    }

    private let library = Library()
    private var heard: [PlatformMicrophoneEvent] = []

    private func record(_ device: UInt32? = nil) throws -> PlatformObservation { try library.microphone().record(device: device) { [weak self] in self?.heard.append($0) } }

    func testTheSoundServerListsItsMicrophonesOnePerLine() {
        let microphone = library.microphone()
        XCTAssertNil(microphone.sources)
        library.listing = Array("alsa_input.pci\tBuilt-in Audio\nbluez_input.headset\tHead\tset\n\tnameless\nbroken\n".utf8)
        XCTAssertEqual(microphone.sources, [LinuxSoundSource(name: "alsa_input.pci", title: "Built-in Audio"), LinuxSoundSource(name: "bluez_input.headset", title: "Head\tset")])
        library.listing = Array(String(repeating: "m\tMicrophone\n", count: 2_000).utf8)
        XCTAssertEqual(microphone.sources?.count, 2_000)
        XCTAssertEqual(library.listed.suffix(2), [16_384, 26_000])
        XCTAssertNil(LinuxNativeMicrophone(open: { _, _, _ in 0 }, take: { _, _ in 0 }, close: { _ in }).sources)
    }

    func testAMicrophoneOfTheServerIsOpenedByItsName() throws {
        library.blocks = [0: [5, 6]]
        let recording = try library.microphone().record(source: "bluez_input.headset") { [weak self] in self?.heard.append($0) }
        library.changed(library.id)
        XCTAssertEqual(heard, [.sound([5, 6])])
        XCTAssertEqual(library.askedNames, ["bluez_input.headset"])
        XCTAssertEqual(library.asked, [])
        recording.cancel()
        XCTAssertEqual(library.closed, [library.id])
        library.answer = 1
        XCTAssertThrowsError(try library.microphone().record(source: "x") { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .denied) }
        let old = LinuxNativeMicrophone(open: { _, _, _ in 0 }, take: { _, _ in 0 }, close: { _ in })
        XCTAssertThrowsError(try old.record(source: "x") { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .unavailable) }
    }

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
