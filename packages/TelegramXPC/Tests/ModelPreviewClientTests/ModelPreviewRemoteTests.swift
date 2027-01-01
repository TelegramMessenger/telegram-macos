import ModelPreviewServer
import PlatformServices
#if os(Windows)
import func WinSDK.GetCurrentProcess
import func WinSDK.GetProcessHandleCount
#endif
import XCTest
@testable import ModelPreviewCore

final class ModelPreviewRemoteTests: XCTestCase {
    private typealias Outcome = Result<Data, ModelPreviewRemoteError>

    private final class Imports {
        let helpers = HeadlessIsolatedHelpers()
        private let lock = NSCondition()
        private var contents: [String] = []
        private var isPaused: Bool

        init(paused: Bool = false, _ answer: @escaping (String) -> Data?) {
            isPaused = paused
            helpers.handleChannels(ModelPreviewRequest.helper.name) { [self] in
                ModelPreviewGLTF.host { data, _, _ in
                    let content = String(decoding: data, as: UTF8.self)
                    arrive(content)
                    guard let model = answer(content) else {
                        helpers.crash(ModelPreviewRequest.helper.name)
                        throw IsolatedServiceError.crashed
                    }
                    return model
                }
            }
        }

        var started: [String] { lock.withLock { contents } }
        var launches: Int { helpers.launchCount(of: ModelPreviewRequest.helper.name) }

        private func arrive(_ content: String) {
            lock.withLock {
                contents.append(content)
                while isPaused { lock.wait() }
            }
        }

        func resume() {
            lock.withLock { isPaused = false }
            lock.broadcast()
        }

        func remote(executionTime: TimeInterval = 20, ledger: URL? = nil) -> ModelPreviewRemote {
            let service = IsolatedTransport(helper: ModelPreviewRequest.helper, backend: helpers)
            return ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: ledger), executionTime: executionTime, service: { service })
        }
    }

    private func remote(ledger: URL? = nil, _ answer: @escaping (_ kind: UInt16, _ turn: Int, _ crash: () -> Void) -> Data) -> ModelPreviewRemote {
        let helpers = HeadlessIsolatedHelpers(), name = ModelPreviewRequest.helper.name
        helpers.handleChannels(name) {
            IsolatedChannelHost(limits: ModelPreviewRequest.messages, maximumChannels: 1) { _, _, _ in
                var turn = 0
                return IsolatedChannel.Handlers(onMessage: { message in
                    message.reply?(answer(message.kind, turn) { helpers.crash(name) })
                    turn += 1
                }, onEnd: {})
            }
        }
        let service = IsolatedTransport(helper: ModelPreviewRequest.helper, backend: helpers)
        return ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: ledger), service: { service })
    }

    private final class Results {
        private let lock = NSLock()
        private var values: [String: [Outcome]] = [:]
        var count: Int { lock.withLock { values.count } }
        func add(_ name: String, _ result: Outcome) { lock.withLock { values[name, default: []].append(result) } }
        subscript(_ name: String) -> [Outcome] { lock.withLock { values[name] ?? [] } }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard #available(macOS 15, *) else { throw XCTSkip("Models need macOS 15") }
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func path(_ content: String) throws -> String {
        let url = directory.appendingPathComponent(UUID().uuidString)
        try Data(content.utf8).write(to: url)
        return url.path
    }

    private func outcome(_ remote: ModelPreviewRemote, _ content: String = "model", trust: ModelPreviewTrust = .standard, deadline: DispatchTime? = nil) throws -> Outcome? {
        let done = expectation(description: content)
        var outcome: Outcome?
        remote.importModel(path: try path(content), fileExtension: "OBJ", trust: trust, deadline: deadline) { result, release in
            outcome = result
            release()
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        return outcome
    }

    private func wait(_ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < limit { Thread.sleep(forTimeInterval: 0.005) }
        XCTAssertTrue(condition())
    }

    func testSmallAndLargeModelsArriveUnchanged() throws {
        let page = ModelPreviewPages.size
        for count in [1, page, page + 1, 5 * page + 77] {
            let payload = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31) })
            XCTAssertEqual(try outcome(Imports { _ in payload }.remote()), .success(payload))
        }
        let content = String((0 ..< 3 * page + 7).map { Character(UnicodeScalar(UInt8(97 + $0 % 23))) })
        XCTAssertEqual(try outcome(Imports { Data($0.utf8.reversed()) }.remote(), content), .success(Data(content.utf8.reversed())))
    }

    func testHostileRepliesAreInvalidPayloadsAndQuarantineTheModel() throws {
        let size = ModelPreviewPages.size, limit = ModelPreviewLimits.plugin.maxPayloadBytes, model = Data(count: 2 * size + 5)
        let pages = [0, size, 2 * size].map { ModelPreviewPages.page(model, at: $0) }
        let hostile = [
            [Data()], [pages[1]], [pages[0], pages[0]], [pages[0], pages[2]], [pages[0], pages[1], pages[1]], [pages[0].dropLast()],
            [pages[0], pages[1], pages[2] + Data([0])], [pages[0], ModelPreviewPages.page(model + Data([0]), at: size)],
            [ModelPreviewPages.page(Data(), at: 0, of: 0)], [ModelPreviewPages.page(Data(count: size), at: 0, of: limit + 1)],
            [ModelPreviewPages.page(Data(count: size), at: 0, of: Int(UInt32.max))],
        ]
        func answering(_ pages: [Data]) -> ModelPreviewRemote {
            remote { kind, turn, _ in kind == ModelPreviewRequest.upload ? Data() : pages[min(turn, pages.count) - 1] }
        }
        XCTAssertEqual(try outcome(answering(pages), trust: .plugin), .success(model))
        for (index, pages) in hostile.enumerated() {
            let remote = answering(pages)
            for error in [ModelPreviewRemoteError.invalidPayload, .quarantined] { XCTAssertEqual(try outcome(remote, trust: .plugin), .failure(error), "\(index)") }
        }
        XCTAssertEqual(try outcome(remote { _, _, _ in Data([1]) }), .failure(.invalidPayload))
    }

    func testOnlyACrashAfterTheWholeModelArrivedQuarantinesIt() throws {
        let content = String(repeating: "v", count: ModelPreviewPages.size + 1), model = Data(count: 3 * ModelPreviewPages.size)
        for (fatal, isBlamed) in [(0, false), (1, false), (2, true), (3, true)] {
            var crashes = 1
            let remote = remote { kind, turn, crash in
                if turn == fatal, crashes > 0 {
                    crashes -= 1
                    crash()
                }
                return kind == ModelPreviewRequest.upload ? Data() : ModelPreviewPages.page(model, at: (turn - 2) * ModelPreviewPages.size)
            }
            XCTAssertEqual(try outcome(remote, content), .failure(.connection), "\(fatal)")
            XCTAssertEqual(try outcome(remote, content), isBlamed ? .failure(.quarantined) : .success(model), "\(fatal)")
        }
    }

    func testCancellingAModelWhosePagesArriveKeepsIt() throws {
        let model = Data(count: 3 * ModelPreviewPages.size), reached = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0), results = Results()
        let remote = remote { kind, turn, _ in
            if turn == 2 {
                reached.signal()
                proceed.wait()
            }
            return kind == ModelPreviewRequest.upload ? Data() : ModelPreviewPages.page(model, at: (turn - 1) * ModelPreviewPages.size)
        }
        let id = remote.importModel(path: try path("model"), fileExtension: "obj") { results.add("model", $0) }
        XCTAssertEqual(reached.wait(timeout: .now() + 5), .success)
        remote.cancel(id)
        proceed.signal()
        wait { results.count == 1 }
        XCTAssertEqual(results["model"], [.success(model)])
    }

    func testCancellingAModelThatIsBeingSentEndsTheWaitAtOnce() throws {
        let content = String(repeating: "v", count: 3 * ModelPreviewPages.size), results = Results()
        let reached = DispatchSemaphore(value: 0), proceed = DispatchSemaphore(value: 0)
        var isSlow = true
        let remote = remote { kind, turn, _ in
            if isSlow, turn == 1 {
                isSlow = false
                reached.signal()
                proceed.wait()
            }
            return kind == ModelPreviewRequest.upload ? Data() : ModelPreviewPages.page(Data([42]), at: 0)
        }
        let id = remote.importModel(path: try path(content), fileExtension: "obj") { results.add("closed", $0) }
        XCTAssertEqual(reached.wait(timeout: .now() + 5), .success)
        remote.importModel(path: try path("next"), fileExtension: "obj") { results.add("next", $0) }
        let started = Date()
        remote.cancel(id)
        wait { results["closed"] == [.failure(.cancelled)] }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
        proceed.signal()
        wait { results["next"] == [.success(Data([42]))] }
        XCTAssertEqual(results["closed"], [.failure(.cancelled)])
        XCTAssertEqual(try outcome(remote, content), .success(Data([42])))
    }

    func testAReplyOverTheSharedBudgetIsBusyAndHarmless() throws {
        let remote = Imports { _ in Data([42]) }.remote()
        let tickets = try (0 ..< 2).map { _ in try XCTUnwrap(remote.admission.take()) }
        for ticket in tickets { XCTAssertTrue(ticket.reserve(ModelPreviewAdmission.maximumReplyBytesPerRequest)) }
        XCTAssertEqual(try outcome(remote), .failure(.busy))
        tickets.forEach { $0.finish() }
        XCTAssertEqual(try outcome(remote), .success(Data([42])))
    }

    func testACrashQuarantinesOnlyTheModelThatRan() throws {
        let ledger = directory.appendingPathComponent("ledger"), imports = Imports(paused: true) { $0 == "bad" ? nil : Data([42]) }
        let remote = imports.remote(ledger: ledger), results = Results()
        remote.importModel(path: try path("bad"), fileExtension: "obj") { results.add("bad", $0) }
        wait { imports.started == ["bad"] }
        remote.importModel(path: try path("good"), fileExtension: "obj") { results.add("good", $0) }
        imports.resume()
        wait { results.count == 2 }
        XCTAssertEqual(results["bad"], [.failure(.connection)])
        XCTAssertEqual(results["good"], [.success(Data([42]))])
        for client in [remote, imports.remote(ledger: ledger)] {
            XCTAssertEqual(try outcome(client, "bad"), .failure(.quarantined))
            XCTAssertEqual(try outcome(client, "good"), .success(Data([42])))
        }
    }

    func testOnlyAFullExecutionTimeQuarantinesAModel() throws {
        let imports = Imports(paused: true) { _ in Data([42]) }, remote = imports.remote(executionTime: 0.4)
        XCTAssertEqual(try outcome(remote, "short", deadline: .now() + 0.1), .failure(.timeout))
        XCTAssertEqual(try outcome(remote, "slow"), .failure(.timeout))
        imports.resume()
        XCTAssertEqual(try outcome(remote, "slow"), .failure(.quarantined))
        XCTAssertEqual(try outcome(remote, "short"), .success(Data([42])))
        XCTAssertEqual(try outcome(remote, "late", deadline: .now()), .failure(.timeout))
    }

    func testEightCrashesStopFurtherLaunches() throws {
        let imports = Imports { _ in nil }
        var services: [IsolatedService] = []
        let remote = ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: {
            services.append(IsolatedTransport(helper: ModelPreviewRequest.helper, backend: imports.helpers))
            return services[services.count - 1]
        })
        for index in 0 ..< 8 { XCTAssertEqual(try outcome(remote, "crash \(index)"), .failure(.connection)) }
        XCTAssertEqual(try outcome(remote, "next"), .failure(.busy))
        XCTAssertEqual(imports.started.count, 8)
    }

    func testAMissingHelperDoesNotQuarantineTheModel() throws {
        let helpers = HeadlessIsolatedHelpers(), service = IsolatedTransport(helper: ModelPreviewRequest.helper, backend: helpers)
        let remote = ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: { service })
        XCTAssertEqual(try outcome(remote), .failure(.connection))
        helpers.handleChannels(ModelPreviewRequest.helper.name) { ModelPreviewGLTF.host { _, _, _ in Data([42]) } }
        XCTAssertEqual(try outcome(remote), .success(Data([42])))
    }

    func testCancellingWithdrawsWaitingModelsAndKeepsTheRunningOne() throws {
        let imports = Imports(paused: true) { Data($0.utf8) }, remote = imports.remote(), results = Results()
        let names = (0 ..< ModelPreviewAdmission.maximumRequests).map(String.init)
        var ids: [UUID] = []
        for name in names { ids.append(remote.importModel(path: try path(name), fileExtension: "obj") { results.add(name, $0) }) }
        wait { imports.started == ["0"] }
        XCTAssertEqual(try outcome(remote, "refused"), .failure(.busy))
        for id in [ids[0]] + ids.dropFirst(2) { remote.cancel(id) }
        wait { results.count == names.count - 2 }
        for name in names.dropFirst(2) { XCTAssertEqual(results[name], [.failure(.cancelled)]) }
        remote.importModel(path: try path("visible"), fileExtension: "obj") { results.add("visible", $0) }
        imports.resume()
        wait { results.count == names.count + 1 }
        for name in ["0", "1", "visible"] { XCTAssertEqual(results[name], [.success(Data(name.utf8))]) }
        XCTAssertEqual(imports.started, ["0", "1", "visible"])
        XCTAssertEqual(imports.launches, 1)
    }

    func testARemoteIsBusyUntilItsModelsAreReleasedAndNamesARefusal() throws {
        let remote = Imports { $0 == "model" ? Data([1]) : Data() }.remote()
        var held: [() -> Void] = []
        for _ in 0 ..< ModelPreviewAdmission.maximumRequests {
            let done = expectation(description: "held")
            remote.importModel(path: try path("model"), fileExtension: "obj") { _, release in
                held.append(release)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(try outcome(remote), .failure(.busy))
        held.removeLast()()
        for _ in 0 ..< 2 { XCTAssertEqual(try outcome(remote, "refused"), .failure(.service(.malformedInput))) }
        XCTAssertEqual(try outcome(remote), .success(Data([1])))
    }

    private final class Previews: PlatformModelPreview {
        func makeModel(_ payload: Data) -> AnyObject? { self }
        func makeInteractiveView() -> PlatformModelPreviewView { fatalError() }
        func renderSnapshot(model: AnyObject, orbit: PlatformModelCameraState, size: CGSize, scale: CGFloat, isDark: Bool) -> PlatformModelSnapshot? { nil }
    }

    func testModelsStayFilesWhereNothingReadsOrDrawsThem() {
        let previous = Platform.current, helpers = Imports { _ in nil }.helpers
        let remote = ModelPreviewRemote(isEmbedded: nil, service: { Platform.current.isolatedService(ModelPreviewRequest.helper) })
        defer { Platform.install(previous) }
        for (platform, isAvailable) in [(Platform.headless(), false), (Platform.headless(isolatedHelpers: helpers), false), (Platform.headless(modelPreview: Previews()), false),
                                        (Platform.headless(isolatedHelpers: helpers, modelPreview: Previews()), true)] {
            Platform.install(platform)
            XCTAssertEqual(remote.isAvailable, isAvailable)
        }
    }

    func testModelLinkReachesTheHelperWithItsContentsIntact() throws {
        let link = directory.appendingPathComponent("model.obj")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: path("model"))
        let remote = Imports { Data($0.utf8) }.remote()
        let done = expectation(description: "import linked model")
        remote.importModel(path: link.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data("model".utf8)))
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testRefusedInputNeverReachesTheHelper() throws {
        let imports = Imports { _ in Data([42]) }, remote = imports.remote()
        let good = try path("model"), large = directory.appendingPathComponent("large")
        try Data(count: Int(ModelPreviewLimits.plugin.maxFileSize) + 1).write(to: large)
        for (path, format, trust) in [(directory.path, "obj", ModelPreviewTrust.standard), ("/dev/null", "obj", .standard), (try self.path(""), "obj", .standard), (good, "exe", .standard),
                                      (good, String(repeating: "obj", count: 9), .standard), (good, "stl", .plugin), (large.path, "obj", .plugin),
                                      (good + "missing", "obj", .plugin), (good + "\0other", "obj", .standard)] {
            let done = expectation(description: path)
            remote.importModel(path: path, fileExtension: format, trust: trust) { result, release in
                XCTAssertEqual(result, .failure(.unreadable))
                release()
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(imports.launches, 0)
    }

    private func openFiles() throws -> Int {
        #if os(Windows)
        var count: UInt32 = 0
        XCTAssertTrue(GetProcessHandleCount(GetCurrentProcess(), &count))
        return Int(count)
        #else
        return try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        #endif
    }

    func testOpenFilesAreBoundedWhileAModelIsConsumed() throws {
        let remote = Imports { _ in Data([42]) }.remote(), path = try path("model")
        let entered = DispatchSemaphore(value: 0), unblock = DispatchSemaphore(value: 0)
        remote.importModel(path: path, fileExtension: "obj") { _ in
            entered.signal()
            unblock.wait()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let before = try openFiles()
        for _ in 0 ..< 200 { remote.importModel(path: path, fileExtension: "obj") { _ in } }
        let after = try openFiles()
        unblock.signal()
        XCTAssertLessThanOrEqual(after - before, ModelPreviewAdmission.maximumRequests)
    }
}
