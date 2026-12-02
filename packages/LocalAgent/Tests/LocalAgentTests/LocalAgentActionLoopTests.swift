import XCTest
import Foundation
import SwiftSignalKit
@testable import LocalAgent

private final class ClosingServer {
    let path: String
    private let fd: Int32
    private let done = DispatchSemaphore(value: 0)
    private let stopped = Atomic<Bool>(value: false)

    init(path: String) {
        self.path = path
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 8), 0)
        let fd = self.fd
        let done = self.done
        let stopped = self.stopped
        Thread.detachNewThread {
            while !stopped.with({ $0 }) {
                var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                if poll(&descriptor, 1, 20) > 0 {
                    let client = accept(fd, nil, nil)
                    if client >= 0 {
                        close(client)
                    }
                }
            }
            done.signal()
        }
    }

    func stop() {
        unlink(path)
        _ = stopped.swap(true)
        _ = done.wait(timeout: .now() + 5)
        close(fd)
    }
}

private func eventually(_ timeout: TimeInterval = 10, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() {
            return true
        }
        usleep(10_000)
    }
    return condition()
}

final class LocalAgentActionLoopTests: LocalAgentTestCase {
    func testTheActionLoopRunsOnlyWhileTheDictatorSocketExists() throws {
        let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("la-loop-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(atPath: directory)
        }
        let path = (directory as NSString).appendingPathComponent("agent.sock")
        let service = LocalAgentActionService()
        service.client = LocalAgentClient(socketPath: path, requirement: nil)
        service.start(environment: FakeEnvironment(), account: "100", permissions: { LocalAgentPermissions() })
        defer {
            service.stop()
        }
        XCTAssertEqual(service.watchedSocketPath, path)
        usleep(300_000)
        XCTAssertFalse(service.isLoopRunning, "no Dictator socket, no action thread")

        let server = ClosingServer(path: path)
        XCTAssertTrue(eventually { service.isLoopRunning }, "the loop starts when the socket appears")
        server.stop()
        XCTAssertTrue(eventually { !service.isLoopRunning }, "the loop ends when the socket goes away")

        let again = ClosingServer(path: path)
        XCTAssertTrue(eventually { service.isLoopRunning }, "a restarted Dictator is picked up again")
        service.stop()
        XCTAssertNil(service.watchedSocketPath)
        XCTAssertTrue(eventually { !service.isLoopRunning }, "stop() ends the loop")
        again.stop()
    }

    func testStartingWithTheSocketPresentRunsTheLoopAtOnce() throws {
        let directory = (NSTemporaryDirectory() as NSString).appendingPathComponent("la-loop-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(atPath: directory)
        }
        let path = (directory as NSString).appendingPathComponent("agent.sock")
        let server = ClosingServer(path: path)
        defer {
            server.stop()
        }
        let service = LocalAgentActionService()
        service.client = LocalAgentClient(socketPath: path, requirement: nil)
        service.start(environment: FakeEnvironment(), account: "100", permissions: { LocalAgentPermissions() })
        XCTAssertTrue(service.isLoopRunning)
        service.stop()
        XCTAssertTrue(eventually { !service.isLoopRunning })
    }

    func testModelInfoIsFetchedWhenTheStatusChangesAndRarelyOtherwise() {
        let status = LocalAgentStatus(phase: .ready, ready: true, paired: true, hasKey: true, provider: "openai", model: "a")
        var changed = status
        changed.model = "b"
        let interval = AIAssistantService.modelInfoInterval
        XCTAssertTrue(AIAssistantService.shouldFetchModelInfo(status: status, previous: nil, forced: false, fetchedAt: 0, now: 10))
        XCTAssertFalse(AIAssistantService.shouldFetchModelInfo(status: status, previous: status, forced: false, fetchedAt: 10, now: 12))
        XCTAssertFalse(AIAssistantService.shouldFetchModelInfo(status: status, previous: status, forced: false, fetchedAt: 10, now: 10 + interval - 1))
        XCTAssertTrue(AIAssistantService.shouldFetchModelInfo(status: status, previous: status, forced: false, fetchedAt: 10, now: 10 + interval))
        XCTAssertTrue(AIAssistantService.shouldFetchModelInfo(status: status, previous: status, forced: true, fetchedAt: 10, now: 12))
        XCTAssertTrue(AIAssistantService.shouldFetchModelInfo(status: changed, previous: status, forced: false, fetchedAt: 10, now: 12))
        XCTAssertTrue(AIAssistantService.shouldFetchModelInfo(status: status, previous: status, forced: false, fetchedAt: 10, now: 5))
    }
}
