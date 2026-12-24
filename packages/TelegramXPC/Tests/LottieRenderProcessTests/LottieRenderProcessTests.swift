import BoundedInflateNative
import Foundation
import Glibc
import IsolatedProcess
import LottieRenderCore
import LottieRenderPortable
@testable import LottieRenderXPC
import PlatformServices
import XCTest

private final class RecordingBackend: IsolatedBackend {
    private let lock = NSLock()
    private var frames: [Data] = []
    private var started = 0

    var launches: Int { lock.withLock { started } }
    func sent(_ part: Data) -> Int { lock.withLock { frames.filter { $0.range(of: part) != nil }.count } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let link = try ProcessIsolatedBackend(directory: LottieRenderProcessTests.programs).launch(helper, events: events)
        lock.withLock { started += 1 }
        return Connection(link) { [self] frame in lock.withLock { frames.append(frame) } }
    }

    private final class Connection: IsolatedConnection {
        private let link: IsolatedConnection
        private let record: (Data) -> Void

        init(_ link: IsolatedConnection, record: @escaping (Data) -> Void) {
            self.link = link
            self.record = record
        }

        func send(_ frame: Data) {
            record(frame)
            link.send(frame)
        }

        func terminate() { link.terminate() }
    }
}

final class LottieRenderProcessTests: XCTestCase {
    private struct Size {
        let width: Int32
        let height: Int32
        let row: Int32

        init(_ width: Int32, _ height: Int32, _ row: Int32? = nil) { (self.width, self.height, self.row) = (width, height, row ?? width * 4) }
    }

    fileprivate static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private static let animations = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../../Resources/tgs").standardizedFileURL
    private let backend = RecordingBackend()
    private var earlier: Set<pid_t> = []
    private var services: [IsolatedService] = []

    override func setUp() { earlier = Set(running()) }
    override func tearDown() { services = [] }

    private func empty(_ name: String) -> Data { Data(#"{"v":"5","nm":"\#(name)","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[]}"#.utf8) }

    private func file(_ name: String) throws -> Data { try Data(contentsOf: Self.animations.appendingPathComponent(name + ".tgs")) }

    private func json(_ data: Data) throws -> Data { try XCTUnwrap(NativeBoundedInflate.decompress(data, format: .gzip, maximumOutputSize: 8 << 20)) }

    private func local(_ data: Data) throws -> PortableLottieAnimation {
        try XCTUnwrap(PortableLottieAnimation(json: String(decoding: json(data), as: UTF8.self)))
    }

    private func service(_ backend: IsolatedBackend? = nil) -> IsolatedService {
        services.append(Platform.headless(isolatedHelpers: backend ?? self.backend).isolatedService(.lottieRender))
        return services[services.count - 1]
    }

    private func body(_ animation: LottieIsolatedAnimation, _ index: Int32, _ size: Size) throws -> Data {
        let batch = try XCTUnwrap(LottieFrameBatch(frame: index, count: 1, step: 1, width: size.width, height: size.height, bytesPerRow: size.row))
        return try XCTUnwrap(LottiePayload.render(id: animation.id, batch: batch, colors: [], target: .reply).encode())
    }

    private func pool(_ service: IsolatedService) -> LottieRenderPool {
        let pool = LottieRenderPool(client: LottieIsolatedClient { service })
        pool.isMainThread = { false }
        pool.timeout = 30
        return pool
    }

    private func frame(_ renderer: LottieRemoteRenderer, _ index: Int32, _ size: Size) -> Data? {
        var pixels = [UInt8](repeating: 0x55, count: Int(size.row) * Int(size.height))
        return renderer.renderFrameIfPossible(with: index, pixels: &pixels, width: size.width, height: size.height, bytesPerRow: size.row) ? Data(pixels) : nil
    }

    private func frame(_ animation: PortableLottieAnimation, _ index: Int32, _ size: Size) throws -> Data {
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

    private func running() -> [pid_t] {
        let tasks = (try? FileManager.default.contentsOfDirectory(atPath: "/proc/self/task")) ?? []
        let children = tasks.flatMap { ((try? String(contentsOfFile: "/proc/self/task/\($0)/children", encoding: .utf8)) ?? "").split(separator: " ").compactMap { pid_t($0) } }
        return children.filter { !earlier.contains($0) && (try? String(contentsOfFile: "/proc/\($0)/comm", encoding: .utf8)) == String(IsolatedHelper.lottieRender.name.prefix(15)) + "\n" }
    }

    private func awaitTrue(_ description: String, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 30)
        while !condition() {
            guard Date() < limit else { return XCTFail("timed out: " + description) }
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    private func stop() throws -> pid_t {
        let process = try XCTUnwrap(running().first)
        XCTAssertEqual(kill(process, SIGSTOP), 0)
        awaitTrue("stopped") { (try? status("\(process)"))?["State"]?.hasPrefix("T") == true }
        return process
    }

    func testTheAppsClientPlaysAnimationsWithTheFramesOfTheRenderer() throws {
        let pool = pool(service())
        for name in ["menu_bookmark", "menu_apps", "fragment_username"] {
            let data = try file(name), renderer = try XCTUnwrap(pool.makeRenderer(data: data)), local = try local(data), timing = local.lottieTiming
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
        ProcessIsolatedBackend.install()
        let pool = LottieRenderPool(client: LottieIsolatedClient())
        pool.isMainThread = { false }
        pool.prewarm()
        let data = try file("menu_bookmark"), renderer = try XCTUnwrap(pool.makeRenderer(data: data))
        XCTAssertEqual(frame(renderer, 3, Size(64, 64)), try frame(try local(data), 3, Size(64, 64)))
        XCTAssertEqual(running().count, 1)
        withExtendedLifetime(renderer) {}
    }

    func testAFullHelperRefusesMoreWithoutBlameAndOpensThemWhenOthersClose() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(512, 512), local = try local(data)
        let large = try json(data) + Data(repeating: UInt8(ascii: " "), count: 4 << 20), key = LottieRenderPolicy.key(for: large)
        let playing = try (0 ..< 4).map { _ in try XCTUnwrap(pool.makeRenderer(data: data)) }
        var others: [LottieRemoteRenderer] = []
        while others.count < 200, let next = pool.makeRenderer(data: large) { others.append(next) }
        XCTAssertTrue((32 ..< 200).contains(others.count))
        XCTAssertNil(pool.makeRenderer(data: large))
        let red = try XCTUnwrap(LottieColorValue(keyPath: "**", red: 1, green: 0, blue: 0))
        for index: Int32 in 0 ... 6 {
            if index == 4 {
                local.setColor(red)
                playing.forEach { $0.setColor(keyPath: red.keyPath, red: red.red, green: red.green, blue: red.blue) }
            }
            let expected = try frame(local, index, size)
            for renderer in playing { XCTAssertEqual(frame(renderer, index, size), expected) }
        }
        XCTAssertEqual([pool.policy.failureCount(key), pool.policy.suspicionCount(key)], [0, 0])
        others.removeLast(8)
        awaitTrue("opened after others closed") { pool.makeRenderer(data: large) != nil }
        XCTAssertEqual(backend.launches, 1)
        withExtendedLifetime(others) {}
    }

    func testMoreAnimationsThanFitAtOnceAllDraw() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(512, 512), local = try local(data)
        let renderers = try (0 ..< 300).map { _ in try XCTUnwrap(pool.makeRenderer(data: data)) }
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
                if pool.makeRenderer(data: data).flatMap({ self.frame($0, 0, size) }) != expected { failures.withLock { wrong += 1 } }
                done.leave()
            }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 60), .success)
        XCTAssertEqual([wrong, backend.launches], [0, 1])
    }

    func testColorsAndSkinToneReachThePixelsAndSurviveARestart() throws {
        let pool = pool(service()), data = try file("menu_apps"), size = Size(64, 64)
        let renderer = try XCTUnwrap(pool.makeRenderer(data: data)), local = try local(data)
        let plain = try XCTUnwrap(frame(renderer, 5, size))
        for path in ["missing.layer", "**"] {
            renderer.setColor(keyPath: path, red: 1, green: 0, blue: 0)
            local.setColor(try XCTUnwrap(LottieColorValue(keyPath: path, red: 1, green: 0, blue: 0)))
            XCTAssertEqual(frame(renderer, 5, size), try frame(local, 5, size), path)
        }
        let red = [UInt8](try XCTUnwrap(frame(renderer, 5, size)))
        XCTAssertNotEqual(Data(red), plain)
        for pixel in stride(from: 0, to: red.count, by: 4) where red[pixel + 3] != 0 { XCTAssertEqual([red[pixel], red[pixel + 1], red[pixel + 2]], [0, 0, red[pixel + 3]]) }
        let process = try XCTUnwrap(running().first)
        XCTAssertEqual(kill(process, SIGKILL), 0)
        awaitTrue("ended") { !running().contains(process) }
        let next = try frame(local, 6, size)
        awaitTrue("drawn again") { frame(renderer, 6, size) == next }
        XCTAssertEqual(backend.launches, 2)
        let fill = #"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[{"ty":4,"nm":"é","ip":0,"op":10,"st":0,"ks":{},"shapes":[{"ty":"gr","it":[{"ty":"rc","p":{"a":0,"k":[32,32]},"s":{"a":0,"k":[64,64]},"r":{"a":0,"k":0}},{"ty":"fl","c":{"a":0,"k":[1,0.6941,0.2235,1]},"o":{"a":0,"k":100}},{"ty":"tr"}]}]}]}"#
        for (options, pixel) in [(LottieRenderOptions(), [56, 176, 255, 255]), (LottieRenderOptions(color: [0, 0, 1]), [255, 0, 0, 255]), (LottieRenderOptions(fitzModifier: 4), [34, 42, 71, 255])] as [(LottieRenderOptions, [UInt8])] {
            let filled = try XCTUnwrap(pool.makeRenderer(data: Data(fill.utf8), options: options))
            XCTAssertEqual(try XCTUnwrap(frame(filled, 0, size)).prefix(4).map { $0 }, pixel)
        }
    }

    func testDamagedAndOversizedFilesAreRefusedByTheSameHelper() throws {
        let service = service(), pool = pool(service), data = try file("menu_bookmark")
        let first = try XCTUnwrap(pool.makeRenderer(data: data)), process = running()
        var damaged = data
        damaged[damaged.count / 2] ^= 0xff
        let nested = Data((String(repeating: "[", count: 100_000)).utf8)
        let bomb = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 0, 3]) + Data(repeating: 0xff, count: 4096)
        let endless = Data(#"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"assets":[{"id":"a","layers":[{"ty":0,"refId":"a","w":64,"h":64,"ip":0,"op":10,"st":0,"ks":{}}]}],"layers":[{"ty":0,"refId":"a","w":64,"h":64,"ip":0,"op":10,"st":0,"ks":{}}]}"#.utf8)
        for input in [Data("{".utf8), Data("not lottie".utf8), Data([0xff, 0xfe, 0]), data.dropLast(), data + data, damaged, nested, bomb] {
            guard case .failure(.rejected(.malformedInput)) = outcome({ pool.client.open(Data(input), completion: $0) }) else { return XCTFail("\(input.count) bytes") }
            XCTAssertNil(pool.makeRenderer(data: Data(input)))
        }
        if let renderer = pool.makeRenderer(data: endless) {
            renderer.setColor(keyPath: "**", red: 1, green: 0, blue: 0)
            _ = frame(renderer, 0, Size(64, 64))
        }
        XCTAssertNil(pool.makeRenderer(data: data, options: LottieRenderOptions(maximumOutputSize: 64)))
        XCTAssertNil(pool.makeRenderer(data: Data(#"{"v":"5","fr":500,"ip":0,"op":10,"w":64,"h":64,"layers":[]}"#.utf8)))
        XCTAssertNil(pool.makeRenderer(data: Data(count: LottieRenderLimits.maximumJSONSize + 1)))
        XCTAssertNotNil(frame(first, 1, Size(48, 48)))
        XCTAssertEqual(running(), process)
        XCTAssertEqual(process.count, 1)
    }

    func testFramesStopAtTheReplyLimit() throws {
        let service = service(), pool = pool(service), data = try file("menu_bookmark"), renderer = try XCTUnwrap(pool.makeRenderer(data: data)), process = running()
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
                let renderer = pool.makeRenderer(data: files[index % 3])
                for number in 0 ..< 8 where renderer.flatMap({ self.frame($0, Int32(number), size) }) != expected[index % 3][number] { failures.withLock { wrong += 1 } }
                done.leave()
            }
        }
        XCTAssertEqual(done.wait(timeout: .now() + 60), .success)
        XCTAssertEqual(wrong, 0)
        XCTAssertEqual(running().count, 1)
    }

    func testACancelledDrawingStaysSilentAndTheHelperGoesOn() throws {
        let service = service(), pool = pool(service), data = try file("fragment_username"), renderer = try XCTUnwrap(pool.makeRenderer(data: data))
        let body = try body(try XCTUnwrap(renderer.animation), 0, Size(1000, 1000)), cancelled = expectation(description: "cancelled"), process = try stop()
        let request = service.submit(LottieOperation.render.id, payload: body, timeout: 30) { result in
            XCTAssertEqual(result.map(\.count), .failure(.cancelled))
            cancelled.fulfill()
        }
        awaitTrue("sent") { backend.sent(body) == 1 }
        request.cancel()
        wait(for: [cancelled], timeout: 30)
        XCTAssertEqual(kill(process, SIGCONT), 0)
        XCTAssertEqual(frame(renderer, 2, Size(64, 64)), try frame(try local(data), 2, Size(64, 64)))
        XCTAssertEqual(running(), [process])
        XCTAssertEqual(backend.sent(body), 1)
        XCTAssertEqual(backend.launches, 1)
    }

    func testAKilledHelperLosesItsFrameAndTheNextFrameStartsAnother() throws {
        let pool = pool(service()), data = try file("menu_bookmark"), renderer = try XCTUnwrap(pool.makeRenderer(data: data)), size = Size(64, 64)
        let body = try body(try XCTUnwrap(renderer.animation), 4, size), first = try stop(), lost = expectation(description: "lost")
        Thread.detachNewThread { [self] in
            XCTAssertNil(frame(renderer, 4, size))
            lost.fulfill()
        }
        awaitTrue("sent") { backend.sent(body) == 1 }
        XCTAssertEqual(kill(first, SIGKILL), 0)
        wait(for: [lost], timeout: 30)
        XCTAssertEqual(backend.sent(body), 1)
        XCTAssertEqual(frame(renderer, 4, size), try frame(try local(data), 4, size))
        XCTAssertNotEqual(try XCTUnwrap(running().first), first)
        XCTAssertEqual(backend.launches, 2)
        XCTAssertFalse(renderer.hasTerminalFailure)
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
        XCTAssertEqual(kill(process, SIGKILL), 0)
        wait(for: [lost, served], timeout: 30)
        XCTAssertEqual((0 ..< slots).map { backend.sent(empty("slot \($0)")) }, Array(repeating: 1, count: slots))
        XCTAssertEqual(backend.launches, 2)
    }

    func testAFileThatAlwaysEndsTheHelperIsBlockedAndOthersStillPlay() throws {
        let pool = pool(service()), client = pool.client, fatal = empty("fatal"), rounds = LottieRenderPolicy.failuresBeforePoisoned * LottieRenderPolicy.suspicionsPerStrike
        for round in 1 ... rounds {
            XCTAssertFalse(client.policy.isPoisoned(LottieRenderPolicy.key(for: fatal)))
            XCTAssertNoThrow(try outcome { client.warmUp(completion: $0) }.get())
            let process = try stop(), lost = expectation(description: "lost")
            client.open(fatal) { result in
                XCTAssertEqual(result, .failure(.connectionLost))
                lost.fulfill()
            }
            awaitTrue("sent") { backend.sent(fatal) == round }
            XCTAssertEqual(kill(process, SIGKILL), 0)
            wait(for: [lost], timeout: 30)
            XCTAssertEqual(backend.launches, round)
        }
        XCTAssertTrue(client.policy.isPoisoned(LottieRenderPolicy.key(for: fatal)))
        XCTAssertNil(pool.makeRenderer(data: fatal))
        XCTAssertEqual([backend.launches, backend.sent(fatal)], [rounds, rounds])
        let data = try file("menu_bookmark"), renderer = try XCTUnwrap(pool.makeRenderer(data: data))
        XCTAssertEqual(frame(renderer, 4, Size(64, 64)), try frame(try local(data), 4, Size(64, 64)))
        XCTAssertEqual([backend.launches, backend.sent(fatal)], [rounds + 1, rounds])
    }

    func testTheProgramRunsLockedDownWithLimits() throws {
        let service = service(), own = try XCTUnwrap(status("self")["Seccomp_filters"].flatMap { Int($0) })
        XCTAssertNotNil(pool(service).makeRenderer(data: try file("menu_bookmark")))
        let process = try XCTUnwrap(running().first), status = try status("\(process)")
        XCTAssertEqual([status["NoNewPrivs"], status["Seccomp"]], ["1", "2"])
        XCTAssertGreaterThan(try XCTUnwrap(status["Seccomp_filters"].flatMap { Int($0) }), own)
        let limits = try String(contentsOfFile: "/proc/\(process)/limits", encoding: .utf8).split(separator: "\n").map { $0.split(separator: " ").map(String.init) }
        for limit in [["Max", "address", "space", "1073741824", "1073741824"], ["Max", "file", "size", "0", "0"], ["Max", "open", "files", "32", "32"]] {
            XCTAssertTrue(limits.contains { $0.starts(with: limit) }, limit.joined(separator: " "))
        }
    }

    private func status(_ process: String) throws -> [String: String] {
        let lines = try String(contentsOfFile: "/proc/\(process)/status", encoding: .utf8).split(separator: "\n").map { $0.split(separator: ":", maxSplits: 1) }
        return Dictionary(lines.filter { $0.count == 2 }.map { (String($0[0]), $0[1].trimmingCharacters(in: .whitespaces)) }, uniquingKeysWith: { first, _ in first })
    }

    func testAProgramOutsideTheSandboxRefusesToRunAndAMissingOneDrawsNothing() throws {
        let program = Process()
        program.executableURL = Self.programs.appendingPathComponent(IsolatedHelper.lottieRender.name)
        program.standardInput = FileHandle.nullDevice
        try program.run()
        program.waitUntilExit()
        XCTAssertEqual(program.terminationStatus, 1)
        let pool = pool(service(ProcessIsolatedBackend(directory: Self.animations))), data = try file("menu_bookmark")
        guard case .failure(.unavailable) = outcome({ pool.client.open(data, completion: $0) }) else { return XCTFail("opened without a helper") }
        XCTAssertNil(pool.makeRenderer(data: data))
    }
}
