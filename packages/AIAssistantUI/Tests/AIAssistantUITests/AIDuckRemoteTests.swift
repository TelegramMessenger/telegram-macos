import Darwin
import XCTest
@testable import AIAssistantUI

final class AIDuckRemoteTests: XCTestCase {
    private func request(_ sample: Double, tag: String = "") -> AIDuckFrameRequest {
        return AIDuckFrameRequest(pose: "chat", style: .blue, sample: sample, tag: tag)
    }

    func testRequestsEncodeEveryFrameInput() {
        var frame = AIDuckFrameRequest(pose: "yellow-detective", style: .yellow, sample: 140.25, dim: 0.4, look: SIMD2<Float>(0.03, -0.02))
        frame.adds = ["eye.R:closed_t": 0.5, "beak:closed": -1, "eye.L:closed_t": 0.5]
        let wire = frame.wire(sequence: 9, slot: 1, width: 242, height: 242)
        XCTAssertEqual(wire.style, 2)
        XCTAssertEqual(wire.adds.map(\.name), ["beak:closed", "eye.L:closed_t", "eye.R:closed_t"])
        var framer = DuckWire.Framer()
        DuckWire.encode(.render(wire)).withUnsafeBytes { framer.feed($0) }
        XCTAssertEqual(framer.next(), .render(wire))
    }

    func testFramerReassemblesSplitMessagesAndRejectsGarbage() {
        let reply = DuckWire.Rendered(sequence: 3, slot: 2, status: .ok, width: 10, height: 12, converted: false, beak: SIMD2<Float>(0.5, 0.25), micros: 99)
        let data = DuckWire.encode(.rendered(reply)) + DuckWire.encode(.welcome(DuckWire.Welcome(status: .badConfiguration)))
        var framer = DuckWire.Framer()
        data.prefix(5).withUnsafeBytes { framer.feed($0) }
        XCTAssertNil(framer.next())
        data.dropFirst(5).withUnsafeBytes { framer.feed($0) }
        XCTAssertEqual(framer.next(), .rendered(reply))
        XCTAssertEqual(framer.next(), .welcome(DuckWire.Welcome(status: .badConfiguration)))
        var garbage = DuckWire.Framer()
        [UInt8(0), 0, 0, 0].withUnsafeBytes { garbage.feed($0) }
        XCTAssertNil(garbage.next())
        XCTAssertTrue(garbage.broken)
    }

    func testLatestRequestWinsWhileTheWindowIsFull() {
        var pipeline = AIDuckRemotePipeline(slots: 3, maxInFlight: 1)
        pipeline.submit(request(1))
        let first = pipeline.next()
        XCTAssertEqual(first?.request.sample, 1)
        pipeline.submit(request(2))
        pipeline.submit(request(3))
        XCTAssertNil(pipeline.next())
        XCTAssertEqual(pipeline.complete(sequence: first!.sequence, slot: first!.slot), .show(request(1)))
        let second = pipeline.next()
        XCTAssertEqual(second?.request.sample, 3)
        XCTAssertNil(pipeline.next())
    }

    func testTwoInFlightUseDifferentSlotsAndOldRepliesAreStale() {
        var pipeline = AIDuckRemotePipeline(slots: 3, maxInFlight: 2)
        pipeline.submit(request(1))
        let a = pipeline.next()!
        pipeline.submit(request(2))
        let b = pipeline.next()!
        pipeline.submit(request(3))
        XCTAssertNil(pipeline.next())
        XCTAssertNotEqual(a.slot, b.slot)
        XCTAssertGreaterThan(b.sequence, a.sequence)
        XCTAssertEqual(pipeline.complete(sequence: b.sequence, slot: b.slot), .show(request(2)))
        XCTAssertEqual(pipeline.complete(sequence: a.sequence, slot: a.slot), .stale(request(1)))
        XCTAssertEqual(pipeline.complete(sequence: a.sequence, slot: a.slot), .unknown)
        XCTAssertEqual(pipeline.complete(sequence: 999, slot: 0), .unknown)
        let c = pipeline.next()!
        XCTAssertEqual(c.request.sample, 3)
        XCTAssertEqual(pipeline.complete(sequence: c.sequence, slot: (c.slot + 1) % 3), .unknown)
    }

    func testResetKeepsTheNewestFrameForTheNextConnection() {
        var pipeline = AIDuckRemotePipeline(slots: 3, maxInFlight: 2)
        pipeline.submit(request(1))
        _ = pipeline.next()
        pipeline.submit(request(2))
        _ = pipeline.next()
        pipeline.reset()
        XCTAssertTrue(pipeline.inFlight.isEmpty)
        XCTAssertEqual(pipeline.pending, request(2))
        pipeline.submit(request(3))
        _ = pipeline.next()
        pipeline.submit(request(4))
        pipeline.reset()
        XCTAssertEqual(pipeline.pending, request(4))
        let next = pipeline.next()!
        XCTAssertGreaterThan(next.sequence, 3)
    }

    private enum Behavior {
        case normal
        case extraDescriptors
        case noModel
        case silent
        case oldVersion
        case refuse
        case strangeBeak
    }

    private final class FakeServer {
        let path: String
        var behavior = Behavior.normal
        private var listener: Int32 = -1
        private let lock = NSLock()
        private var renders: [UInt32] = []
        private var hellos = 0
        private var clients: Set<Int32> = []
        var delay: useconds_t = 0

        init(path: String) {
            self.path = path
        }

        var seen: (hellos: Int, renders: [UInt32]) {
            lock.lock()
            defer { lock.unlock() }
            return (hellos, renders)
        }

        func start() {
            unlink(path)
            let fd = socket(AF_UNIX, SOCK_STREAM, 0)
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            withUnsafeMutableBytes(of: &address.sun_path) { raw in
                raw.copyBytes(from: path.utf8)
                raw[path.utf8.count] = 0
            }
            _ = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
            }
            listen(fd, 4)
            listener = fd
            Thread.detachNewThread { [self] in
                while true {
                    let client = accept(fd, nil, nil)
                    guard client >= 0 else {
                        return
                    }
                    self.lock.lock()
                    self.clients.insert(client)
                    self.lock.unlock()
                    Thread.detachNewThread { [self] in
                        self.serve(client)
                        self.lock.lock()
                        self.clients.remove(client)
                        self.lock.unlock()
                        close(client)
                    }
                }
            }
        }

        func stop() {
            shutdown(listener, SHUT_RDWR)
            close(listener)
            unlink(path)
            lock.lock()
            clients.forEach { shutdown($0, SHUT_RDWR) }
            lock.unlock()
        }

        private func serve(_ fd: Int32) {
            var framer = DuckWire.Framer()
            var descriptors: [Int32] = []
            var base: UnsafeMutableRawPointer?
            var slotBytes = 0
            while true {
                guard let message = framer.next() else {
                    if DuckWire.receive(fd, into: &framer, descriptors: &descriptors) <= 0 {
                        return
                    }
                    continue
                }
                switch message {
                case let .hello(hello):
                    lock.lock()
                    hellos += 1
                    lock.unlock()
                    if behavior == .oldVersion {
                        _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(version: 6, oldest: 5, status: .unsupportedVersion))))
                        return
                    }
                    if behavior == .refuse {
                        _ = DuckWire.send(fd, DuckWire.encode(.welcome(DuckWire.Welcome(status: .unavailable))))
                        return
                    }
                    slotBytes = hello.width * hello.height * 4
                    var template = Array("/tmp/dkr-XXXXXX".utf8CString)
                    let file = mkstemp(&template)
                    unlink(String(cString: template))
                    ftruncate(file, off_t(slotBytes * hello.slots))
                    base = mmap(nil, slotBytes * hello.slots, PROT_READ | PROT_WRITE, MAP_SHARED, file, 0)
                    let welcome = DuckWire.encode(.welcome(DuckWire.Welcome(status: .ok, slots: hello.slots, width: hello.width, height: hello.height, slotBytes: slotBytes)))
                    if behavior == .extraDescriptors {
                        _ = AIDuckRemoteTests.sendDescriptors(fd, welcome, [file, file, file])
                    } else {
                        _ = DuckWire.send(fd, welcome, passing: file)
                    }
                    close(file)
                case let .render(render):
                    lock.lock()
                    renders.append(render.sequence)
                    lock.unlock()
                    if delay > 0 {
                        usleep(delay)
                    }
                    if behavior == .silent {
                        continue
                    }
                    if behavior == .noModel {
                        _ = DuckWire.send(fd, DuckWire.encode(.rendered(DuckWire.Rendered(sequence: render.sequence, slot: render.slot, status: .noModel))))
                        continue
                    }
                    memset(base! + render.slot * slotBytes, Int32(truncatingIfNeeded: Int(render.sample)), render.width * render.height * 4)
                    if render.sample == 77 {
                        let pixels = (base! + render.slot * slotBytes).assumingMemoryBound(to: UInt8.self)
                        for index in 0 ..< render.width * render.height {
                            pixels[index * 4] = 0
                            pixels[index * 4 + 1] = 0
                            pixels[index * 4 + 2] = 200
                            pixels[index * 4 + 3] = 255
                        }
                    }
                    let beak = behavior == .strangeBeak ? SIMD2<Float>(.nan, 1e9) : SIMD2<Float>(Float(render.sample) / 10, 0)
                    _ = DuckWire.send(fd, DuckWire.encode(.rendered(DuckWire.Rendered(sequence: render.sequence, slot: render.slot, status: .ok, width: render.width, height: render.height, beak: beak))))
                default:
                    return
                }
            }
        }
    }

    private final class Frames {
        private let lock = NSLock()
        private var items: [AIDuckRemoteFrame] = []

        func add(_ frame: AIDuckRemoteFrame) {
            lock.lock()
            items.append(frame)
            lock.unlock()
        }

        var all: [AIDuckRemoteFrame] {
            lock.lock()
            defer { lock.unlock() }
            return items
        }

        func wait(for count: Int, timeout: TimeInterval = 3) -> Bool {
            let deadline = Date().addingTimeInterval(timeout)
            while all.count < count, Date() < deadline {
                usleep(5_000)
            }
            return all.count >= count
        }
    }

    private func pixel(_ image: CGImage) -> UInt8? {
        guard let data = image.dataProvider?.data, CFDataGetLength(data) > 0 else {
            return nil
        }
        return CFDataGetBytePtr(data)[0]
    }

    private func makeRemote(path: String, watcher: ((@escaping () -> Void) -> Void)? = nil, maxInFlight: Int = 2, realMemoryCheck: Bool = false) -> (AIDuckRemote, Frames) {
        var endpoint = AIDuckRemoteEndpoint(socketPath: { path }, isTrusted: { _ in true }, watch: { _, changed in
            watcher?(changed)
            return {}
        })
        if !realMemoryCheck {
            endpoint.isSharedMemory = { _, _ in true }
        }
        let remote = AIDuckRemote(slots: 3, maxInFlight: maxInFlight, endpoint: endpoint, deliver: { $0() })
        let frames = Frames()
        remote.onFrame = { frames.add($0) }
        return (remote, frames)
    }

    func testFramesArriveThroughSharedMemoryAndOnlyTheNewestQueuedFrameIsSent() throws {
        let path = "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
        let server = FakeServer(path: path)
        server.delay = 50_000
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path, maxInFlight: 1)
        let configuration = AIDuckRemote.Configuration(width: 8, height: 4, colorSpace: nil)
        for sample in 1 ... 6 {
            remote.request(request(Double(sample)), configuration: configuration)
            usleep(2_000)
        }
        XCTAssertTrue(frames.wait(for: 2))
        usleep(200_000)
        let shown = frames.all
        XCTAssertEqual(shown.first?.request.sample, 1)
        XCTAssertEqual(shown.last?.request.sample, 6)
        XCTAssertLessThan(shown.count, 6)
        XCTAssertEqual(shown.map(\.sequence), shown.map(\.sequence).sorted())
        XCTAssertEqual(pixel(try XCTUnwrap(shown.last?.image)), 6)
        XCTAssertEqual(shown.last?.beak, SIMD2<Float>(0.6, 0))
        XCTAssertEqual(server.seen.renders.count, shown.count)
        XCTAssertEqual(server.seen.hellos, 1)
    }

    func testAMissingServerIsRetriedQuietlyAndPickedUpWhenItAppears() throws {
        let path = "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
        var notify: (() -> Void)?
        let (remote, frames) = makeRemote(path: path, watcher: { notify = $0 })
        let configuration = AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil)
        remote.request(request(7), configuration: configuration)
        usleep(300_000)
        let waiting = remote.state
        XCTAssertEqual(waiting.phase, .waiting)
        XCTAssertEqual(waiting.connects, 0)
        XCTAssertTrue(waiting.pending)
        XCTAssertTrue(frames.all.isEmpty)
        let server = FakeServer(path: path)
        server.start()
        defer { server.stop() }
        try XCTUnwrap(notify)()
        XCTAssertTrue(frames.wait(for: 1))
        XCTAssertEqual(frames.all.first?.request.sample, 7)
        XCTAssertEqual(remote.state.phase, .ready)
    }

    func testReconnectsAfterTheServerRestartsAndResendsTheNewestFrame() throws {
        let path = "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
        let first = FakeServer(path: path)
        first.start()
        let (remote, frames) = makeRemote(path: path)
        let configuration = AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(frames.wait(for: 1))
        first.stop()
        let second = FakeServer(path: path)
        second.start()
        defer { second.stop() }
        remote.request(request(2), configuration: configuration)
        XCTAssertTrue(frames.wait(for: 2, timeout: 5))
        XCTAssertEqual(frames.all.last?.request.sample, 2)
        XCTAssertEqual(second.seen.hellos, 1)
    }

    func testANewSizeOpensANewConnection() throws {
        let path = "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
        let server = FakeServer(path: path)
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path)
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(frames.wait(for: 1))
        remote.request(request(2), configuration: AIDuckRemote.Configuration(width: 6, height: 6, colorSpace: nil))
        XCTAssertTrue(frames.wait(for: 2))
        XCTAssertEqual(frames.all.last?.image?.width, 6)
        XCTAssertEqual(server.seen.hellos, 2)
        XCTAssertEqual(remote.state.connects, 2)
    }

    func testPausedDuckLetsTheConnectionGo() throws {
        let path = "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
        var notify = 0
        let (remote, _) = makeRemote(path: path, watcher: { _ in notify += 1 })
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        usleep(100_000)
        remote.cancelPending()
        XCTAssertFalse(remote.state.pending)
        remote.close()
        let state = remote.state
        XCTAssertEqual(state.phase, .idle)
        XCTAssertFalse(state.watching)
        XCTAssertEqual(notify, 1)
    }

    static func sendDescriptors(_ socket: Int32, _ data: Data, _ descriptors: [Int32]) -> Bool {
        let header = MemoryLayout<cmsghdr>.size
        let space = (header + descriptors.count * 4 + 3) & ~3
        let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: 8)
        defer { control.deallocate() }
        memset(control, 0, space)
        control.storeBytes(of: UInt32(header + descriptors.count * 4), as: UInt32.self)
        control.storeBytes(of: SOL_SOCKET, toByteOffset: 4, as: Int32.self)
        control.storeBytes(of: SCM_RIGHTS, toByteOffset: 8, as: Int32.self)
        for (index, descriptor) in descriptors.enumerated() {
            control.storeBytes(of: descriptor, toByteOffset: header + index * 4, as: Int32.self)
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

    private static func openDescriptors() -> Set<Int32> {
        return Set((0 ..< 4096).filter { fcntl(Int32($0), F_GETFD) != -1 }.map { Int32($0) })
    }

    private func socketPath() -> String {
        return "/tmp/dkr-\(UInt32.random(in: 0 ... UInt32.max)).sock"
    }

    private func settle(_ remote: AIDuckRemote, until done: (AIDuckRemote) -> Bool, timeout: TimeInterval = 3) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(remote), Date() < deadline {
            usleep(10_000)
        }
        return done(remote)
    }

    func testAWelcomeWithExtraDescriptorsIsRefusedWithoutLeaks() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.behavior = .extraDescriptors
        server.start()
        defer { server.stop() }
        let before = AIDuckRemoteTests.openDescriptors()
        let (remote, frames) = makeRemote(path: path)
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(settle(remote) { $0.state.phase == .waiting })
        usleep(200_000)
        XCTAssertTrue(frames.all.isEmpty)
        XCTAssertTrue(AIDuckRemoteTests.openDescriptors().isSubset(of: before))
        remote.close()
    }

    func testARegularFileIsNotAcceptedAsSharedMemory() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path, realMemoryCheck: true)
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(settle(remote) { $0.state.phase == .waiting })
        XCTAssertTrue(frames.all.isEmpty)
        var template = Array("/tmp/dkr-XXXXXX".utf8CString)
        let file = mkstemp(&template)
        unlink(String(cString: template))
        ftruncate(file, 64)
        XCTAssertFalse(AIDuckRemote.isSharedMemory(file, 64))
        close(file)
        let folder = open("/tmp", O_RDONLY)
        XCTAssertFalse(AIDuckRemote.isSharedMemory(folder, 0))
        close(folder)
    }

    func testModelFailuresHoldFurtherFrames() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.behavior = .noModel
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path)
        var events: [AIDuckRemote.Event] = []
        remote.onEvent = { events.append($0) }
        let configuration = AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(frames.wait(for: 1))
        XCTAssertNil(frames.all.first?.image)
        for sample in 2 ... 30 {
            remote.request(request(Double(sample)), configuration: configuration)
            usleep(5_000)
        }
        XCTAssertTrue(remote.state.held)
        XCTAssertEqual(server.seen.renders.count, 1)
        XCTAssertEqual(events, [.unavailable])
        XCTAssertTrue(frames.wait(for: 2, timeout: AIDuckRemote.firstHold + 1))
        XCTAssertEqual(server.seen.renders.count, 2)
        XCTAssertEqual(frames.all.last?.request.sample, 30)
    }

    func testAStalledRendererIsDroppedAndRetried() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.behavior = .silent
        server.start()
        defer { server.stop() }
        let (remote, _) = makeRemote(path: path)
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(settle(remote, until: { $0.state.stalls == 1 }, timeout: AIDuckRemote.stallTimeout + 1.5))
        XCTAssertTrue(settle(remote, until: { $0.state.connects >= 2 }, timeout: 2))
        XCTAssertEqual(server.seen.hellos, remote.state.connects)
    }

    func testAnUnsupportedVersionIsFinal() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.behavior = .oldVersion
        server.start()
        defer { server.stop() }
        var notify: (() -> Void)?
        let (remote, _) = makeRemote(path: path, watcher: { notify = $0 })
        var events: [AIDuckRemote.Event] = []
        remote.onEvent = { events.append($0) }
        let configuration = AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote) { $0.state.phase == .unusable })
        remote.request(request(2), configuration: configuration)
        notify?()
        usleep(400_000)
        XCTAssertEqual(remote.state.connects, 1)
        XCTAssertEqual(server.seen.hellos, 1)
        XCTAssertEqual(events, [.unavailable])
    }

    func testAPathThatCannotFitIsNeverTried() {
        let path = "/tmp/" + String(repeating: "d", count: 120) + ".sock"
        let (remote, _) = makeRemote(path: path)
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(settle(remote) { $0.state.phase == .unusable })
        XCTAssertEqual(remote.state.connects, 0)
        XCTAssertFalse(remote.state.watching)
    }

    func testTheWatcherDoesNotBypassARefusal() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.behavior = .refuse
        server.start()
        defer { server.stop() }
        var notify: (() -> Void)?
        let (remote, _) = makeRemote(path: path, watcher: { notify = $0 })
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(settle(remote) { $0.state.phase == .refused })
        for _ in 0 ..< 5 {
            notify?()
        }
        usleep(300_000)
        XCTAssertEqual(remote.state.connects, 1)
    }

    func testStrangeBeaksAreDropped() {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.behavior = .strangeBeak
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path)
        remote.request(request(1), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: nil))
        XCTAssertTrue(frames.wait(for: 1))
        XCTAssertNotNil(frames.all.first?.image)
        XCTAssertNil(frames.all.first?.beak)
        XCTAssertNil(AIDuckRemote.saneBeak(SIMD2<Float>(.infinity, 0)))
        XCTAssertEqual(AIDuckRemote.saneBeak(SIMD2<Float>(0.5, -0.25)), SIMD2<Float>(0.5, -0.25))
    }

    func testColorSpacesMapToWhatDictatorBuilds() {
        XCTAssertEqual(AIDuckRemote.wireSpace(nil), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(CGColorSpace(name: CGColorSpace.sRGB)), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(CGColorSpace(name: CGColorSpace.displayP3)), .displayP3)
        XCTAssertEqual(AIDuckRemote.wireSpace(CGColorSpace(name: CGColorSpace.genericRGBLinear)), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(CGColorSpace(name: CGColorSpace.extendedSRGB)), .sRGB)
        XCTAssertEqual(AIDuckRemote.wireSpace(CGColorSpace(name: CGColorSpace.adobeRGB1998)), .sRGB)
    }

    private func fakeApp(newest: Int?, oldest: Int?, rig: Bool = true) throws -> URL {
        let app = URL(fileURLWithPath: "/tmp/dkr-app-\(UInt32.random(in: 0 ... UInt32.max)).app")
        try FileManager.default.createDirectory(at: app.appendingPathComponent("Contents/Resources/Duck"), withIntermediateDirectories: true)
        if rig {
            try Data([1, 2, 3]).write(to: app.appendingPathComponent(AIDuckRigStore.rigPath))
        }
        var info: [String: Any] = [:]
        info[AIDuckRigStore.rendererKey] = newest
        info[AIDuckRigStore.oldestRendererKey] = oldest
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        return app
    }

    func testDictatorMustSpeakTelegramsVersion() throws {
        let version = Int(DuckWire.version)
        let cases: [(Int?, Int?, Bool, Bool)] = [
            (version, nil, true, true),
            (version + 1, version, true, true),
            (version + 1, version + 1, true, false),
            (version - 1, nil, true, false),
            (nil, nil, true, false),
            (version, nil, false, false),
        ]
        for (newest, oldest, rig, expected) in cases {
            let app = try fakeApp(newest: newest, oldest: oldest, rig: rig)
            XCTAssertEqual(AIDuckRigStore.supportsRemote(app), expected, "\(String(describing: newest)) \(String(describing: oldest)) \(rig)")
            try? FileManager.default.removeItem(at: app)
        }
    }

    func testTheDuckFallsBackToTheBubbleWhenDictatorStopsDrawing() throws {
        let app = try fakeApp(newest: Int(DuckWire.version), oldest: nil)
        defer { try? FileManager.default.removeItem(at: app) }
        var prepared = false
        AIDuckRigStore.shared.prepare(app: app) {
            prepared = true
        }
        let deadline = Date().addingTimeInterval(3)
        while !prepared, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(AIDuckRigStore.shared.isAvailable)
        XCTAssertFalse(AIDuckRigStore.shared.isDrawing)
        var changes = 0
        let observer = NotificationCenter.default.addObserver(forName: AIDuckRigStore.drawingChanged, object: nil, queue: nil) { _ in
            changes += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        AIDuckRigStore.shared.note(.drawing)
        XCTAssertTrue(AIDuckRigStore.shared.isDrawing)
        AIDuckRigStore.shared.note(.unavailable)
        XCTAssertTrue(AIDuckRigStore.shared.isDrawing)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: AIDuckRigStore.lostGrace / 2))
        AIDuckRigStore.shared.note(.drawing)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: AIDuckRigStore.lostGrace))
        XCTAssertTrue(AIDuckRigStore.shared.isDrawing)
        AIDuckRigStore.shared.note(.unavailable)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: AIDuckRigStore.lostGrace + 0.3))
        XCTAssertFalse(AIDuckRigStore.shared.isDrawing)
        XCTAssertEqual(changes, 2)
    }

    private func bytes(_ image: CGImage) -> [UInt8] {
        let data = image.dataProvider!.data!
        return Array(UnsafeBufferPointer(start: CFDataGetBytePtr(data), count: CFDataGetLength(data)))
    }

    func testFramesAreConvertedToTheWindowSpaceOffMainWithOneCachedConverter() throws {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path)
        let adobe = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let configuration = AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: adobe)
        XCTAssertEqual(configuration.space, .sRGB)
        for sample in [200.0, 120, 77] {
            remote.request(request(sample), configuration: configuration)
            XCTAssertTrue(frames.wait(for: frames.all.count + 1))
        }
        let image = try XCTUnwrap(frames.all.last?.image)
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.adobeRGB1998)
        XCTAssertEqual(remote.state.conversions, 1)
        let converted = bytes(image)
        XCTAssertEqual(converted.count, 64)
        for pixel in 0 ..< 16 {
            XCTAssertEqual(Array(converted[pixel * 4 ..< pixel * 4 + 2]), [0, 0])
            XCTAssertEqual(Double(converted[pixel * 4 + 2]), 171, accuracy: 2)
            XCTAssertEqual(converted[pixel * 4 + 3], 255)
        }
        let wide = try XCTUnwrap(CGColorSpace(name: CGColorSpace.genericRGBLinear))
        remote.request(request(30), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: wide))
        XCTAssertTrue(frames.wait(for: 4))
        XCTAssertEqual(frames.all.last?.image?.colorSpace?.name, CGColorSpace.genericRGBLinear)
        XCTAssertEqual(remote.state.conversions, 2)
        XCTAssertEqual(remote.state.connects, 1)
    }

    func testFramesAlreadyInTheWindowSpaceAreNotConverted() throws {
        let path = socketPath()
        let server = FakeServer(path: path)
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: path)
        remote.request(request(90), configuration: AIDuckRemote.Configuration(width: 4, height: 4, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)))
        XCTAssertTrue(frames.wait(for: 1))
        let image = try XCTUnwrap(frames.all.last?.image)
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertEqual(bytes(image), [UInt8](repeating: 90, count: 64))
        XCTAssertEqual(remote.state.conversions, 0)
    }
}
