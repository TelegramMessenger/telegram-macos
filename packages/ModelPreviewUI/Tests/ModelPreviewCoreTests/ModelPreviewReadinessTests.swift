import LoomPayloadTransport
import XCTest
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewReadinessTests: XCTestCase {
    private final class SerialService: NSObject, NSXPCListenerDelegate, ModelPreviewServiceProtocol {
        let importer = ModelPreviewImportService(timeout: 10)
        let firstGate = DispatchSemaphore(value: 0)
        let secondGate = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var connections: [NSXPCConnection] = []
        var requests = 0
        var entered: ((Int) -> Void)?
        var probing: (() -> Void)?

        var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests }

        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            lock.lock()
            connections.append(connection)
            lock.unlock()
            connection.exportedInterface = ModelPreviewServiceInterface.make()
            connection.exportedObject = self
            connection.resume()
            return true
        }

        func ping(reply: @escaping () -> Void) {
            importer.ping(reply: reply)
            lock.lock()
            let callback = probing
            lock.unlock()
            callback?()
        }

        func readPayloadPage(_ request: String, index: Int32, reply: @escaping (Int32, Data?) -> Void) { reply(index, nil) }
        func discardPayload(_ request: String) {}

        @available(macOS 10.15, *)
        func importModel(_ file: FileHandle, fileExtension: String, request: String, policy: Int32,
                         reply: @escaping (Data?, String?) -> Void) {
            lock.lock()
            requests += 1
            let index = requests
            lock.unlock()
            importer.importModel(file, fileExtension: fileExtension) { _, _ in
                self.entered?(index)
                if index == 1 { _ = self.firstGate.wait(timeout: .now() + 5) }
                if index == 2 { _ = self.secondGate.wait(timeout: .now() + 5) }
                reply(LoomPayloadPages.inline(Data([42]), request: request, kind: policy), nil)
            }
        }

        func disconnect() {
            lock.lock()
            let old = connections
            connections.removeAll()
            lock.unlock()
            old.forEach { $0.invalidate() }
        }
    }

    func testPreviousConnectionCrashCannotQuarantineAnUnstartedPreview() throws {
        try checkReconnect(crashes: true)
    }

    func testPreviousConnectionDrainAdmitsHealthyPreviewInOrder() throws {
        try checkReconnect(crashes: false)
    }

    private func checkReconnect(crashes: Bool) throws {
        guard #available(macOS 15, *) else { return }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = ["first", "abandoned", "healthy"].map { directory.appendingPathComponent($0 + ".obj") }
        for file in files { try Data(UUID().uuidString.utf8).write(to: file) }
        let service = SerialService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.firstGate.signal(); service.secondGate.signal(); service.disconnect(); listener.invalidate() }
        let remote = ModelPreviewRemote(serviceName: "serial-readiness", timeout: 2)
        remote.operationTimeout = 1
        remote.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let firstEntered = expectation(description: "first serial import entered")
        let secondEntered = expectation(description: "second serial import entered")
        service.entered = { index in
            if index == 1 { firstEntered.fulfill() }
            if index == 2 { secondEntered.fulfill() }
        }
        let firstCompleted = expectation(description: "first completed")
        remote.importModel(path: files[0].path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data([42])))
            firstCompleted.fulfill()
        }
        wait(for: [firstEntered], timeout: 2)
        let secondExpired = expectation(description: "second whole operation deadline expired")
        remote.importModel(path: files[1].path, fileExtension: "obj", deadline: .now() + 0.3) { result, finish in
            finish()
            XCTAssertEqual(result, .failure(.timeout))
            secondExpired.fulfill()
        }
        service.firstGate.signal()
        wait(for: [firstCompleted, secondEntered, secondExpired], timeout: 2)
        let probe = expectation(description: "new connection probed while old work remains")
        service.lock.lock()
        service.probing = { probe.fulfill() }
        service.lock.unlock()
        let healthyCompleted = expectation(description: "healthy request finished once")
        remote.importModel(path: files[2].path, fileExtension: "obj") { result in
            XCTAssertEqual(result, crashes ? .failure(.connection) : .success(Data([42])))
            healthyCompleted.fulfill()
        }
        wait(for: [probe], timeout: 2)
        service.lock.lock()
        service.probing = nil
        service.lock.unlock()
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertEqual(service.requestCount, 2, "readiness must wait for abandoned native work")
        if crashes { service.disconnect() }
        service.secondGate.signal()
        wait(for: [healthyCompleted], timeout: 2)
        for client in [remote, ModelPreviewRemote(serviceName: "serial-readiness", timeout: 2)] {
            client.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
            let retry = expectation(description: "healthy content remains retryable across clients")
            client.importModel(path: files[2].path, fileExtension: "obj") { result in
                XCTAssertEqual(result, .success(Data([42])))
                retry.fulfill()
            }
            wait(for: [retry], timeout: 2)
        }
    }
}
