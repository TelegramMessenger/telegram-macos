import IOSurface
import IsolatedXPC
import PlatformServices
import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewRemoteTests: XCTestCase {
    private typealias Outcome = Result<Data, ModelPreviewRemoteError>

    private final class Imports {
        let helpers = HeadlessIsolatedHelpers()
        private let lock = NSLock()
        private var contents: [String] = []
        private var held: [() -> Void] = []
        private var isPaused: Bool

        init(paused: Bool = false, _ answer: @escaping (String) -> HeadlessIsolatedHelpers.Answer) {
            isPaused = paused
            helpers.handle(IsolatedHelper.modelPreview.name) { [self] request, reply in
                let content = String(decoding: request.attachments.files[0].readDataToEndOfFile(), as: UTF8.self)
                arrive(content) { reply(answer(content)) }
            }
        }

        var started: [String] { lock.withLock { contents } }
        var launches: Int { helpers.launchCount(of: IsolatedHelper.modelPreview.name) }

        private func arrive(_ content: String, _ reply: @escaping () -> Void) {
            let isPaused = lock.withLock { () -> Bool in
                contents.append(content)
                if self.isPaused { held.append(reply) }
                return self.isPaused
            }
            if !isPaused { reply() }
        }

        func resume() {
            let replies = lock.withLock { () -> [() -> Void] in
                defer { held = [] }
                isPaused = false
                return held
            }
            replies.forEach { $0() }
        }

        func remote(executionTime: TimeInterval = 20, ledger: URL? = nil) -> ModelPreviewRemote {
            let service = IsolatedTransport(helper: .modelPreview(executionTime: executionTime), backend: helpers)
            return ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: ledger), service: { service })
        }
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

    private func surface(_ bytes: Int) -> IOSurface {
        IOSurface(properties: [.width: 4096, .height: (bytes - 1) / 16384 + 1, .bytesPerElement: 4, .bytesPerRow: 16384, .pixelFormat: 0x42475241])!
    }

    private func claim(_ count: Int, _ attachments: IsolatedAttachments) -> IsolatedMessage {
        var header = IsolatedWriter()
        header.put(UInt32(count))
        return IsolatedMessage(header.data, attachments: attachments)
    }

    func testSmallAndLargePayloadsArriveUnchanged() throws {
        let inlineLimit = IsolatedMessage.maximumInlineBytes
        for count in [1, inlineLimit, inlineLimit + 1, 1 << 20, (1 << 20) + 1, (5 << 20) + 77] {
            let payload = Data((0 ..< count).map { UInt8(truncatingIfNeeded: $0 &* 31) }), message = try XCTUnwrap(IsolatedMessage(bulk: payload))
            XCTAssertEqual(message.attachments.surfaces.count, count > inlineLimit ? 1 : 0)
            XCTAssertEqual(try outcome(Imports { _ in .message(message) }.remote()), .success(payload))
        }
    }

    func testHostileRepliesAreInvalidPayloads() throws {
        let large = 2 << 20, pluginLimit = ModelPreviewLimits.plugin.maxPayloadBytes
        let hostile = [
            IsolatedMessage(Data()),
            claim(large, IsolatedAttachments(ioSurfaces: [surface(1 << 20)])),
            claim(8, IsolatedAttachments(ioSurfaces: [surface(1 << 20)])),
            claim(Int(UInt32.max), IsolatedAttachments(ioSurfaces: [surface(large)])),
            claim(large, IsolatedAttachments(ioSurfaces: [surface(large), surface(large)])),
            claim(large, IsolatedAttachments(files: [.nullDevice])),
            claim(large, IsolatedAttachments(surfaces: [NSObject()])),
            IsolatedMessage(Data(count: 3), attachments: IsolatedAttachments(ioSurfaces: [surface(large)])),
            claim(pluginLimit + 1, IsolatedAttachments(ioSurfaces: [surface(pluginLimit + 1)])),
        ]
        for (index, message) in hostile.enumerated() {
            XCTAssertEqual(try outcome(Imports { _ in .uncheckedMessage(message) }.remote(), trust: .plugin), .failure(.invalidPayload), "\(index)")
        }
        XCTAssertEqual(try outcome(Imports { _ in .uncheckedMessage(IsolatedMessage(Data(count: (1 << 20) + 1))) }.remote()), .failure(.invalidPayload))
        XCTAssertEqual(try outcome(Imports { _ in .uncheckedMessage(hostile[8]) }.remote())?.map(\.count), .success(pluginLimit + 1))
    }

    func testACrashQuarantinesOnlyTheModelThatRan() throws {
        let ledger = directory.appendingPathComponent("ledger"), imports = Imports(paused: true) { $0 == "bad" ? .crash : .reply(Data([42])) }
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
        let imports = Imports(paused: true) { _ in .reply(Data([42])) }, remote = imports.remote(executionTime: 0.4)
        XCTAssertEqual(try outcome(remote, "short", deadline: .now() + 0.1), .failure(.timeout))
        XCTAssertEqual(try outcome(remote, "slow"), .failure(.timeout))
        imports.resume()
        XCTAssertEqual(try outcome(remote, "slow"), .failure(.quarantined))
        XCTAssertEqual(try outcome(remote, "short"), .success(Data([42])))
        XCTAssertEqual(try outcome(remote, "late", deadline: .now()), .failure(.timeout))
    }

    func testEightCrashesStopFurtherLaunches() throws {
        let imports = Imports { _ in .crash }
        var services: [IsolatedService] = []
        let remote = ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: {
            services.append(IsolatedTransport(helper: .modelPreview, backend: imports.helpers))
            return services[services.count - 1]
        })
        for index in 0 ..< 8 { XCTAssertEqual(try outcome(remote, "crash \(index)"), .failure(.connection)) }
        XCTAssertEqual(try outcome(remote, "next"), .failure(.busy))
        XCTAssertEqual(imports.started.count, 8)
    }

    func testAMissingHelperDoesNotQuarantineTheModel() throws {
        let helpers = HeadlessIsolatedHelpers(), service = IsolatedTransport(helper: .modelPreview, backend: helpers)
        let remote = ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: { service })
        XCTAssertEqual(try outcome(remote), .failure(.connection))
        helpers.handle(IsolatedHelper.modelPreview.name) { _, reply in reply(.reply(Data([42]))) }
        XCTAssertEqual(try outcome(remote), .success(Data([42])))
    }

    func testCancellingWithdrawsWaitingModelsAndKeepsTheRunningOne() throws {
        let imports = Imports(paused: true) { .reply(Data($0.utf8)) }, remote = imports.remote(), results = Results()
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

    func testModelLinkReachesTheHelperWithItsContentsIntact() throws {
        let link = directory.appendingPathComponent("model.obj")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: path("model"))
        let remote = Imports { .reply(Data($0.utf8)) }.remote()
        let done = expectation(description: "import linked model")
        remote.importModel(path: link.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data("model".utf8)))
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
    }

    func testRefusedInputNeverReachesTheHelper() throws {
        let imports = Imports { _ in .reply(Data([42])) }, remote = imports.remote()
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
        let writable = try FileHandle(forUpdating: URL(fileURLWithPath: good))
        XCTAssertNil(ModelPreviewTrust.standard.format(of: IsolatedMessage(Data("obj".utf8), attachments: IsolatedAttachments(files: [writable]))))
        XCTAssertEqual(imports.launches, 0)
    }

    func testOpenFilesAreBoundedWhileAModelIsConsumed() throws {
        let remote = Imports { _ in .reply(Data([42])) }.remote(), path = try path("model")
        let entered = DispatchSemaphore(value: 0), unblock = DispatchSemaphore(value: 0)
        remote.importModel(path: path, fileExtension: "obj") { _ in
            entered.signal()
            unblock.wait()
        }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let before = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        for _ in 0 ..< 200 { remote.importModel(path: path, fileExtension: "obj") { _ in } }
        let after = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        unblock.signal()
        XCTAssertLessThanOrEqual(after - before, ModelPreviewAdmission.maximumRequests)
    }

    func testTheHelperImportsAModelAndNamesWhatItRefuses() throws {
        let service = HeadlessIsolatedHelpers.service(.modelPreview, messageWork: ModelPreviewImportService.answer)
        let remote = ModelPreviewRemote(failurePolicy: ModelPreviewFailurePolicy(file: nil), service: { service })
        let triangle = "v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n"
        for trust in ModelPreviewTrust.allCases {
            let data = try XCTUnwrap(outcome(remote, triangle, trust: trust)).get()
            XCTAssertEqual(try ModelPreviewPayload.decode(data, limits: trust.limits).meshes.count, 1)
        }
        guard case .failure(.service)? = try outcome(remote, "not a model") else { return XCTFail() }
    }
}
