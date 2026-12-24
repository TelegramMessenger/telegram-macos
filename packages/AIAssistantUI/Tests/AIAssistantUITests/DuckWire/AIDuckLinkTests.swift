import Foundation
import XCTest
@testable import AIAssistantUI

private func boundSocket(_ path: String) -> Int32 {
    #if os(Linux)
    let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
    #else
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    #endif
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    memcpy(&address.sun_path, Array(path.utf8) + [0], path.utf8.count + 1)
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    return bound == 0 ? fd : -1
}

final class AIDuckLinkTests: XCTestCase {
    private let hello = DuckWire.Hello(width: 4, height: 2, slots: 2)

    private func welcome(_ change: (inout DuckWire.Welcome) -> Void = { _ in }) -> DuckWire.Welcome {
        var welcome = DuckWire.Welcome(status: .ok, slots: 2, width: 4, height: 2, slotBytes: 32)
        change(&welcome)
        return welcome
    }

    private func file(_ bytes: [UInt8]) -> Int32 {
        var template = Array("/tmp/dkl-XXXXXX".utf8CString)
        let file = mkstemp(&template)
        unlink(String(cString: template))
        XCTAssertEqual(write(file, bytes, bytes.count), bytes.count)
        return file
    }

    private func establish(_ answer: Data, descriptors: Int = 1, trusted: Bool = true, shared: Bool = true) -> Result<AIDuckLink, AIDuckLink.Failure> {
        let path = "/tmp/dkl-\(UUID().uuidString.prefix(8)).sock"
        let listener = boundSocket(path)
        XCTAssertGreaterThanOrEqual(listener, 0)
        XCTAssertEqual(listen(listener, 1), 0)
        XCTAssertTrue(AIDuckLink.isServed(path))
        let memory = file((0 ..< 64).map { UInt8($0) })
        let served = expectation(description: "served")
        Thread.detachNewThread {
            let client = accept(listener, nil, nil)
            var framer = DuckWire.Framer()
            var passed: [Int32] = []
            var greeting = framer.next()
            while greeting == nil, DuckWire.receive(client, into: &framer, descriptors: &passed) > 0 {
                greeting = framer.next()
            }
            if greeting != nil, descriptors == 0 {
                _ = DuckWire.send(client, answer)
            } else if greeting != nil {
                _ = AIDuckWireTests.sendDescriptors(client, answer, Array(repeating: memory, count: descriptors))
            }
            close(client)
            served.fulfill()
        }
        let result = AIDuckLink.establish(path: path, hello: hello, isTrusted: { _ in trusted }, isSharedMemory: { _, bytes in shared && bytes == 64 })
        wait(for: [served], timeout: 5)
        close(listener)
        close(memory)
        unlink(path)
        return result
    }

    private func failure(_ result: Result<AIDuckLink, AIDuckLink.Failure>) -> AIDuckLink.Failure? {
        switch result {
        case let .success(link):
            AIDuckLink.discard(link.fd)
            return nil
        case let .failure(reason):
            return reason
        }
    }

    func testTheSharedFrameIsMappedAfterAValidWelcome() throws {
        let link = try establish(DuckWire.encode(.welcome(welcome()))).get()
        defer { AIDuckLink.discard(link.fd) }
        XCTAssertEqual(link.welcome, welcome())
        XCTAssertEqual([UInt8](Data(referencing: link.memory)), (0 ..< 64).map { UInt8($0) })
    }

    func testEveryBadAnswerNamesItsReason() {
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome())), trusted: false)), .untrusted)
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome())), shared: false)), .memory)
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome())), descriptors: 0)), .handshake)
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome())), descriptors: 2)), .handshake)
        XCTAssertEqual(failure(establish(DuckWire.encode(.hello(hello)), descriptors: 0)), .handshake)
        XCTAssertEqual(failure(establish(Data([0, 0, 0, 0]), descriptors: 0)), .handshake)
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome { $0.slotBytes = 31 })))), .handshake)
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome { $0.width = 2 })))), .handshake)
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(welcome { $0.status = .unavailable })), descriptors: 0)), .refused(.unavailable))
        XCTAssertEqual(failure(establish(DuckWire.encode(.welcome(DuckWire.Welcome(version: 6, oldest: 5, status: .unsupportedVersion))), descriptors: 0)), .version(5, 6))
    }

    func testPathsWithoutASocketAreNotUsed() {
        XCTAssertFalse(AIDuckLink.canAddress(""))
        XCTAssertFalse(AIDuckLink.canAddress("/tmp/" + String(repeating: "d", count: 120)))
        XCTAssertTrue(AIDuckLink.canAddress("/tmp/duck.sock"))
        XCTAssertFalse(AIDuckLink.isServed("/tmp"))
        XCTAssertFalse(AIDuckLink.isServed("/tmp/dkl-missing.sock"))
        XCTAssertEqual(failure(AIDuckLink.establish(path: "/tmp/dkl-missing.sock", hello: hello, isTrusted: { _ in true }, isSharedMemory: { _, _ in true })), .socket)
    }

    func testARegularFileIsNotSharedMemory() {
        let regular = file([UInt8](repeating: 0, count: 64))
        XCTAssertFalse(AIDuckLink.isSharedMemory(regular, 64))
        AIDuckLink.discard(regular)
    }
}
