import XCTest
import Foundation
import Security
@testable import LocalAgent

private func listeningSocket(at path: String) -> Int32 {
    unlink(path)
    let server = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
    }
    let bound = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    XCTAssertEqual(bound, 0)
    XCTAssertEqual(Darwin.listen(server, 16), 0)
    return server
}

private func connectedSocket(to path: String) -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
    }
    let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
    XCTAssertEqual(connected, 0)
    return fd
}

private func ownDesignatedRequirement() -> String? {
    var code: SecCode?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
        return nil
    }
    var staticCode: SecStaticCode?
    guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
        return nil
    }
    var requirement: SecRequirement?
    guard SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess, let requirement else {
        return nil
    }
    var text: CFString?
    guard SecRequirementCopyString(requirement, [], &text) == errSecSuccess, let text else {
        return nil
    }
    return text as String
}

private func token(pid: UInt32, pidVersion: UInt32) -> audit_token_t {
    var token = audit_token_t()
    token.val.5 = pid
    token.val.7 = pidVersion
    return token
}

private final class Clock {
    var now: TimeInterval = 1000
}

final class LocalAgentPeerTrustTests: LocalAgentTestCase {
    private let requirement = "identifier \"org.telegram.agent-harness\" and anchor apple generic"

    func testAPassedPeerIsCheckedOncePerProcessInstance() {
        var calls = 0
        let trust = LocalAgentPeerTrust(check: { _, _ in
            calls += 1
            return true
        })
        for _ in 0 ..< 100 {
            XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        }
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(trust.validityChecks, 1)
    }

    func testAFailedPeerIsCheckedEveryTimeAndNeverTrusted() {
        var calls = 0
        let trust = LocalAgentPeerTrust(check: { _, _ in
            calls += 1
            return false
        })
        for _ in 0 ..< 50 {
            XCTAssertFalse(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        }
        XCTAssertEqual(calls, 50)
    }

    func testAFailureDropsAnEarlierPass() {
        var verdict = true
        var calls = 0
        let clock = Clock()
        let trust = LocalAgentPeerTrust(now: { clock.now }, check: { _, _ in
            calls += 1
            return verdict
        })
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        verdict = false
        clock.now += LocalAgentPeerTrust.lifetime
        XCTAssertFalse(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        verdict = true
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        verdict = false
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        XCTAssertEqual(calls, 3)
    }

    func testANewProcessInstanceOrRequirementIsCheckedAgain() {
        var calls = 0
        let trust = LocalAgentPeerTrust(check: { _, _ in
            calls += 1
            return true
        })
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 8), requirement: requirement))
        XCTAssertTrue(trust.satisfies(token: token(pid: 401, pidVersion: 8), requirement: requirement))
        XCTAssertTrue(trust.satisfies(token: token(pid: 401, pidVersion: 8), requirement: "anchor apple"))
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        XCTAssertEqual(calls, 4)
    }

    func testAPassExpiresAfterItsLifetime() {
        var calls = 0
        let clock = Clock()
        let trust = LocalAgentPeerTrust(now: { clock.now }, check: { _, _ in
            calls += 1
            return true
        })
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        clock.now += LocalAgentPeerTrust.lifetime - 1
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        XCTAssertEqual(calls, 1)
        clock.now += 1
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        XCTAssertEqual(calls, 2)
        clock.now -= 10
        XCTAssertTrue(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: requirement))
        XCTAssertEqual(calls, 3, "a clock that went back is not trusted")
    }

    func testAnUnknownPidIsNeverCached() {
        var calls = 0
        let trust = LocalAgentPeerTrust(check: { _, _ in
            calls += 1
            return true
        })
        _ = trust.satisfies(token: token(pid: 0, pidVersion: 0), requirement: requirement)
        _ = trust.satisfies(token: token(pid: 0, pidVersion: 0), requirement: requirement)
        XCTAssertEqual(calls, 2)
    }

    func testTheCacheStaysBounded() {
        var calls = 0
        let trust = LocalAgentPeerTrust(check: { _, _ in
            calls += 1
            return true
        })
        for pid in 0 ..< UInt32(LocalAgentPeerTrust.maxEntries * 3) {
            _ = trust.satisfies(token: token(pid: 1000 + pid, pidVersion: 1), requirement: requirement)
        }
        XCTAssertEqual(calls, LocalAgentPeerTrust.maxEntries * 3)
        _ = trust.satisfies(token: token(pid: 1000 + UInt32(LocalAgentPeerTrust.maxEntries * 3 - 1), pidVersion: 1), requirement: requirement)
        XCTAssertEqual(calls, LocalAgentPeerTrust.maxEntries * 3)
    }

    func testAMalformedRequirementFailsWithoutAValidityCheck() {
        var calls = 0
        let trust = LocalAgentPeerTrust(check: { _, _ in
            calls += 1
            return true
        })
        XCTAssertFalse(trust.satisfies(token: token(pid: 400, pidVersion: 7), requirement: "not a requirement ((("))
        XCTAssertEqual(calls, 0)
    }

    func testARealSocketPeerIsValidatedOnceAndARefusedOneEveryTime() throws {
        let passing = try XCTUnwrap(ownDesignatedRequirement())
        let path = NSTemporaryDirectory() + "la-trust-\(getpid()).sock"
        let server = listeningSocket(at: path)
        defer {
            close(server)
            unlink(path)
        }
        let trust = LocalAgentPeerTrust()
        let requests = 40
        for _ in 0 ..< requests {
            let fd = connectedSocket(to: path)
            XCTAssertTrue(trust.peer(of: fd, satisfies: passing))
            close(fd)
            let accepted = accept(server, nil, nil)
            close(accepted)
        }
        XCTAssertEqual(trust.validityChecks, 1)

        for _ in 0 ..< 5 {
            let fd = connectedSocket(to: path)
            XCTAssertFalse(trust.peer(of: fd, satisfies: requirement))
            close(fd)
            let accepted = accept(server, nil, nil)
            close(accepted)
        }
        XCTAssertEqual(trust.validityChecks, 6)
    }
}
