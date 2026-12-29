import Foundation
import PlatformServices
import XCTest
@testable import AIAssistantUI
#if os(Linux)
import DuckMemory
#endif

final class AIDuckRemoteTests: AIDuckRemoteTestCase {
    func testRequestsEncodeEveryFrameInput() {
        var frame = AIDuckFrameRequest(pose: "yellow-detective", style: .yellow, sample: 140.25, dim: 0.4, look: SIMD2<Float>(0.03, -0.02))
        frame.adds = ["eye.R:closed_t": 0.5, "beak:closed": -1, "eye.L:closed_t": 0.5]
        let wire = frame.wire(sequence: 9, slot: 1, width: 242, height: 242)
        XCTAssertEqual(wire.style, 2)
        XCTAssertEqual(wire.adds.map(\.name), ["beak:closed", "eye.L:closed_t", "eye.R:closed_t"])
        var framer = DuckWire.Framer()
        framer.feed(DuckWire.encode(.render(wire)))
        XCTAssertEqual(framer.next(), .render(wire))
    }

    func testWireV1KeepsItsLittleEndianHeaderAndBody() {
        let message = DuckWire.Message.hello(.init(width: 0x0102, height: 0x0304, slots: 2, colorSpace: .displayP3))
        let frame = Data([9, 0, 0, 0, 1, 1, 0, 2, 1, 4, 3, 2, 1])
        let payload = frame.dropFirst(4)
        XCTAssertEqual(DuckWire.encode(message), frame)
        XCTAssertEqual(DuckWire.decode(payload), message)
        XCTAssertNil(DuckWire.decode(payload.dropLast()))
        XCTAssertNil(DuckWire.decode(payload + Data([0])))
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

    func testFramesArriveThroughSharedMemoryAndOnlyTheNewestQueuedFrameIsSent() throws {
        let server = startServer(delay: 50_000)
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path, maxInFlight: 1)
        let configuration = AIDuckRemote.Configuration(width: 8, height: 4, space: .sRGB)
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
        XCTAssertEqual(shown.map(\.request.sample), shown.map(\.request.sample).sorted())
        XCTAssertNotNil(shown.last?.image)
        XCTAssertEqual(frames.pixels.last?.premultipliedBGRA, Data(repeating: 6, count: 8 * 4 * 4))
        XCTAssertEqual(frames.pixels.first?.premultipliedBGRA, Data(repeating: 1, count: 8 * 4 * 4))
        XCTAssertEqual(shown.last?.beak, SIMD2<Float>(0.6, 0))
        XCTAssertEqual(server.seen.renders.count, shown.count)
        XCTAssertEqual(server.seen.hellos, 1)
    }

    func testAMissingServerIsRetriedQuietlyAndPickedUpWhenItAppears() throws {
        let path = socketPath()
        var notify: (() -> Void)?
        let (remote, frames) = makeRemote(path: path, watcher: { notify = $0 })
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
        let path = socketPath()
        let first = FakeServer(path: path)
        first.start()
        let (remote, frames) = makeRemote(path: path)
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
        let server = startServer()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(frames.wait(for: 1))
        remote.request(request(2), configuration: AIDuckRemote.Configuration(width: 6, height: 6, space: .sRGB))
        XCTAssertTrue(frames.wait(for: 2))
        XCTAssertEqual(frames.all.last?.image?.width, 6)
        XCTAssertEqual(server.seen.hellos, 2)
        XCTAssertEqual(remote.state.connects, 2)
    }

    func testPausedDuckLetsTheConnectionGo() throws {
        let path = socketPath()
        var notify = 0
        let (remote, _) = makeRemote(path: path, watcher: { _ in notify += 1 })
        remote.request(request(1), configuration: configuration)
        usleep(100_000)
        remote.cancelPending()
        XCTAssertFalse(remote.state.pending)
        remote.close()
        let state = remote.state
        XCTAssertEqual(state.phase, .idle)
        XCTAssertFalse(state.watching)
        XCTAssertEqual(notify, 1)
    }

    func testAWelcomeWithExtraDescriptorsIsRefusedWithoutLeaks() {
        let server = startServer(behavior: .extraDescriptors)
        defer { server.stop() }
        let before = Self.openDescriptors()
        let (remote, frames) = makeRemote(path: server.path)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote) { $0.state.phase == .waiting })
        usleep(200_000)
        XCTAssertTrue(frames.all.isEmpty)
        XCTAssertTrue(Self.openDescriptors().isSubset(of: before))
        remote.close()
    }

    func testARegularFileIsNotAcceptedAsSharedMemory() {
        let server = startServer()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path, realMemoryCheck: true)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote) { $0.state.phase == .waiting })
        XCTAssertTrue(frames.all.isEmpty)
        let file = Self.temporaryFile(size: 64)
        XCTAssertFalse(Platform.current.regularFiles.isSharedMemory(file, size: 64 ... 128))
        close(file)
        let folder = open("/tmp", O_RDONLY)
        XCTAssertFalse(Platform.current.regularFiles.isSharedMemory(folder, size: 0 ... .max))
        close(folder)
    }

    #if os(Linux)
    private static func memory(size: Int, sealed: Bool) -> Int32 {
        let descriptor = duck_memory_create()
        ftruncate(descriptor, off_t(size))
        if sealed {
            let addSeals: Int32 = 1033, shrinkSeal: Int32 = 0x0002
            XCTAssertEqual(fcntl(descriptor, addSeals, shrinkSeal), 0)
        }
        return descriptor
    }

    func testMemorySealedAgainstShrinkingCarriesFrames() {
        let server = FakeServer(path: socketPath())
        server.makeMemory = { Self.memory(size: $0, sealed: true) }
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path, realMemoryCheck: true)
        for sample in 1 ... 3 {
            remote.request(request(Double(sample)), configuration: configuration)
            XCTAssertTrue(frames.wait(for: sample))
        }
        XCTAssertEqual(frames.pixels.map(\.premultipliedBGRA), (1 ... 3).map { Data(repeating: $0, count: 64) })
        XCTAssertEqual(remote.state.connects, 1)
    }

    func testMemoryThatCanShrinkIsRefused() {
        let server = FakeServer(path: socketPath())
        server.makeMemory = { Self.memory(size: $0, sealed: false) }
        server.start()
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path, realMemoryCheck: true)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote) { $0.state.phase == .waiting })
        XCTAssertTrue(frames.all.isEmpty)
    }

    func testSharedMemoryMustHaveTheExpectedSize() {
        let memory = Self.memory(size: 100, sealed: true)
        defer { close(memory) }
        let files = Platform.current.regularFiles
        XCTAssertTrue(files.isSharedMemory(memory, size: 100 ... 100))
        XCTAssertFalse(files.isSharedMemory(memory, size: 101 ... 200))
        XCTAssertFalse(files.isSharedMemory(memory, size: 1 ... 99))
        XCTAssertFalse(files.isSharedMemory(-1, size: 0 ... .max))
    }
    #endif

    #if os(Linux) || os(Android)
    func testConnectionSocketSetsCloseOnExec() {
        let server = startServer()
        defer { server.stop() }
        var flags: Int32 = -1
        let endpoint = AIDuckRemoteEndpoint(socketPath: { server.path }, isTrusted: { fd in
            flags = fcntl(fd, F_GETFD)
            return false
        }, watch: { _, _ in {} }, makeImage: { _, _ in nil })
        let result = AIDuckConnection.open(path: server.path, configuration: configuration, slots: 3, endpoint: endpoint)
        guard case .failure(.untrusted) = result else {
            return XCTFail("expected untrusted failure")
        }
        XCTAssertNotEqual(flags, -1)
        XCTAssertNotEqual(flags & FD_CLOEXEC, 0)
    }
    #endif

    func testModelFailuresHoldFurtherFrames() {
        let server = startServer(behavior: .noModel)
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path)
        var events: [AIDuckRemote.Event] = []
        remote.onEvent = { events.append($0) }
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
        let server = startServer(behavior: .silent)
        defer { server.stop() }
        let (remote, _) = makeRemote(path: server.path)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote, until: { $0.state.stalls == 1 }, timeout: AIDuckRemote.stallTimeout + 1.5))
        XCTAssertTrue(settle(remote, until: { $0.state.connects >= 2 }, timeout: 2))
        XCTAssertEqual(server.seen.hellos, remote.state.connects)
    }

    func testAnUnsupportedVersionIsFinal() {
        let server = startServer(behavior: .oldVersion)
        defer { server.stop() }
        var notify: (() -> Void)?
        let (remote, _) = makeRemote(path: server.path, watcher: { notify = $0 })
        var events: [AIDuckRemote.Event] = []
        remote.onEvent = { events.append($0) }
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
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote) { $0.state.phase == .unusable })
        XCTAssertEqual(remote.state.connects, 0)
        XCTAssertFalse(remote.state.watching)
    }

    func testTheWatcherDoesNotBypassARefusal() {
        let server = startServer(behavior: .refuse)
        defer { server.stop() }
        var notify: (() -> Void)?
        let (remote, _) = makeRemote(path: server.path, watcher: { notify = $0 })
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(settle(remote) { $0.state.phase == .refused })
        for _ in 0 ..< 5 {
            notify?()
        }
        usleep(300_000)
        XCTAssertEqual(remote.state.connects, 1)
    }

    func testStrangeBeaksAreDropped() {
        let server = startServer(behavior: .strangeBeak)
        defer { server.stop() }
        let (remote, frames) = makeRemote(path: server.path)
        remote.request(request(1), configuration: configuration)
        XCTAssertTrue(frames.wait(for: 1))
        XCTAssertNotNil(frames.all.first?.image)
        XCTAssertNil(frames.all.first?.beak)
        XCTAssertNil(AIDuckRemote.saneBeak(SIMD2<Float>(.infinity, 0)))
        XCTAssertEqual(AIDuckRemote.saneBeak(SIMD2<Float>(0.5, -0.25)), SIMD2<Float>(0.5, -0.25))
    }
}
