import Foundation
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

    private static func rightsControl(passing descriptors: [Int32], declaredLength: Int? = nil) -> [UInt8] {
        let length = MemoryLayout<cmsghdr>.size + descriptors.count * MemoryLayout<Int32>.size
        let mask = MemoryLayout<cmsghdr>.alignment - 1
        var control: [UInt8] = []
        func append<Word: FixedWidthInteger>(_ word: Word) {
            for index in 0 ..< MemoryLayout<Word>.size {
                control.append(UInt8(truncatingIfNeeded: word.littleEndian >> (index * 8)))
            }
        }
        var header = cmsghdr()
        header.cmsg_len = numericCast(declaredLength ?? length)
        append(header.cmsg_len)
        append(SOL_SOCKET)
        append(Int32(SCM_RIGHTS))
        descriptors.forEach { append($0) }
        control.append(contentsOf: repeatElement(0, count: ((length + mask) & ~mask) - length))
        return control
    }

    static func sendDescriptors(_ socket: Int32, _ data: Data, _ descriptors: [Int32]) -> Bool {
        let rights = rightsControl(passing: descriptors)
        let space = rights.count
        let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: 8)
        defer { control.deallocate() }
        memcpy(control, rights, space)
        var bytes = [UInt8](data)
        return bytes.withUnsafeMutableBytes { raw -> Bool in
            var vector = iovec(iov_base: raw.baseAddress, iov_len: raw.count)
            return withUnsafeMutablePointer(to: &vector) { pointer -> Bool in
                var message = msghdr()
                message.msg_iov = pointer
                message.msg_iovlen = 1
                message.msg_control = control
                message.msg_controllen = numericCast(space)
                return sendmsg(socket, &message, 0) == raw.count
            }
        }
    }

    func testRightsControlHasTheKernelLayout() {
        #if os(Linux)
        XCTAssertEqual(Self.rightsControl(passing: [7]).count, MemoryLayout<cmsghdr>.size + MemoryLayout<cmsghdr>.alignment)
        #else
        XCTAssertEqual(Self.rightsControl(passing: [7]), [16, 0, 0, 0, 0xFF, 0xFF, 0, 0, 1, 0, 0, 0, 7, 0, 0, 0])
        XCTAssertEqual(Self.rightsControl(passing: []), [12, 0, 0, 0, 0xFF, 0xFF, 0, 0, 1, 0, 0, 0])
        XCTAssertEqual(Self.rightsControl(passing: [3, -1]), [20, 0, 0, 0, 0xFF, 0xFF, 0, 0, 1, 0, 0, 0, 3, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertEqual(Self.rightsControl(passing: [7]).count, MemoryLayout<cmsghdr>.size + MemoryLayout<Int32>.size)
        #endif
    }

    func testOneDescriptorIsAccepted() {
        let control = Self.rightsControl(passing: [7])
        let parsed = DuckWire.passedDescriptors(in: control, length: control.count, truncated: false)
        XCTAssertEqual(parsed.descriptors, [7])
        XCTAssertTrue(parsed.valid)
        let none = DuckWire.passedDescriptors(in: [], length: 0, truncated: false)
        XCTAssertEqual(none.descriptors, [])
        XCTAssertTrue(none.valid)
    }

    func testTruncatedOversizedAndMalformedControlIsRefused() {
        let control = Self.rightsControl(passing: [7])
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
        let header = MemoryLayout<cmsghdr>.size
        XCTAssertEqual(refused(Array(control.prefix(header)), header), [])
        XCTAssertEqual(refused(Array(control.prefix(header + 3)), header + 3), [])
        XCTAssertEqual(refused(control, 4096), [7])
        XCTAssertEqual(refused(control + [UInt8](repeating: 0, count: 2048), 2048), [7])
        let two = Self.rightsControl(passing: [7, 8])
        XCTAssertEqual(refused(two, two.count), [7, 8])
        let second = Self.rightsControl(passing: [9])
        XCTAssertEqual(refused(control + second, control.count * 2), [7, 9])
        XCTAssertEqual(refused(Self.rightsControl(passing: []), header), [])
        var wrongLevel = control
        wrongLevel[header - 8] ^= 1
        XCTAssertEqual(refused(wrongLevel, control.count), [])
        var wrongType = control
        wrongType[header - 4] ^= 1
        XCTAssertEqual(refused(wrongType, control.count), [])
        XCTAssertEqual(refused(wrongType + control, control.count * 2), [7])
        XCTAssertEqual(refused(Self.rightsControl(passing: [7], declaredLength: 2048), header + 4), [7])
        XCTAssertEqual(refused(Self.rightsControl(passing: [7], declaredLength: header + 1), control.count), [])
        XCTAssertEqual(parse(control, control.count), [7])
    }

    private func sockets() throws -> [Int32] {
        var pair: [Int32] = [-1, -1]
        #if os(Linux)
        let stream = Int32(SOCK_STREAM.rawValue)
        #else
        let stream = SOCK_STREAM
        #endif
        let result = socketpair(AF_UNIX, stream, 0, &pair)
        return try XCTUnwrap(result == 0 ? pair : nil)
    }

    func testFramesAndDescriptorsCrossARealSocket() throws {
        let pair = try sockets()
        defer {
            close(pair[0])
            close(pair[1])
        }
        XCTAssertEqual(fcntl(pair[1], F_SETFL, O_NONBLOCK), 0)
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
        XCTAssertTrue(Self.sendDescriptors(pair[0], DuckWire.encode(messages[1]), [file]))
        XCTAssertGreaterThan(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), 0)
        XCTAssertEqual(framer.next(), messages[1])
        XCTAssertEqual(descriptors.count, 1)
        var sent = stat()
        var received = stat()
        XCTAssertEqual(fstat(file, &sent), 0)
        let descriptor = try XCTUnwrap(descriptors.first)
        XCTAssertEqual(fstat(descriptor, &received), 0)
        XCTAssertEqual(sent.st_ino, received.st_ino)
        #if os(Linux)
        XCTAssertEqual(fcntl(descriptor, F_GETFD), FD_CLOEXEC)
        #endif
        descriptors.forEach { close($0) }
        descriptors = []

        XCTAssertTrue(Self.sendDescriptors(pair[0], DuckWire.encode(messages[1]), [file, file]))
        XCTAssertEqual(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), -1)
        XCTAssertEqual(descriptors, [])
        XCTAssertNil(framer.next())
    }

    #if os(Linux)
    func testUnexpectedCredentialsDoNotLeakFollowingRights() throws {
        let pair = try sockets()
        defer { pair.forEach { close($0) } }
        var enabled: Int32 = 1
        XCTAssertEqual(setsockopt(pair[1], SOL_SOCKET, SO_PASSCRED, &enabled, socklen_t(MemoryLayout<Int32>.size)), 0)
        XCTAssertEqual(fcntl(pair[1], F_SETFL, O_NONBLOCK), 0)

        let pipe = Pipe()
        let writer = pipe.fileHandleForWriting
        let reader = pipe.fileHandleForReading
        XCTAssertEqual(fcntl(reader.fileDescriptor, F_SETFL, O_NONBLOCK), 0)
        XCTAssertTrue(Self.sendDescriptors(pair[0], DuckWire.encode(messages[1]), [writer.fileDescriptor]))
        writer.closeFile()

        var framer = DuckWire.Framer()
        var descriptors: [Int32] = []
        defer { descriptors.forEach { close($0) } }
        XCTAssertEqual(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), -1)
        XCTAssertTrue(descriptors.isEmpty)
        XCTAssertNil(framer.next())
        var byte: UInt8 = 0
        XCTAssertEqual(read(reader.fileDescriptor, &byte, 1), 0)
    }

    func testSendToClosedPeerReturnsFailure() throws {
        let pair = try sockets()
        defer { close(pair[0]) }
        close(pair[1])
        XCTAssertFalse(DuckWire.send(pair[0], DuckWire.encode(messages[0])))
    }
    #endif
}
