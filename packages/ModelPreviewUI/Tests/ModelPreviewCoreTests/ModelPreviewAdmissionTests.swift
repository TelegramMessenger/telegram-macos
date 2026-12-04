import LoomPayloadTransport
import XCTest
import Darwin
@testable import ModelPreviewCore
@testable import ModelPreviewImport

final class ModelPreviewAdmissionTests: XCTestCase {
    func testEightFailedConnectionsStopRestartsUntilTheWindowExpires() {
        var policy = ModelPreviewFailurePolicy(file: nil)
        for _ in 0 ..< 8 {
            XCTAssertTrue(policy.allowsConnection(now: 100))
            policy.recordFailure(now: 100)
        }
        XCTAssertFalse(policy.allowsConnection(now: 100))
        XCTAssertTrue(policy.allowsConnection(now: 161))
    }

    func testServiceCapsConnectionFileDescriptors() {
        let service = ModelPreviewImportService()
        let listener = NSXPCListener.anonymous()
        listener.resume()
        defer { listener.invalidate() }
        var connections: [NSXPCConnection] = []
        var accepted = 0
        for _ in 0 ..< 32 {
            let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            connections.append(connection)
            if service.listener(listener, shouldAcceptNewConnection: connection) { accepted += 1 }
        }
        connections.forEach { $0.invalidate() }
        XCTAssertEqual(accepted, 16)
    }

    func testServiceOverloadRemainsRetryable() throws {
        let ticket = try XCTUnwrap(ModelPreviewAdmission().take())
        XCTAssertEqual(ticket.reply(nil, error: "busy"), .failure(.busy))
        ticket.finish()
    }

    func testPluginImportUsesItsOwnXPCMethodAndRejectsOversizedReplies() throws {
        guard #available(macOS 15, *) else { return }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data(url.lastPathComponent.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let service = ControlledService()
        service.pluginReply = Data(count: ModelPreviewLimits.plugin.maxPayloadBytes + 1)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.close(); listener.invalidate() }
        let remote = ModelPreviewRemote(serviceName: "plugin-model-limit")
        remote.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let completed = expectation(description: "plugin reply rejected")
        remote.importPluginModel(path: url.path, fileExtension: "obj", deadline: .now() + 3) { result, finish in
            XCTAssertEqual(result, .failure(.invalidPayload))
            finish()
            completed.fulfill()
        }
        wait(for: [completed], timeout: 4)
    }

    func testAdmissionBoundsReplyBytesAndIgnoresDuplicateAndLateReplies() throws {
        let admission = ModelPreviewAdmission(maximumRequests: 2, maximumReplyBytes: 64)
        let first = try XCTUnwrap(admission.take())
        let second = try XCTUnwrap(admission.take())
        XCTAssertNil(admission.take())
        if case .success? = first.reply(Data(count: 48), error: nil) {} else { XCTFail("first reply") }
        XCTAssertNil(first.reply(Data(count: 1), error: nil))
        XCTAssertEqual(second.reply(Data(count: 32), error: nil), .failure(.busy))
        first.finish()
        first.finish()
        let third = try XCTUnwrap(admission.take())
        XCTAssertEqual(third.reply(nil, error: String(repeating: "x", count: 4097)), .failure(.invalidPayload))
        second.finish()
        XCTAssertNil(second.reply(Data(), error: nil))
        third.finish()
    }

    func testOnlyReadOnlyRegularDescriptorsAreAccepted() throws {
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data("model".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let readOnly = try FileHandle(forReadingFrom: url)
        let writable = try FileHandle(forUpdating: url)
        defer { readOnly.closeFile(); writable.closeFile() }
        XCTAssertTrue(ModelPreviewFileDescriptor.acceptable(readOnly.fileDescriptor, maximumSize: 64))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(readOnly.fileDescriptor, maximumSize: 2))
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(writable.fileDescriptor, maximumSize: 64))
        var descriptors: [Int32] = [0, 0]
        XCTAssertEqual(pipe(&descriptors), 0)
        defer { close(descriptors[0]); close(descriptors[1]) }
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(descriptors[0], maximumSize: 64))
        let directory = open(NSTemporaryDirectory(), O_RDONLY)
        defer { close(directory) }
        XCTAssertFalse(ModelPreviewFileDescriptor.acceptable(directory, maximumSize: 64))
    }

    func testQuarantinePersistsContentAndRejectsAnOversizedLedger() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input")
        let ledger = directory.appendingPathComponent("quarantine")
        try Data("model".utf8).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        var policy = ModelPreviewFailurePolicy(file: ledger)
        XCTAssertFalse(policy.contains(handle.fileDescriptor, format: "obj"))
        policy.record(handle.fileDescriptor, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger).contains(handle.fileDescriptor, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle.fileDescriptor, format: "stl"))
        try Data(count: 65537).write(to: ledger)
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger).contains(handle.fileDescriptor, format: "obj"))
    }

    func testQuarantineResetsWhenTheBuildChanges() throws {
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("input")
        let ledger = directory.appendingPathComponent("quarantine")
        try Data("model".utf8).write(to: input)
        let handle = try FileHandle(forReadingFrom: input)
        defer { handle.closeFile() }
        var policy = ModelPreviewFailurePolicy(file: ledger, build: "283550")
        policy.record(handle.fileDescriptor, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283550").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertFalse(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.path))
        var again = ModelPreviewFailurePolicy(file: ledger, build: "283551")
        again.record(handle.fileDescriptor, format: "obj")
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "283551").contains(handle.fileDescriptor, format: "obj"))
        XCTAssertTrue(ModelPreviewFailurePolicy(file: ledger, build: "").contains(handle.fileDescriptor, format: "obj"))
    }

    func testLaunchFailureDoesNotQuarantineIdenticalContentAtANewPath() throws {
        guard #available(macOS 15, *) else { return }
        let first = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        let second = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        let content = Data(UUID().uuidString.utf8)
        try content.write(to: first)
        try content.write(to: second)
        defer { try? FileManager.default.removeItem(at: first); try? FileManager.default.removeItem(at: second) }
        let remote = ModelPreviewRemote(serviceName: "org.telegram.missing-model-preview-test", timeout: 1)
        let failed = expectation(description: "connection failed")
        remote.importModel(path: first.path, fileExtension: "obj") { _ in failed.fulfill() }
        wait(for: [failed], timeout: 3)
        let quarantined = expectation(description: "content quarantined")
        remote.importModel(path: second.path, fileExtension: "obj") { result in
            if case let .failure(error) = result { XCTAssertNotEqual(error, .quarantined) } else { XCTFail("unexpected success") }
            quarantined.fulfill()
        }
        wait(for: [quarantined], timeout: 3)
    }

    private final class ControlledService: NSObject, NSXPCListenerDelegate, ModelPreviewServiceProtocol {
        let lock = NSLock()
        var connections: [NSXPCConnection] = []
        var crash: (() -> Void)?
        var entered: (() -> Void)?
        var shouldCrash = true
        var pingEnabled = true
        var importDelays: [TimeInterval] = []
        var pluginReply: Data?
        func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
            lock.lock()
            connections.append(connection)
            lock.unlock()
            connection.exportedInterface = ModelPreviewServiceInterface.make()
            connection.exportedObject = self
            connection.resume()
            return true
        }
        @objc func ping(reply: @escaping () -> Void) { if pingEnabled { reply() } }
        func readPayloadPage(_ request: String, index: Int32, reply: @escaping (Int32, Data?) -> Void) { reply(index, nil) }
        func discardPayload(_ request: String) {}

        @available(macOS 10.15, *)
        func importModel(_ file: FileHandle, fileExtension: String, request: String, policy: Int32,
                         reply: @escaping (Data?, String?) -> Void) {
            if policy == ModelPreviewServiceInterface.Policy.plugin.rawValue {
                file.closeFile()
                reply(pluginReply.map { LoomPayloadPages.inline($0, request: request, kind: policy) ?? $0 }, nil)
                return
            }
            let current = NSXPCConnection.current()
            file.closeFile()
            lock.lock()
            let fail = shouldCrash
            if fail {
                crash = { current?.invalidate() }
                shouldCrash = false
            }
            let delay = importDelays.isEmpty ? 0 : importDelays.removeFirst()
            lock.unlock()
            if fail {
                entered?()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) { reply(LoomPayloadPages.inline(Data([42]), request: request, kind: policy), nil) }
            }
        }
        func failActive() {
            lock.lock()
            let block = crash
            lock.unlock()
            block?()
        }
        func close() { connections.forEach { $0.invalidate() } }
    }

    func testCrashQuarantinesOnlyTheActiveModelAndLeavesQueuedContentRetryable() throws {
        try checkActiveFailure(timesOut: false)
    }

    func testTimeoutQuarantinesOnlyTheActiveModelAndLeavesQueuedContentRetryable() throws {
        try checkActiveFailure(timesOut: true)
    }

    func testQueuedThenActiveDeadlineDoesNotQuarantineHealthyContentAfterReconnect() throws {
        guard #available(macOS 15, *) else { return }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("first.obj")
        let second = directory.appendingPathComponent("second.obj")
        try Data(UUID().uuidString.utf8).write(to: first)
        try Data(UUID().uuidString.utf8).write(to: second)
        let service = ControlledService()
        service.shouldCrash = false
        service.importDelays = [0.38, 0.32]
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.close(); listener.invalidate() }
        let remote = ModelPreviewRemote(serviceName: "queued", timeout: 0.6)
        remote.operationTimeout = 0.4
        remote.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let completed = expectation(description: "first completed")
        remote.importModel(path: first.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data([42])))
            completed.fulfill()
        }
        let expired = expectation(description: "queued then active expired")
        remote.importModel(path: second.path, fileExtension: "obj", deadline: .now() + 0.6) { result, finish in
            defer { finish() }
            XCTAssertEqual(result, .failure(.timeout))
            expired.fulfill()
        }
        wait(for: [completed, expired], timeout: 2)
        let retry = expectation(description: "healthy content remains retryable on original client")
        remote.importModel(path: second.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data([42])))
            retry.fulfill()
        }
        wait(for: [retry], timeout: 2)
        let reopened = ModelPreviewRemote(serviceName: "queued")
        reopened.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let retried = expectation(description: "healthy content survives persisted quarantine")
        reopened.importModel(path: second.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data([42])))
            retried.fulfill()
        }
        wait(for: [retried], timeout: 2)
    }

    private func checkActiveFailure(timesOut: Bool) throws {
        guard #available(macOS 15, *) else { return }
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = directory.appendingPathComponent("crashes.obj")
        let second = directory.appendingPathComponent("valid.obj")
        try Data(UUID().uuidString.utf8).write(to: first)
        try Data(UUID().uuidString.utf8).write(to: second)
        let service = ControlledService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.close(); listener.invalidate() }
        let remote = ModelPreviewRemote(serviceName: "controlled", timeout: timesOut ? 0.1 : 2)
        remote.operationTimeout = 0.05
        remote.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        let entered = expectation(description: "active import")
        service.entered = { entered.fulfill() }
        let crashed = expectation(description: "active failed")
        remote.importModel(path: first.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .failure(timesOut ? .timeout : .connection))
            crashed.fulfill()
        }
        wait(for: [entered], timeout: 2)
        let collateral = expectation(description: "queued completed")
        remote.importModel(path: second.path, fileExtension: "obj") { _ in collateral.fulfill() }
        if !timesOut { service.failActive() }
        wait(for: [crashed, collateral], timeout: 3)
        let retry = expectation(description: "valid content retry")
        remote.importModel(path: second.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .success(Data([42])))
            retry.fulfill()
        }
        let poison = expectation(description: "crashed content quarantine")
        remote.importModel(path: first.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .failure(.quarantined))
            poison.fulfill()
        }
        wait(for: [retry, poison], timeout: 3)
    }

    func testUnresponsiveLaunchesExhaustRestartsWithoutQuarantiningContent() throws {
        guard #available(macOS 15, *) else { return }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data(UUID().uuidString.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let service = ControlledService()
        service.pingEnabled = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.close(); listener.invalidate() }
        let remote = ModelPreviewRemote(serviceName: "unresponsive", timeout: 0.03)
        remote.makeConnection = { _ in NSXPCConnection(listenerEndpoint: listener.endpoint) }
        for _ in 0 ..< 8 {
            let failed = expectation(description: "launch timed out")
            remote.importModel(path: url.path, fileExtension: "obj") { result in
                XCTAssertEqual(result, .failure(.timeout))
                failed.fulfill()
            }
            wait(for: [failed], timeout: 1)
        }
        let exhausted = expectation(description: "restart budget exhausted")
        remote.importModel(path: url.path, fileExtension: "obj") { result in
            XCTAssertEqual(result, .failure(.busy))
            exhausted.fulfill()
        }
        wait(for: [exhausted], timeout: 1)
        service.lock.lock()
        XCTAssertEqual(service.connections.count, 8)
        service.lock.unlock()
    }

    func testOutstandingFileHandlesAreBoundedBeforeEnqueue() throws {
        guard #available(macOS 15, *) else { return }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try Data("v 0 0 0".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let remote = ModelPreviewRemote(serviceName: "org.telegram.missing-model-preview-test", timeout: 1)
        let entered = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        remote.importModel(path: url.path, fileExtension: "obj") { _ in entered.signal(); unblock.wait() }
        XCTAssertEqual(entered.wait(timeout: .now() + 5), .success)
        let before = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        for _ in 0 ..< 200 {
            remote.importModel(path: url.path, fileExtension: "obj") { _ in }
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
        unblock.signal()
        XCTAssertLessThanOrEqual(after - before, 8)
    }
}
