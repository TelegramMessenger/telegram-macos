#if os(Linux)
import Glibc
#else
import Darwin
#endif
import XCTest
@testable import AIAssistantUI

final class AIDuckWireTests: XCTestCase {
    private let messages: [DuckWire.Message] = [
        .hello(DuckWire.Hello(width: 242, height: 242, slots: 3, colorSpace: .displayP3)),
        .welcome(DuckWire.Welcome(status: .ok, slots: 3, width: 242, height: 242, slotBytes: 242 * 242 * 4, converts: true)),
        .render(DuckWire.Render(sequence: 7, slot: 1, width: 242, height: 242, style: 2, pose: "chat-\u{1F986}", sample: 12.5, dim: 0.25, lookX: 0.1, lookY: -0.1, adds: [DuckWire.Add(name: "beak:closed", value: -1), DuckWire.Add(name: "eye.L:closed_t", value: 0.5)])),
        .rendered(DuckWire.Rendered(sequence: 7, slot: 1, status: .ok, width: 242, height: 242, converted: true, beak: SIMD2<Float>(0.5, 0.25), micros: 1234)),
    ]

    private func drain(_ framer: inout DuckWire.Framer, into decoded: inout [DuckWire.Message]) {
        while let message = framer.next() {
            decoded.append(message)
        }
    }

    private func header(_ length: Int) -> [UInt8] {
        let value = UInt32(truncatingIfNeeded: length)
        return (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
    }

    func testFramerDecodesAStreamSplitAtEveryOffset() {
        let stream = messages.reduce(Data()) { $0 + DuckWire.encode($1) }
        for split in 0 ... stream.count {
            var framer = DuckWire.Framer()
            var decoded: [DuckWire.Message] = []
            framer.feed(stream.prefix(split))
            drain(&framer, into: &decoded)
            framer.feed(stream.dropFirst(split))
            drain(&framer, into: &decoded)
            XCTAssertEqual(decoded, messages, "split at \(split)")
            XCTAssertFalse(framer.broken)
        }
    }

    func testFramerFedOneByteAtATimeDecodesEveryMessage() {
        let stream = [UInt8](messages.reduce(Data()) { $0 + DuckWire.encode($1) })
        var framer = DuckWire.Framer()
        var decoded: [DuckWire.Message] = []
        for byte in stream {
            framer.feed(CollectionOfOne(byte))
            drain(&framer, into: &decoded)
        }
        XCTAssertEqual(decoded, messages)
        XCTAssertFalse(framer.broken)
    }

    func testFramerWaitsForATruncatedFrame() {
        let frame = [UInt8](DuckWire.encode(messages[2]))
        var framer = DuckWire.Framer()
        framer.feed([UInt8]())
        XCTAssertNil(framer.next())
        framer.feed(frame.prefix(3))
        XCTAssertNil(framer.next())
        framer.feed(frame[3 ..< frame.count - 1])
        XCTAssertNil(framer.next())
        XCTAssertFalse(framer.broken)
        framer.feed(frame.suffix(1))
        XCTAssertEqual(framer.next(), messages[2])
        XCTAssertNil(framer.next())
    }

    func testFramerRejectsEmptyOversizedAndUndecodableFrames() {
        var empty = DuckWire.Framer()
        empty.feed(header(0))
        XCTAssertNil(empty.next())
        XCTAssertTrue(empty.broken)

        var oversized = DuckWire.Framer()
        oversized.feed(header(DuckWire.maximumPayload + 1))
        XCTAssertNil(oversized.next())
        XCTAssertTrue(oversized.broken)

        var largest = DuckWire.Framer()
        largest.feed(header(DuckWire.maximumPayload) + [UInt8](repeating: 0, count: 16))
        XCTAssertNil(largest.next())
        XCTAssertFalse(largest.broken)

        var unknown = DuckWire.Framer()
        unknown.feed(header(1) + [9])
        XCTAssertNil(unknown.next())
        XCTAssertTrue(unknown.broken)

        var trailing = DuckWire.Framer()
        let frame = [UInt8](DuckWire.encode(messages[3]))
        trailing.feed(header(frame.count - 3) + frame[4...] + [0])
        XCTAssertNil(trailing.next())
        XCTAssertTrue(trailing.broken)

        var short = DuckWire.Framer()
        short.feed(header(frame.count - 5) + frame[4 ..< frame.count - 1])
        XCTAssertNil(short.next())
        XCTAssertTrue(short.broken)

        var broken = DuckWire.Framer()
        broken.feed(header(0) + [UInt8](DuckWire.encode(messages[0])))
        XCTAssertNil(broken.next())
        XCTAssertNil(broken.next())
        XCTAssertTrue(broken.broken)
    }

    func testRightsControlHasTheKernelLayout() {
        #if os(Linux)
        XCTAssertEqual(DuckWire.rightsControl(passing: [7]), [20, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 7, 0, 0, 0])
        XCTAssertEqual(DuckWire.rightsControl(passing: []), [16, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(DuckWire.rightsControl(passing: [3, -1]), [24, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])
        #else
        XCTAssertEqual(DuckWire.rightsControl(passing: [7]), [16, 0, 0, 0, 0xFF, 0xFF, 0, 0, 1, 0, 0, 0, 7, 0, 0, 0])
        XCTAssertEqual(DuckWire.rightsControl(passing: []), [12, 0, 0, 0, 0xFF, 0xFF, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(DuckWire.rightsControl(passing: [3, -1]), [20, 0, 0, 0, 0xFF, 0xFF, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])
        #endif
        XCTAssertEqual(DuckWire.rightsControl(passing: [7]).count, MemoryLayout<cmsghdr>.size + MemoryLayout<Int32>.size)
    }

    func testOneDescriptorIsAccepted() {
        let control = DuckWire.rightsControl(passing: [7])
        let parsed = DuckWire.passedDescriptors(in: control, length: control.count, truncated: false)
        XCTAssertEqual(parsed.descriptors, [7])
        XCTAssertTrue(parsed.valid)
        let alignment = MemoryLayout<cmsghdr>.alignment
        let paddedLength = (control.count + alignment - 1) & ~(alignment - 1)
        let padded = DuckWire.passedDescriptors(in: control + [UInt8](repeating: 0, count: paddedLength - control.count), length: paddedLength, truncated: false)
        XCTAssertEqual(padded.descriptors, [7])
        XCTAssertTrue(padded.valid)
        let none = DuckWire.passedDescriptors(in: [], length: 0, truncated: false)
        XCTAssertEqual(none.descriptors, [])
        XCTAssertTrue(none.valid)
    }

    func testTruncatedOversizedAndMalformedControlIsRefused() {
        let control = DuckWire.rightsControl(passing: [7])
        func parse(_ bytes: [UInt8], _ length: Int, truncated: Bool = false) -> [Int32]? {
            let parsed = DuckWire.passedDescriptors(in: bytes, length: length, truncated: truncated)
            return parsed.valid ? parsed.descriptors : nil
        }
        func refused(_ bytes: [UInt8], _ length: Int, truncated: Bool = false) -> [Int32] {
            let parsed = DuckWire.passedDescriptors(in: bytes, length: length, truncated: truncated)
            XCTAssertFalse(parsed.valid)
            return parsed.descriptors
        }
        XCTAssertEqual(refused([], 0, truncated: true), [])
        XCTAssertEqual(refused(control, control.count, truncated: true), [7])
        for length in 1 ..< MemoryLayout<cmsghdr>.size {
            XCTAssertEqual(refused(Array(control.prefix(length)), length), [])
        }
        XCTAssertEqual(refused(Array(control.prefix(MemoryLayout<cmsghdr>.size)), MemoryLayout<cmsghdr>.size), [])
        XCTAssertEqual(refused(Array(control.prefix(MemoryLayout<cmsghdr>.size + 3)), MemoryLayout<cmsghdr>.size + 3), [])
        XCTAssertEqual(refused(control, 4096), [7])
        XCTAssertEqual(refused(control + [UInt8](repeating: 0, count: 2032), 2048), [7])
        let two = DuckWire.rightsControl(passing: [7, 8])
        XCTAssertEqual(refused(two, two.count), [7, 8])
        let empty = DuckWire.rightsControl(passing: [])
        XCTAssertEqual(refused(empty, empty.count), [])
        let levelOffset = MemoryLayout<cmsghdr>.offset(of: \.cmsg_level) ?? 0
        let typeOffset = MemoryLayout<cmsghdr>.offset(of: \.cmsg_type) ?? 0
        var wrongLevel = control
        wrongLevel[levelOffset] = 0
        XCTAssertEqual(refused(wrongLevel, control.count), [])
        var wrongType = control
        wrongType[typeOffset] = 2
        XCTAssertEqual(refused(wrongType, control.count), [])
        var longer = control
        longer[0] = 0
        longer[1] = 8
        XCTAssertEqual(refused(longer, control.count), [7])
        var shorter = control
        shorter[0] = 13
        XCTAssertEqual(refused(shorter, control.count), [])
        XCTAssertEqual(parse(control, control.count), [7])
    }

    func testFramesAndDescriptorsCrossARealSocket() throws {
        var pair: [Int32] = [-1, -1]
        #if os(Linux)
        let streamType = Int32(SOCK_STREAM.rawValue)
        #else
        let streamType = SOCK_STREAM
        #endif
        XCTAssertEqual(socketpair(AF_UNIX, streamType, 0, &pair), 0)
        defer {
            close(pair[0])
            close(pair[1])
        }
        XCTAssertTrue(DuckWire.send(pair[0], Data()))
        XCTAssertTrue(DuckWire.send(pair[0], DuckWire.encode(messages[3])))
        var framer = DuckWire.Framer()
        var descriptors: [Int32] = []
        XCTAssertGreaterThan(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), 0)
        XCTAssertEqual(framer.next(), messages[3])
        XCTAssertEqual(descriptors, [])

        var template = Array("/tmp/dkw-XXXXXX".utf8CString)
        let file = mkstemp(&template)
        unlink(String(cString: template))
        defer { close(file) }
        XCTAssertTrue(AIDuckRemoteTests.sendDescriptors(pair[0], DuckWire.encode(messages[1]), [file]))
        XCTAssertGreaterThan(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), 0)
        XCTAssertEqual(framer.next(), messages[1])
        XCTAssertEqual(descriptors.count, 1)
        var sent = stat()
        var received = stat()
        XCTAssertEqual(fstat(file, &sent), 0)
        XCTAssertEqual(fstat(try XCTUnwrap(descriptors.first), &received), 0)
        XCTAssertEqual(sent.st_ino, received.st_ino)
        descriptors.forEach { close($0) }
        descriptors = []

        XCTAssertTrue(AIDuckRemoteTests.sendDescriptors(pair[0], DuckWire.encode(messages[1]), [file, file]))
        XCTAssertEqual(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), -1)
        XCTAssertEqual(descriptors, [])
        XCTAssertNil(framer.next())
    }
}
