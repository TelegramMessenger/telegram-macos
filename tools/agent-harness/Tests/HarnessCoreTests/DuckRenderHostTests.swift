import Darwin
import XCTest
@testable import HarnessCore

final class DuckRenderHostTests: XCTestCase {
    private final class FakeDrawer: DuckFrameDrawing {
        var draws = 0

        func draw(_ request: DuckWire.Render, into pixels: UnsafeMutableRawPointer, bytesPerRow: Int) -> (status: DuckWire.RenderStatus, beak: SIMD2<Float>?) {
            draws += 1
            guard request.pose != "missing" else {
                return (.unknownPose, nil)
            }
            for row in 0 ..< request.height {
                memset(pixels + row * bytesPerRow, Int32(truncatingIfNeeded: request.sequence), request.width * 4)
            }
            return (.ok, SIMD2<Float>(0.25, -0.5))
        }
    }

    private struct Client {
        let fd: Int32
        var framer = DuckWire.Framer()
        var descriptors: [Int32] = []

        init?(path: String) {
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { raw in
                raw.copyBytes(from: path.utf8)
                raw[path.utf8.count] = 0
            }
            let connected = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            guard connected == 0 else {
                close(fd)
                return nil
            }
            var wait = timeval(tv_sec: 3, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            self.fd = fd
        }

        func send(_ message: DuckWire.Message) {
            XCTAssertTrue(DuckWire.send(fd, DuckWire.encode(message)))
        }

        mutating func next() -> DuckWire.Message? {
            while true {
                if let message = framer.next() {
                    return message
                }
                if framer.broken || DuckWire.receive(fd, into: &framer, descriptors: &descriptors) <= 0 {
                    return nil
                }
            }
        }
    }

    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = URL(fileURLWithPath: "/tmp", isDirectory: true).appendingPathComponent("dkt-\(UInt32.random(in: 0 ... UInt32.max))", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func makeHost(drawer: FakeDrawer, model: Bool = true, refusal: String? = nil, idle: TimeInterval = 30) -> (DuckRenderHost, String) {
        let host = DuckRenderHost(load: { drawer }, modelStamp: { model ? "rig" : nil }, refusal: { _ in refusal }, idleRelease: idle)
        let path = directory.appendingPathComponent("d.sock").path
        XCTAssertTrue(host.listen(at: path))
        return (host, path)
    }

    func testMessagesRoundTrip() {
        let messages: [DuckWire.Message] = [
            .hello(DuckWire.Hello(width: 242, height: 242, slots: 3, colorSpace: .displayP3)),
            .welcome(DuckWire.Welcome(version: 1, oldest: 1, status: .ok, slots: 3, width: 242, height: 242, slotBytes: 245_760, converts: true)),
            .welcome(DuckWire.Welcome(status: .unavailable)),
            .render(DuckWire.Render(sequence: 7, slot: 2, width: 242, height: 240, style: 1, pose: "yellow-laptop", sample: 120.5, dim: 0.25, lookX: -0.01, lookY: 0.02, adds: [DuckWire.Add(name: "beak:closed", value: -0.5), DuckWire.Add(name: "eye.L:closed_t", value: 1)])),
            .rendered(DuckWire.Rendered(sequence: 7, slot: 2, status: .ok, width: 242, height: 240, converted: true, beak: SIMD2<Float>(0.1, -0.2), micros: 1234)),
            .rendered(DuckWire.Rendered(sequence: 8, slot: 0, status: .noModel)),
        ]
        var framer = DuckWire.Framer()
        for message in messages {
            let data = DuckWire.encode(message)
            for byte in data {
                [byte].withUnsafeBytes { framer.feed($0) }
            }
        }
        for message in messages {
            XCTAssertEqual(framer.next(), message)
        }
        XCTAssertNil(framer.next())
        XCTAssertFalse(framer.broken)
    }

    func testFramerRefusesOversizedAndUnknownMessages() {
        var oversized = DuckWire.Framer()
        var length = UInt32(DuckWire.maximumPayload + 1).littleEndian
        withUnsafeBytes(of: &length) { oversized.feed($0) }
        XCTAssertNil(oversized.next())
        XCTAssertTrue(oversized.broken)
        var unknown = DuckWire.Framer()
        [UInt8(1), 0, 0, 0, 9].withUnsafeBytes { unknown.feed($0) }
        XCTAssertNil(unknown.next())
        XCTAssertTrue(unknown.broken)
        var trailing = DuckWire.encode(.rendered(DuckWire.Rendered(sequence: 1, slot: 0, status: .ok)))
        trailing.append(0)
        trailing.withUnsafeMutableBytes { raw in
            raw.storeBytes(of: UInt32(raw.count - 4).littleEndian, as: UInt32.self)
        }
        var extra = DuckWire.Framer()
        trailing.withUnsafeBytes { extra.feed($0) }
        XCTAssertNil(extra.next())
        XCTAssertTrue(extra.broken)
    }

    func testRendersIntoTheSharedSlotAndAnswersWithTheBeak() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer)
        defer { host.stop() }
        var client = try XCTUnwrap(Client(path: path))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 20, height: 10, slots: 2)))
        guard case let .welcome(welcome)? = client.next() else {
            return XCTFail("no welcome")
        }
        XCTAssertEqual(welcome.status, .ok)
        XCTAssertEqual(welcome.slots, 2)
        XCTAssertEqual(client.descriptors.count, 1)
        let bytes = welcome.slots * welcome.slotBytes
        let mapped = try XCTUnwrap(mmap(nil, bytes, PROT_READ, MAP_SHARED, client.descriptors[0], 0))
        XCTAssertNotEqual(mapped, MAP_FAILED)
        defer { munmap(mapped, bytes) }
        client.send(.render(DuckWire.Render(sequence: 5, slot: 1, width: 20, height: 10, style: 0, pose: "chat", sample: 0)))
        guard case let .rendered(reply)? = client.next() else {
            return XCTFail("no reply")
        }
        XCTAssertEqual(reply.sequence, 5)
        XCTAssertEqual(reply.slot, 1)
        XCTAssertEqual(reply.status, .ok)
        XCTAssertEqual(reply.beak, SIMD2<Float>(0.25, -0.5))
        let slot = mapped.advanced(by: welcome.slotBytes).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(slot[0], 5)
        XCTAssertEqual(slot[20 * 10 * 4 - 1], 5)
        XCTAssertEqual(mapped.assumingMemoryBound(to: UInt8.self)[0], 0)
    }

    func testRefusesBadRequestsWithoutDrawing() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer)
        defer { host.stop() }
        var client = try XCTUnwrap(Client(path: path))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 16, height: 16, slots: 1)))
        guard case .welcome? = client.next() else {
            return XCTFail("no welcome")
        }
        let bad: [DuckWire.Render] = [
            DuckWire.Render(sequence: 1, slot: 1, width: 16, height: 16, style: 0, pose: "chat", sample: 0),
            DuckWire.Render(sequence: 2, slot: 0, width: 512, height: 512, style: 0, pose: "chat", sample: 0),
            DuckWire.Render(sequence: 3, slot: 0, width: 16, height: 16, style: 0, pose: "chat", sample: .nan),
            DuckWire.Render(sequence: 4, slot: 0, width: 16, height: 16, style: 0, pose: "chat", sample: 0, adds: [DuckWire.Add(name: "beak:u", value: .infinity)]),
        ]
        for request in bad {
            client.send(.render(request))
            guard case let .rendered(reply)? = client.next() else {
                return XCTFail("no reply")
            }
            XCTAssertEqual(reply.sequence, request.sequence)
            XCTAssertEqual(reply.status, .badRequest)
        }
        client.send(.render(DuckWire.Render(sequence: 5, slot: 0, width: 16, height: 16, style: 0, pose: "missing", sample: 0)))
        guard case let .rendered(unknown)? = client.next() else {
            return XCTFail("no reply")
        }
        XCTAssertEqual(unknown.status, .unknownPose)
        XCTAssertEqual(drawer.draws, 1)
    }

    func testHelloRefusals() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer)
        defer { host.stop() }
        let cases: [(DuckWire.Hello, DuckWire.WelcomeStatus)] = [
            (DuckWire.Hello(version: DuckWire.version + 1, width: 16, height: 16, slots: 1), .unsupportedVersion),
            (DuckWire.Hello(version: 0, width: 16, height: 16, slots: 1), .unsupportedVersion),
            (DuckWire.Hello(width: 4096, height: 16, slots: 1), .badConfiguration),
            (DuckWire.Hello(width: 16, height: 16, slots: 4), .badConfiguration),
        ]
        for (hello, status) in cases {
            var client = try XCTUnwrap(Client(path: path))
            client.send(.hello(hello))
            guard case let .welcome(welcome)? = client.next() else {
                close(client.fd)
                return XCTFail("no welcome")
            }
            XCTAssertEqual(welcome.status, status)
            XCTAssertEqual(welcome.version, DuckWire.version)
            XCTAssertEqual(welcome.oldest, DuckWire.oldestVersion)
            XCTAssertTrue(client.descriptors.isEmpty)
            XCTAssertNil(client.next())
            close(client.fd)
        }
        let (noModel, otherPath) = (DuckRenderHost(load: { drawer }, modelStamp: { nil }), directory.appendingPathComponent("m.sock").path)
        XCTAssertTrue(noModel.listen(at: otherPath))
        defer { noModel.stop() }
        var client = try XCTUnwrap(Client(path: otherPath))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 16, height: 16, slots: 1)))
        guard case let .welcome(welcome)? = client.next() else {
            return XCTFail("no welcome")
        }
        XCTAssertEqual(welcome.status, .unavailable)
    }

    func testRefusedPeerGetsNothing() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer, refusal: "stranger")
        defer { host.stop() }
        var client = try XCTUnwrap(Client(path: path))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 16, height: 16, slots: 1)))
        XCTAssertNil(client.next())
        XCTAssertTrue(client.descriptors.isEmpty)
    }

    func testReleasesTheRendererWhenIdleAndReloadsOnTheNextFrame() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer, idle: 0.2)
        defer { host.stop() }
        var client = try XCTUnwrap(Client(path: path))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 8, height: 8, slots: 1)))
        _ = client.next()
        XCTAssertFalse(host.hasEngine)
        client.send(.render(DuckWire.Render(sequence: 1, slot: 0, width: 8, height: 8, style: 0, pose: "chat", sample: 0)))
        _ = client.next()
        XCTAssertTrue(host.hasEngine)
        let deadline = Date().addingTimeInterval(3)
        while host.hasEngine, Date() < deadline {
            usleep(20_000)
        }
        XCTAssertFalse(host.hasEngine)
        XCTAssertEqual(host.counts.releases, 1)
        client.send(.render(DuckWire.Render(sequence: 2, slot: 0, width: 8, height: 8, style: 0, pose: "chat", sample: 0)))
        guard case let .rendered(reply)? = client.next() else {
            return XCTFail("no reply")
        }
        XCTAssertEqual(reply.status, .ok)
        XCTAssertEqual(host.counts.loads, 2)
    }

    func testStopClosesClientsAndRemovesTheSocket() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer)
        var client = try XCTUnwrap(Client(path: path))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 8, height: 8, slots: 1)))
        _ = client.next()
        host.stop()
        XCTAssertNil(client.next())
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertNil(Client(path: path))
    }

    static func openDescriptors() -> Set<Int32> {
        return Set((0 ..< 4096).filter { fcntl(Int32($0), F_GETFD) != -1 }.map { Int32($0) })
    }

    static func sendDescriptors(_ socket: Int32, _ data: Data, _ descriptors: [Int32], separate: Bool) -> Bool {
        let header = MemoryLayout<cmsghdr>.size
        let groups = separate ? descriptors.map { [$0] } : [descriptors]
        let space = groups.reduce(0) { $0 + ((header + $1.count * 4 + 3) & ~3) }
        let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: 8)
        defer { control.deallocate() }
        memset(control, 0, space)
        var offset = 0
        for group in groups {
            control.storeBytes(of: UInt32(header + group.count * 4), toByteOffset: offset, as: UInt32.self)
            control.storeBytes(of: SOL_SOCKET, toByteOffset: offset + 4, as: Int32.self)
            control.storeBytes(of: SCM_RIGHTS, toByteOffset: offset + 8, as: Int32.self)
            for (index, descriptor) in group.enumerated() {
                control.storeBytes(of: descriptor, toByteOffset: offset + header + index * 4, as: Int32.self)
            }
            offset += (header + group.count * 4 + 3) & ~3
        }
        var bytes = [UInt8](data)
        return bytes.withUnsafeMutableBytes { raw -> Bool in
            var vector = iovec(iov_base: raw.baseAddress, iov_len: raw.count)
            return withUnsafeMutablePointer(to: &vector) { pointer -> Bool in
                var message = msghdr()
                message.msg_iov = pointer
                message.msg_iovlen = 1
                message.msg_control = control
                message.msg_controllen = socklen_t(space)
                return sendmsg(socket, &message, 0) == raw.count
            }
        }
    }

    func testReceiveRefusesExtraDescriptorsAndClosesThem() {
        for count in [2, 3, 8] {
            var pair: [Int32] = [0, 0]
            XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
            var wait = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(pair[1], SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
            var template = Array("/tmp/dkt-XXXXXX".utf8CString)
            let file = mkstemp(&template)
            unlink(String(cString: template))
            let before = DuckRenderHostTests.openDescriptors()
            guard DuckRenderHostTests.sendDescriptors(pair[0], DuckWire.encode(.welcome(DuckWire.Welcome(status: .ok))), Array(repeating: file, count: count), separate: false) else {
                XCTFail("couldn't send \(count) descriptors")
                continue
            }
            var framer = DuckWire.Framer()
            var descriptors: [Int32] = []
            XCTAssertEqual(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), -1, "count: \(count)")
            XCTAssertTrue(descriptors.isEmpty)
            XCTAssertNil(framer.next())
            XCTAssertEqual(DuckRenderHostTests.openDescriptors(), before, "count: \(count)")
            XCTAssertNotEqual(fcntl(file, F_GETFD), -1)
            [file, pair[0], pair[1]].forEach { close($0) }
        }
    }

    func testTheKernelRefusesSeveralRightsMessagesInOneSend() {
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        defer { pair.forEach { close($0) } }
        XCTAssertFalse(DuckRenderHostTests.sendDescriptors(pair[0], Data([1, 0, 0, 0, 9]), [pair[0], pair[1]], separate: true))
    }

    func testReceiveTakesExactlyOneDescriptor() {
        var pair: [Int32] = [0, 0]
        XCTAssertEqual(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair), 0)
        defer { pair.forEach { close($0) } }
        var template = Array("/tmp/dkt-XXXXXX".utf8CString)
        let file = mkstemp(&template)
        unlink(String(cString: template))
        defer { close(file) }
        XCTAssertTrue(DuckWire.send(pair[0], DuckWire.encode(.welcome(DuckWire.Welcome(status: .ok))), passing: file))
        var framer = DuckWire.Framer()
        var descriptors: [Int32] = []
        XCTAssertGreaterThan(DuckWire.receive(pair[1], into: &framer, descriptors: &descriptors), 0)
        XCTAssertEqual(descriptors.count, 1)
        XCTAssertEqual(framer.next(), .welcome(DuckWire.Welcome(status: .ok)))
        descriptors.forEach { close($0) }
    }

    func testAClientSendingDescriptorsIsDropped() throws {
        let drawer = FakeDrawer()
        let (host, path) = makeHost(drawer: drawer)
        defer { host.stop() }
        for count in [1, 2] {
            var client = try XCTUnwrap(Client(path: path))
            var template = Array("/tmp/dkt-XXXXXX".utf8CString)
            let file = mkstemp(&template)
            unlink(String(cString: template))
            let before = DuckRenderHostTests.openDescriptors()
            XCTAssertTrue(DuckRenderHostTests.sendDescriptors(client.fd, DuckWire.encode(.hello(DuckWire.Hello(width: 8, height: 8, slots: 1))), Array(repeating: file, count: count), separate: false))
            XCTAssertNil(client.next())
            XCTAssertTrue(client.descriptors.isEmpty)
            close(client.fd)
            let deadline = Date().addingTimeInterval(2)
            while host.connectionCount > 0, Date() < deadline {
                usleep(10_000)
            }
            var after = DuckRenderHostTests.openDescriptors()
            after.remove(client.fd)
            XCTAssertTrue(after.isSubset(of: before), "count: \(count)")
            close(file)
        }
        XCTAssertEqual(drawer.draws, 0)
    }

    func testAFailedModelLoadIsRetriedWithBackoffAndOnANewRig() throws {
        var clock: TimeInterval = 100
        var stamp = "a"
        var loads = 0
        let host = DuckRenderHost(load: {
            loads += 1
            return nil
        }, modelStamp: { stamp }, now: { clock })
        let path = directory.appendingPathComponent("f.sock").path
        XCTAssertTrue(host.listen(at: path))
        defer { host.stop() }
        var client = try XCTUnwrap(Client(path: path))
        defer { close(client.fd) }
        client.send(.hello(DuckWire.Hello(width: 8, height: 8, slots: 1)))
        _ = client.next()
        func render(_ sequence: UInt32) -> DuckWire.RenderStatus? {
            client.send(.render(DuckWire.Render(sequence: sequence, slot: 0, width: 8, height: 8, style: 0, pose: "chat", sample: 0)))
            guard case let .rendered(reply)? = client.next() else {
                return nil
            }
            return reply.status
        }
        XCTAssertEqual(render(1), .noModel)
        for sequence in 2 ... 20 {
            XCTAssertEqual(render(UInt32(sequence)), .noModel)
        }
        XCTAssertEqual(loads, 1)
        clock += DuckRenderHost.firstLoadRetry + 0.1
        XCTAssertEqual(render(21), .noModel)
        XCTAssertEqual(loads, 2)
        clock += DuckRenderHost.firstLoadRetry + 0.1
        XCTAssertEqual(render(22), .noModel)
        XCTAssertEqual(loads, 2)
        stamp = "b"
        XCTAssertEqual(render(23), .noModel)
        XCTAssertEqual(loads, 3)
    }

    func testShortSandboxedSocketName() {
        XCTAssertLessThan(DuckRenderHost.sandboxedSocketName.count, HarnessPaths.sandboxedSocketName.count)
        XCTAssertLessThan(DuckRenderHost.socketName.count, "agent.sock".count)
    }
}
