import BoundedInflateNative
import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import LottieRenderCore
@testable import LottieRenderXPC
import PlatformServices
import XCTest

final class LottieRenderProcessTests: XCTestCase {
    private struct Size {
        let width: Int32
        let height: Int32
        let row: Int32

        init(_ width: Int32, _ height: Int32, _ row: Int32? = nil) { (self.width, self.height, self.row) = (width, height, row ?? width * 4) }
    }

    #if os(Windows)
    private static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.lottieRender.name: IsolatedHelper.lottieRender.name])

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    private static let animations = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/tgs").standardizedFileURL
    private let backend = RecordingBackend(ProcessIsolatedBackend(directory: LottieRenderProcessTests.programs))
    private var earlier: Set<HelperProcesses.ID> = []
    private var services: [IsolatedService] = []

    override func setUp() { earlier = Set(running()) }
    override func tearDown() { services = [] }

    private func empty(_ name: String) -> Data { Data(#"{"v":"5","nm":"\#(name)","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[]}"#.utf8) }

    private func file(_ name: String) throws -> Data { try Data(contentsOf: Self.animations.appendingPathComponent(name + ".tgs")) }

    private func json(_ data: Data) throws -> Data { try XCTUnwrap(NativeBoundedInflate.decompress(data, format: .gzip, maximumOutputSize: 8 << 20)) }

    private func local(_ data: Data) throws -> LocalLottie {
        try XCTUnwrap(LocalLottie(json: String(decoding: json(data), as: UTF8.self)))
    }

    private func service(_ backend: IsolatedBackend? = nil) -> IsolatedService {
        services.append(Platform.headless(isolatedHelpers: backend ?? self.backend).isolatedService(.lottieRender))
        return services[services.count - 1]
    }

    private func body(_ animation: LottieIsolatedAnimation, _ index: Int32, _ size: Size) throws -> Data {
        let batch = try XCTUnwrap(LottieFrameBatch(frame: index, count: 1, step: 1, width: size.width, height: size.height, bytesPerRow: size.row))
        return try XCTUnwrap(LottiePayload.render(id: animation.id, batch: batch, colors: []).encode())
    }

    private func pool(_ service: IsolatedService) -> LottieRenderPool {
        LottieRenderPool(client: LottieIsolatedClient { service })
    }

    private func make(_ pool: LottieRenderPool, data: Data, options: LottieRenderOptions = LottieRenderOptions(), colors: [FrameSourceKeyPathColor] = []) -> LottieFrameSourceSession? {
        let base = options.color.flatMap { $0.count == 3 ? FrameSourceColor(red: $0[0], green: $0[1], blue: $0[2]) : nil }
        let desc = FrameSourceDescriptor(contentId: "proc/" + UUID().uuidString, fitzModifier: options.fitzModifier, baseColor: base, keyPathColors: colors)
        return LottieFrameSourceSession(source: pool.frameSource, descriptor: desc, data: data, timeout: 30, allowMainThread: true)
    }

    private func frame(_ renderer: LottieFrameSourceSession, _ index: Int32, _ size: Size) -> Data? {
        var pixels = [UInt8](repeating: 0, count: max(0, Int(size.row) * Int(size.height)))
        return renderer.render(frame: index, pixels: &pixels, width: size.width, height: size.height, bytesPerRow: size.row, timeout: 30) ? Data(pixels) : nil
    }

    private func frame(_ animation: LocalLottie, _ index: Int32, _ size: Size) throws -> Data {
        try XCTUnwrap(animation.renderedFrame(index, width: size.width, height: size.height, bytesPerRow: size.row))
    }

    private func outcome<Value>(_ start: (@escaping (Result<Value, IsolatedServiceError>) -> Void) -> Void) -> Result<Value, IsolatedServiceError> {
        let done = expectation(description: "answer")
        var result = Result<Value, IsolatedServiceError>.failure(.unavailable)
        start { value in
            result = value
            done.fulfill()
        }
        wait(for: [done], timeout: 40)
        return result
    }

    private func running() -> [HelperProcesses.ID] {
        HelperProcesses.running(IsolatedHelper.lottieRender.name).filter { !earlier.contains($0) }
    }

    private func awaitTrue(_ description: String, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 30)
        while !condition() {
            guard Date() < limit else { return XCTFail("timed out: " + description) }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func stop() throws -> HelperProcesses.ID {
        let process = try XCTUnwrap(running().first)
        XCTAssertTrue(HelperProcesses.stop(process))
        return process
    }

    func testTheAppsClientPlaysAnimationsWithTheFramesOfTheRenderer() throws {
        let pool = pool(service())
        for name in ["menu_bookmark", "menu_apps", "fragment_username"] {
            let data = try file(name), renderer = try XCTUnwrap(make(pool, data: data)), local = try local(data), timing = local.lottieTiming
            XCTAssertEqual([renderer.startFrame(), renderer.endFrame(), renderer.fps()], [timing.start, timing.end, timing.fps])
            var drawn = Set<Data>()
            for size in [Size(60, 60), Size(100, 100, 448), Size(180, 120), Size(33, 97, 160)] {
                for index in [timing.start, (timing.start + timing.end) / 2, timing.end - 1] {
                    let expected = try frame(local, index, size)
                    XCTAssertEqual(frame(renderer, index, size), expected, "\(name) \(index)")
                    if expected.contains(where: { $0 != 0 }) { drawn.insert(expected) }
                }
            }
            XCTAssertGreaterThan(drawn.count, 4, name)
            for step: Int32 in 1 ... 2 {
                for index in stride(from: timing.start, to: timing.end, by: Int(step)) { XCTAssertEqual(frame(renderer, index, Size(72, 72, 320)), try frame(local, index, Size(72, 72, 320))) }
            }
        }
        XCTAssertEqual(running().count, 1)
    }

    func testTheInstalledHelperServesTheAppsDefaultClient() throws {
        let previous = Platform.current
        defer { Platform.install(previous) }
        ProcessIsolatedBackend.install(directory: Self.programs)
        let pool = LottieRenderPool(client: LottieIsolatedClient())
        pool.prewarm()
        let data = try file("menu_bookmark"), renderer = try XCTUnwrap(make(pool, data: data))
        XCTAssertEqual(frame(renderer, 3, Size(64, 64)), try frame(try local(data), 3, Size(64, 64)))
        XCTAssertEqual(running().count, 1)
        withExtendedLifetime(renderer) {}
    }

    func testAFullHelperRefusesMoreWithoutBlameAndOpensThemWhenOthersClose() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(512, 512), local = try local(data)
        let large = try json(data) + Data(repeating: UInt8(ascii: " "), count: 4 << 20), key = LottieIsolatedClient.policyKey(for: large)
        let lock = NSLock()
        var notes: [String] = []
        pool.client.log = { note in lock.withLock { notes.append(note) } }
        let playing = try (0 ..< 4).map { _ in try XCTUnwrap(make(pool, data: data)) }
        var others: [LottieFrameSourceSession] = []
        while others.count < 200, let next = make(pool, data: large) { others.append(next) }
        XCTAssertTrue((32 ..< 200).contains(others.count))
        XCTAssertNil(make(pool, data: large))
        let red = try XCTUnwrap(LottieColorValue(keyPath: "**", red: 1, green: 0, blue: 0))
        let redColor = [FrameSourceKeyPathColor(keyPath: red.keyPath, color: FrameSourceColor(red: red.red, green: red.green, blue: red.blue))]
        var current = playing
        for index: Int32 in 0 ... 6 {
            if index == 4 {
                local.setColor(red)
                current = try (0 ..< 4).map { _ in try XCTUnwrap(make(pool, data: data, colors: redColor)) }
            }
            let expected = try frame(local, index, size)
            for renderer in current { XCTAssertEqual(frame(renderer, index, size), expected) }
        }
        XCTAssertEqual(lock.withLock { notes }, [])
        XCTAssertEqual(pool.frameSource.block(key)?.isPoisoned, false)
        others.removeLast(8)
        awaitTrue("opened after others closed") { make(pool, data: large) != nil }
        XCTAssertEqual(backend.launches, 1)
        withExtendedLifetime(others) {}
    }

    func testMoreAnimationsThanFitAtOnceAllDraw() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(512, 512), local = try local(data)
        let renderers = try (0 ..< 300).map { _ in try XCTUnwrap(make(pool, data: data)) }
        for index: Int32 in [0, 9] {
            let expected = try frame(local, index, size)
            XCTAssertTrue(renderers.allSatisfy { frame($0, index, size) == expected })
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testManyLargeFramesAtOnceKeepTheHelper() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(3000, 3000), local = try local(data), expected = try frame(local, 0, size)
        let failures = NSLock(), done = DispatchGroup()
        var wrong = 0
        for _ in 0 ..< 16 {
            done.enter()
            Thread.detachNewThread { [self] in
                if make(pool, data: data).flatMap({ self.frame($0, 0, size) }) != expected { failures.withLock { wrong += 1 } }
                done.leave()
            }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 60), .success)
        XCTAssertEqual([wrong, backend.launches], [0, 1])
    }

    func testColorsAndSkinToneReachThePixelsAndSurviveARestart() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(64, 64)
        var renderer = try XCTUnwrap(make(pool, data: data))
        let local = try local(data)
        let plain = try XCTUnwrap(frame(renderer, 5, size))
        var applied: [FrameSourceKeyPathColor] = []
        for path in ["missing.layer", "**"] {
            applied.append(FrameSourceKeyPathColor(keyPath: path, color: FrameSourceColor(red: 1, green: 0, blue: 0)))
            renderer = try XCTUnwrap(make(pool, data: data, colors: applied))
            local.setColor(try XCTUnwrap(LottieColorValue(keyPath: path, red: 1, green: 0, blue: 0)))
            XCTAssertEqual(frame(renderer, 5, size), try frame(local, 5, size), path)
        }
        let red = [UInt8](try XCTUnwrap(frame(renderer, 5, size)))
        XCTAssertNotEqual(Data(red), plain)
        for pixel in stride(from: 0, to: red.count, by: 4) where red[pixel + 3] != 0 { XCTAssertEqual([red[pixel], red[pixel + 1], red[pixel + 2]], [0, 0, red[pixel + 3]]) }
        let process = try XCTUnwrap(running().first)
        XCTAssertTrue(HelperProcesses.end(process))
        awaitTrue("ended") { !running().contains(process) }
        let next = try frame(local, 6, size)
        awaitTrue("drawn again") { frame(renderer, 6, size) == next }
        XCTAssertEqual(backend.launches, 2)
        let fill = #"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[{"ty":4,"nm":"é","ip":0,"op":10,"st":0,"ks":{},"shapes":[{"ty":"gr","it":[{"ty":"rc","p":{"a":0,"k":[32,32]},"s":{"a":0,"k":[64,64]},"r":{"a":0,"k":0}},{"ty":"fl","c":{"a":0,"k":[1,0.6941,0.2235,1]},"o":{"a":0,"k":100}},{"ty":"tr"}]}]}]}"#
        for (options, pixel) in [(LottieRenderOptions(), [56, 176, 255, 255]), (LottieRenderOptions(color: [0, 0, 1]), [255, 0, 0, 255]), (LottieRenderOptions(fitzModifier: 4), [34, 42, 71, 255])] as [(LottieRenderOptions, [UInt8])] {
            let filled = try XCTUnwrap(make(pool, data: Data(fill.utf8), options: options))
            XCTAssertEqual(try XCTUnwrap(frame(filled, 0, size)).prefix(4).map { $0 }, pixel)
        }
    }

    func testDamagedAndOversizedFilesAreRefusedByTheSameHelper() throws {
        let service = service(), pool = pool(service), data = try file("menu_bookmark")
        let first = try XCTUnwrap(make(pool, data: data)), process = running()
        var damaged = data
        damaged[damaged.count / 2] ^= 0xff
        let nested = Data((String(repeating: "[", count: 100_000)).utf8)
        let bomb = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3]) + Data(repeating: 0xff, count: 4096)
        let endless = Data(#"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"assets":[{"id":"a","layers":[{"ty":0,"refId":"a","w":64,"h":64,"ip":0,"op":10,"st":0,"ks":{}}]}],"layers":[{"ty":0,"refId":"a","w":64,"h":64,"ip":0,"op":10,"st":0,"ks":{}}]}"#.utf8)
        for input in [Data("{".utf8), Data("not lottie".utf8), Data([0xff, 0xfe, 0]), data.dropLast(), data + data, damaged, nested, bomb] {
            guard case .failure(.rejected(.malformedInput)) = outcome({ pool.client.open(Data(input), completion: $0) }) else { return XCTFail("\(input.count) bytes") }
            XCTAssertNil(make(pool, data: Data(input)))
        }
        if let renderer = make(pool, data: endless, colors: [FrameSourceKeyPathColor(keyPath: "**", color: FrameSourceColor(red: 1, green: 0, blue: 0))]) {
            _ = frame(renderer, 0, Size(64, 64))
        }
        let oversizedOpen = outcome {
            pool.client.open(data, options: LottieRenderOptions(maximumOutputSize: 64), completion: $0)
        }
        guard case .failure(.rejected) = oversizedOpen else { return XCTFail("oversized") }
        XCTAssertNil(make(pool, data: Data(#"{"v":"5","fr":500,"ip":0,"op":10,"w":64,"h":64,"layers":[]}"#.utf8)))
        XCTAssertNil(make(pool, data: Data(count: LottieRenderLimits.maximumJSONSize + 1)))
        XCTAssertNotNil(frame(first, 1, Size(48, 48)))
        XCTAssertEqual(running(), process)
        XCTAssertEqual(process.count, 1)
    }

    func testFramesStopAtTheReplyLimit() throws {
        let service = service(), pool = pool(service), data = try file("menu_bookmark"), renderer = try XCTUnwrap(make(pool, data: data)), process = running()
        let largest = Size(4096, 4095)
        XCTAssertEqual(frame(renderer, 12, largest), try frame(try local(data), 12, largest))
        for size in [Size(4096, 4096), Size(0, 10), Size(10, 10, 36), Size(20000, 10), Size(10, 10, 42)] { XCTAssertNil(frame(renderer, 0, size)) }
        XCTAssertNil(frame(renderer, renderer.endFrame() + 1, Size(10, 10)))
        XCTAssertEqual(running(), process)
        let invalid = Data(count: 8)
        XCTAssertThrowsError(try service.submitAndWait(LottieOperation.render.id, payload: invalid, timeout: 5)) { XCTAssertEqual($0 as? IsolatedServiceError, .invalidRequest) }
        XCTAssertThrowsError(try service.submitAndWait(LottieOperation.close.id, payload: XCTUnwrap(LottiePayload.close(id: 1).encode()), timeout: 5)) {
            XCTAssertEqual($0 as? IsolatedServiceError, .rejected(.malformedInput))
        }
    }

    func testManyAnimationsPlayAtOnce() throws {
        let pool = pool(service()), names = ["menu_bookmark", "menu_apps", "fragment_username"], size = Size(96, 96)
        let files = try names.map(file), expected = try files.map { data in try (0 ..< 8).map { try frame(try local(data), $0, size) } }
        let failures = NSLock(), done = DispatchGroup()
        var wrong = 0
        for index in 0 ..< 24 {
            done.enter()
            Thread.detachNewThread { [self] in
                let renderer = make(pool, data: files[index % 3])
                for number in 0 ..< 8 where renderer.flatMap({ self.frame($0, Int32(number), size) }) != expected[index % 3][number] { failures.withLock { wrong += 1 } }
                done.leave()
            }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 60), .success)
        XCTAssertEqual(wrong, 0)
        XCTAssertEqual(running().count, 1)
    }

    func testACancelledDrawingStaysSilentAndTheHelperGoesOn() throws {
        let service = service(), pool = pool(service), data = try file("fragment_username"), renderer = try XCTUnwrap(make(pool, data: data))
        let animation = try outcome { pool.client.open(data, completion: $0) }.get()
        let body = try body(animation, 0, Size(1000, 1000)), cancelled = expectation(description: "cancelled"), process = try stop()
        let request = service.submit(LottieOperation.render.id, payload: body, timeout: 30) { result in
            XCTAssertEqual(result.map(\.count), .failure(.cancelled))
            cancelled.fulfill()
        }
        awaitTrue("sent") { backend.sent(body) == 1 }
        request.cancel()
        wait(for: [cancelled], timeout: 30)
        XCTAssertTrue(HelperProcesses.resume(process))
        XCTAssertEqual(frame(renderer, 2, Size(64, 64)), try frame(try local(data), 2, Size(64, 64)))
        XCTAssertEqual(running(), [process])
        XCTAssertEqual(backend.sent(body), 1)
        XCTAssertEqual(backend.launches, 1)
    }

    func testAKilledHelperLosesItsFrameAndTheNextFrameStartsAnother() throws {
        let pool = pool(service()), data = try file("menu_bookmark"), renderer = try XCTUnwrap(make(pool, data: data)), size = Size(64, 64)
        let animation = try outcome { pool.client.open(data, completion: $0) }.get()
        let body = try body(animation, 4, size), first = try stop(), lost = expectation(description: "lost")
        pool.client.renderBytes(animation, try XCTUnwrap(LottieFrameBatch(frame: 4, count: 1, step: 1, width: size.width, height: size.height, bytesPerRow: size.row))) { result in
            if case .success = result { XCTFail("expected lost") }
            lost.fulfill()
        }
        awaitTrue("sent") { backend.sent(body) == 1 }
        XCTAssertTrue(HelperProcesses.end(first))
        wait(for: [lost], timeout: 30)
        XCTAssertEqual(backend.sent(body), 1)
        XCTAssertEqual(frame(renderer, 4, size), try frame(try local(data), 4, size))
        XCTAssertNotEqual(try XCTUnwrap(running().first), first)
        XCTAssertEqual(backend.launches, 2)
    }

    func testACrashLosesTheRunningRequestsAndTheWaitingOneIsServedByTheNextHelper() throws {
        let client = pool(service()).client, slots = IsolatedHelper.lottieRender.maximumConcurrentRequests, waiting = empty("waiting")
        XCTAssertNoThrow(try outcome { client.warmUp(completion: $0) }.get())
        let process = try stop(), lost = expectation(description: "lost"), served = expectation(description: "served")
        lost.expectedFulfillmentCount = slots
        for slot in 0 ..< slots {
            client.open(empty("slot \(slot)")) { result in
                XCTAssertEqual(result, .failure(.connectionLost))
                lost.fulfill()
            }
        }
        awaitTrue("sent") { (0 ..< slots).allSatisfy { backend.sent(empty("slot \($0)")) == 1 } }
        client.open(waiting) { result in
            XCTAssertEqual(try? result.get().end, 10)
            served.fulfill()
        }
        XCTAssertTrue(HelperProcesses.end(process))
        wait(for: [lost, served], timeout: 30)
        XCTAssertEqual((0 ..< slots).map { backend.sent(empty("slot \($0)")) }, Array(repeating: 1, count: slots))
        XCTAssertEqual(backend.launches, 2)
    }

    func testAFileThatAlwaysEndsTheHelperIsBlockedAndOthersStillPlay() throws {
        let pool = pool(service()), client = pool.client, fatal = empty("fatal"), key = LottieIsolatedClient.policyKey(for: fatal), rounds = 6
        for round in 1 ... rounds {
            XCTAssertEqual(pool.frameSource.block(key)?.isPoisoned, false)
            XCTAssertNoThrow(try outcome { client.warmUp(completion: $0) }.get())
            let process = try stop(), lost = expectation(description: "lost")
            client.open(fatal) { result in
                XCTAssertEqual(result, .failure(.connectionLost))
                lost.fulfill()
            }
            awaitTrue("sent") { backend.sent(fatal) == round }
            XCTAssertTrue(HelperProcesses.end(process))
            wait(for: [lost], timeout: 30)
            XCTAssertEqual(backend.launches, round)
        }
        XCTAssertEqual(pool.frameSource.block(key)?.isPoisoned, true)
        XCTAssertNil(make(pool, data: fatal))
        XCTAssertEqual([backend.launches, backend.sent(fatal)], [rounds, rounds])
        let data = try file("menu_bookmark"), renderer = try XCTUnwrap(make(pool, data: data))
        XCTAssertEqual(frame(renderer, 4, Size(64, 64)), try frame(try local(data), 4, Size(64, 64)))
        XCTAssertEqual([backend.launches, backend.sent(fatal)], [rounds + 1, rounds])
    }

    #if os(Linux)
    func testTheProgramRunsLockedDownWithLimits() throws {
        let resource = __rlimit_resource_t(RLIMIT_STACK.rawValue)
        var stack = rlimit()
        XCTAssertEqual(getrlimit(resource, &stack), 0)
        var large = rlimit(rlim_cur: min(64 << 20, stack.rlim_max), rlim_max: stack.rlim_max)
        XCTAssertEqual(setrlimit(resource, &large), 0)
        defer { setrlimit(resource, &stack) }
        let service = service(), own = try XCTUnwrap(HelperProcesses.status("self")["Seccomp_filters"].flatMap { Int($0) })
        XCTAssertNotNil(make(pool(service), data: try file("menu_bookmark")))
        let process = try XCTUnwrap(running().first), status = try HelperProcesses.status("\(process)")
        XCTAssertEqual([status["NoNewPrivs"], status["Seccomp"]], ["1", "2"])
        XCTAssertGreaterThan(try XCTUnwrap(status["Seccomp_filters"].flatMap { Int($0) }), own)
        let limits = try String(contentsOfFile: "/proc/\(process)/limits", encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        for limit in [["Max", "address", "space", "1073741824", "1073741824"], ["Max", "stack", "size", "8388608", "8388608"], ["Max", "file", "size", "0", "0"], ["Max", "open", "files", "32", "32"]] {
            XCTAssertTrue(limits.contains { $0.starts(with: limit) }, limit.joined(separator: " "))
        }
    }
    #endif

    func testAProgramOutsideTheSandboxRefusesToRunAndAMissingOneDrawsNothing() throws {
        let program = Process()
        program.executableURL = URL(fileURLWithPath: try XCTUnwrap(IsolatedHelper.lottieRender.program(in: Self.programs)))
        program.standardInput = FileHandle.nullDevice
        try program.run()
        program.waitUntilExit()
        XCTAssertEqual(program.terminationStatus, 1)
        let pool = pool(service(ProcessIsolatedBackend(directory: Self.animations))), data = try file("menu_bookmark")
        guard case .failure(.unavailable) = outcome({ pool.client.open(data, completion: $0) }) else { return XCTFail("opened without a helper") }
        XCTAssertNil(make(pool, data: data))
    }
}
