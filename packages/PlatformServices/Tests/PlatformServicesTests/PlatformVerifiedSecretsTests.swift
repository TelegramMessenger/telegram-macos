import Foundation
import PlatformServices
import XCTest

final class PlatformVerifiedSecretsTests: XCTestCase {
    private let stored = StoredSecrets(), verification = CountingVerification()
    private lazy var secrets = SecretsBehindVerification(secrets: stored, verification: verification)

    private func inBackground<T>(_ body: @escaping () throws -> T) throws -> T {
        var result: Result<T, Error>?
        let done = expectation(description: "done")
        DispatchQueue.global().async { result = Result { try body() }; done.fulfill() }
        wait(for: [done], timeout: 5)
        return try XCTUnwrap(result).get()
    }

    private func assertThrows<T>(_ expected: PlatformSecretsError, _ body: @autoclosure () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? PlatformSecretsError, expected, line: line) }
    }

    func testOneReaderAsksOnce() throws {
        try secrets.save(Data([1]), service: "s", account: "a")
        try secrets.save(Data([2]), service: "s", account: "b")
        let reader = secrets.makeReader(reason: "open")
        XCTAssertEqual(try inBackground { try reader.read(service: "s", account: "a", store: .current) }, Data([1]))
        reader.stopAsking()
        XCTAssertEqual(try inBackground { try reader.read(service: "s", account: "b", store: .current) }, Data([2]))
        XCTAssertEqual(verification.reasons, ["open"])
    }

    func testWithoutConfirmationNothingIsRead() throws {
        try secrets.save(Data([1]), service: "s", account: "a")
        let answers: [(PlatformUserVerificationError, PlatformSecretsError)] = [(.cancelled, .cancelled), (.unavailable, .unavailable), (.failed, .failed)]
        for (answer, error) in answers {
            verification.answer = .failure(answer)
            let reader = secrets.makeReader(reason: "open")
            assertThrows(error, try inBackground { try reader.read(service: "s", account: "a", store: .current) })
        }
        verification.answer = .success(())
        let silent = secrets.makeReader(reason: "open")
        silent.stopAsking()
        assertThrows(.failed, try inBackground { try silent.read(service: "s", account: "a", store: .current) })
        XCTAssertEqual(verification.reasons.count, 3)
        XCTAssertEqual(stored.reads, 0)
    }

    func testTheMainThreadNeverWaits() throws {
        try secrets.save(Data([1]), service: "s", account: "a")
        assertThrows(.failed, try secrets.makeReader(reason: "open").read(service: "s", account: "a", store: .current))
        XCTAssertEqual(verification.reasons, [])
    }

    func testAMissingSecretAsksNobody() throws {
        XCTAssertNil(try secrets.makeReader(reason: "open").read(service: "s", account: "a", store: .current))
        XCTAssertNil(try secrets.makeReader(reason: "open").read(service: "s", account: "a", store: .legacy))
        XCTAssertEqual(verification.reasons, [])
    }

    func testSavingReplacesAndLooksUpWithoutAsking() throws {
        XCTAssertEqual(secrets.contains(service: "s", account: "a", store: .current), false)
        try secrets.save(Data([1]), service: "s", account: "a")
        try secrets.save(Data([2]), service: "s", account: "a")
        XCTAssertEqual(stored.values["s"], ["a": Data([2])])
        XCTAssertEqual(secrets.contains(service: "s", account: "a", store: .current), true)
        XCTAssertEqual(secrets.contains(service: "s", account: "a", store: .legacy), false)
        try secrets.remove(service: "s", account: "a")
        XCTAssertEqual(secrets.contains(service: "s", account: "a", store: .current), false)
        XCTAssertNil(SecretsBehindVerification(secrets: UnavailableSecrets(), verification: verification).contains(service: "s", account: "a", store: .current))
        XCTAssertEqual(verification.reasons, [])
        XCTAssertEqual(stored.reads, 0)
    }

    func testStopAskingDoesNotWaitForAPrompt() throws {
        try secrets.save(Data([1]), service: "s", account: "a")
        let started = expectation(description: "started"), stopped = expectation(description: "stopped"), done = expectation(description: "done")
        var reply: (() -> Void)?
        verification.deliver = { send in reply = send; started.fulfill() }
        let reader = secrets.makeReader(reason: "open")
        DispatchQueue.global().async { XCTAssertEqual(try? reader.read(service: "s", account: "a", store: .current), Data([1])); done.fulfill() }
        wait(for: [started], timeout: 5)
        DispatchQueue.global().async { reader.stopAsking(); stopped.fulfill() }
        let waited = XCTWaiter.wait(for: [stopped], timeout: 1)
        reply?()
        wait(for: [done], timeout: 5)
        XCTAssertEqual(waited, .completed)
    }
}

private final class CountingVerification: PlatformUserVerification {
    let biometry = PlatformBiometry(kind: .fingerprint, isAvailable: true)
    var answer = Result<Void, PlatformUserVerificationError>.success(())
    var reasons: [String] = []
    var deliver: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    func verify(_ method: PlatformUserVerificationMethod, reason: String, completion: @escaping (Result<Void, PlatformUserVerificationError>) -> Void) -> PlatformObservation {
        XCTAssertEqual(method, .biometrics)
        reasons.append(reason)
        let answer = self.answer
        deliver { completion(answer) }
        return PlatformBlockObservation {}
    }
}

private final class StoredSecrets: PlatformSecrets {
    var values: [String: [String: Data]] = [:]
    var reads = 0

    func services(prefix: String) throws -> [String] { values.keys.filter { $0.hasPrefix(prefix) } }
    func accounts(service: String) throws -> [String] { values[service, default: [:]].keys.sorted() }
    func read(service: String, account: String) throws -> Data? {
        reads += 1
        return values[service]?[account]
    }
    func add(_ secret: Data, service: String, account: String) throws { values[service, default: [:]][account] = secret }
    func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        guard values[service]?[account] != nil else { return false }
        values[service]?[account] = secret
        return true
    }
    func remove(service: String, account: String) throws { values[service]?[account] = nil }
}
