import LoomPayloadTransport
import XCTest
@testable import ModelPreviewCore

final class ModelPreviewQueueTests: XCTestCase {
    final class SlowService: NSObject, NSXPCListenerDelegate, ModelPreviewServiceProtocol {
        let lock = NSLock()
        var imported: [String] = []
        var invalidated = 0
        var accepted = 0
        var held: [() -> Void] = []
        var paused = false
        let delay: TimeInterval
        let queue = DispatchQueue(label: "slow")
        let payload = ModelPreviewPayload(meshes: [ModelPreviewPayload.Mesh(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)], materials: [], textures: []).encoded()

        init(delay: TimeInterval) { self.delay = delay }

        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            lock.lock(); accepted += 1; lock.unlock()
            connection.invalidationHandler = { [weak self] in
                guard let self = self else { return }
                self.lock.lock(); self.invalidated += 1; self.lock.unlock()
            }
            connection.exportedInterface = ModelPreviewServiceInterface.make()
            connection.exportedObject = self
            connection.resume()
            return true
        }

        func ping(reply: @escaping () -> Void) { reply() }

        func readPayloadPage(_ request: String, index: Int32, reply: @escaping (Int32, Data?) -> Void) { reply(index, nil) }
        func discardPayload(_ request: String) {}

        @available(macOS 10.15, *)
        func importModel(_ file: FileHandle, fileExtension: String, request: String, policy: Int32,
                         reply: @escaping (Data?, String?) -> Void) {
            let data = file.readDataToEndOfFile()
            file.closeFile()
            let result = { [payload] in reply(LoomPayloadPages.inline(payload, request: request, kind: policy), nil) }
            lock.lock()
            imported.append(String(decoding: data, as: UTF8.self))
            let paused = self.paused
            if paused { held.append(result) }
            lock.unlock()
            if !paused { queue.asyncAfter(deadline: .now() + delay, execute: result) }
        }

        func resume() {
            lock.lock()
            paused = false
            let held = self.held
            self.held = []
            lock.unlock()
            held.forEach { $0() }
        }

        func snapshot() -> (imported: [String], accepted: Int, invalidated: Int) {
            lock.lock(); defer { lock.unlock() }
            return (imported, accepted, invalidated)
        }
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func file(_ index: Int) throws -> URL {
        let url = directory.appendingPathComponent("\(index).obj")
        try Data("v \(index) 0 0".utf8).write(to: url)
        return url
    }

    private func pump(_ duration: TimeInterval, until condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(duration)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func remote(_ service: SlowService, listener: NSXPCListener, timeout: TimeInterval = 30) -> ModelPreviewRemote {
        let remote = ModelPreviewRemote(serviceName: "mp-queue-test", timeout: timeout)
        remote.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        return remote
    }

    func testQueuedRequestsStartTheirTimeoutWhenTheyBecomeActive() throws {
        guard #available(macOS 15, *) else { return }
        let service = SlowService(delay: 0.5)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let remote = self.remote(service, listener: listener, timeout: 1.6)
        let lock = NSLock()
        var results: [Int: Result<Data, ModelPreviewRemoteError>] = [:]
        for index in 0 ..< 5 {
            remote.importModel(path: try file(index).path, fileExtension: "obj") { result in
                lock.lock(); results[index] = result; lock.unlock()
            }
        }
        pump(5) { lock.lock(); defer { lock.unlock() }; return results.count == 5 }
        lock.lock(); let snapshot = results; lock.unlock()
        let summary = (0 ..< 5).map { index -> String in
            switch snapshot[index] {
            case .success?: return "\(index):ok"
            case let .failure(error)?: return "\(index):\(error)"
            case nil: return "\(index):pending"
            }
        }
        XCTAssertEqual(summary, ["0:ok", "1:ok", "2:ok", "3:ok", "4:ok"])
        XCTAssertEqual(service.snapshot().imported.count, 5)
    }

    func testCancelWithdrawsWaitingRequestsAndReleasesTheirAdmission() throws {
        guard #available(macOS 15, *) else { return }
        let service = SlowService(delay: 0)
        service.paused = true
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.resume(); listener.invalidate() }
        let remote = self.remote(service, listener: listener)
        let lock = NSLock()
        var results: [Int: Result<Data, ModelPreviewRemoteError>] = [:]
        var ids: [UUID] = []
        for index in 0 ..< ModelPreviewServiceInterface.maximumRequests {
            ids.append(remote.importModel(path: try file(index).path, fileExtension: "obj") { result in
                lock.lock(); results[index] = result; lock.unlock()
            })
        }
        pump(2) { service.snapshot().imported.count == 1 }
        var rejected: Result<Data, ModelPreviewRemoteError>?
        remote.importModel(path: try file(100).path, fileExtension: "obj") { rejected = $0 }
        XCTAssertEqual(rejected, .failure(.busy))
        for id in ids.dropFirst(2) { remote.cancel(id) }
        remote.cancel(ids[0])
        pump(2) { lock.lock(); defer { lock.unlock() }; return results.count == ids.count - 2 }
        lock.lock()
        for index in 2 ..< ids.count { XCTAssertEqual(results[index], .failure(.cancelled)) }
        XCTAssertNil(results[0])
        XCTAssertNil(results[1])
        lock.unlock()
        let visible = expectation(description: "visible request admitted after withdrawal")
        remote.importModel(path: try file(200).path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(service.payload))
            visible.fulfill()
        }
        service.resume()
        wait(for: [visible], timeout: 3)
        pump(2) { lock.lock(); defer { lock.unlock() }; return results.count == ids.count }
        lock.lock()
        XCTAssertEqual(results[0], .success(service.payload))
        XCTAssertEqual(results[1], .success(service.payload))
        lock.unlock()
        XCTAssertEqual(service.snapshot().imported, ["v 0 0 0", "v 1 0 0", "v 200 0 0"])
    }

    func testIdleConnectionIsDroppedSoTheServiceCanExit() throws {
        guard #available(macOS 15, *) else { return }
        let service = SlowService(delay: 0)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let remote = self.remote(service, listener: listener)
        remote.idleTimeout = 0.2
        let first = expectation(description: "first import")
        remote.importModel(path: try file(0).path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(service.payload))
            first.fulfill()
        }
        wait(for: [first], timeout: 2)
        let second = expectation(description: "second import reuses the connection")
        remote.importModel(path: try file(1).path, fileExtension: "obj") { _ in second.fulfill() }
        wait(for: [second], timeout: 2)
        XCTAssertEqual(service.snapshot().accepted, 1)
        XCTAssertEqual(service.snapshot().invalidated, 0)
        pump(2) { service.snapshot().invalidated == 1 }
        XCTAssertEqual(service.snapshot().invalidated, 1)
        let third = expectation(description: "import after idle reconnects")
        remote.importModel(path: try file(2).path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(service.payload))
            third.fulfill()
        }
        wait(for: [third], timeout: 2)
        XCTAssertEqual(service.snapshot().accepted, 2)
    }

    func testCompletedImportCancelsProbeOperationAndRequestedDeadlineTimers() throws {
        guard #available(macOS 15, *) else { return }
        let service = SlowService(delay: 0)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { listener.invalidate() }
        let remote = self.remote(service, listener: listener)
        let done = expectation(description: "import completes")
        remote.importModel(path: try file(0).path, fileExtension: "obj", deadline: .now() + 10) { result, finish in
            defer { finish() }
            XCTAssertEqual(result, .success(service.payload))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertFalse(remote.hasPendingTimeoutTimers)
    }
}
