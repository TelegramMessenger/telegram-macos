import PlatformServices
import XCTest

final class PlatformSecretsTests: XCTestCase {
    private final class Store: PlatformSecrets {
        var values: [String: Set<String>] = [:]
        var refusesAt: String?
        var forgets = false

        func services(prefix: String) throws -> [String] { values.filter { $0.key.hasPrefix(prefix) && !$0.value.isEmpty }.keys.sorted() }
        func accounts(service: String) throws -> [String] { (values[service] ?? []).sorted() }
        func read(service: String, account: String) throws -> Data? { nil }
        func add(_ secret: Data, service: String, account: String) throws { values[service, default: []].insert(account) }
        func replace(_ secret: Data, service: String, account: String) throws -> Bool { false }

        func remove(service: String, account: String) throws {
            guard service != refusesAt else { throw PlatformSecretsError.failed }
            if !forgets { values[service]?.remove(account) }
        }
    }

    private let store = Store()

    override func setUp() {
        store.values = ["wallet.a": ["1", "2"], "wallet.b": ["1"], "wallet.c": ["1"], "walletx.a": ["1"]]
    }

    private func assertFails(_ expected: PlatformSecretsError, _ secrets: PlatformSecrets, line: UInt = #line) {
        XCTAssertThrowsError(try secrets.removeAll(servicePrefix: "wallet."), line: line) { XCTAssertEqual($0 as? PlatformSecretsError, expected, line: line) }
    }

    func testEveryServiceWithThePrefixIsRemoved() throws {
        try store.removeAll(servicePrefix: "wallet.")
        XCTAssertEqual(try store.services(prefix: ""), ["walletx.a"])
        XCTAssertNoThrow(try store.removeAll(servicePrefix: "wallet."))
    }

    func testAFailureInTheMiddleIsAnErrorAndCanBeRepeated() throws {
        store.refusesAt = "wallet.b"
        assertFails(.failed, store)
        XCTAssertEqual(try store.services(prefix: ""), ["wallet.b", "wallet.c", "walletx.a"])
        store.refusesAt = nil
        try store.removeAll(servicePrefix: "wallet.")
        XCTAssertEqual(try store.services(prefix: ""), ["walletx.a"])
    }

    func testASecretThatStaysIsAnError() {
        store.forgets = true
        assertFails(.failed, store)
    }

    func testWithoutAStoreNothingIsReportedAsRemoved() {
        assertFails(.unavailable, UnavailableSecrets())
    }

    private final class FailingStore: PlatformSecrets {
        enum Failure: CaseIterable {
            case refuses, losesAnswer, changesSecret
        }

        var secret: Data?
        var failure = Failure.refuses
        var failsAt = Int.max
        private(set) var calls = 0

        private func write(_ value: Data) throws {
            calls += 1
            guard calls == failsAt else { return secret = value }
            switch failure {
            case .refuses: throw PlatformSecretsError.failed
            case .losesAnswer:
                secret = value
                throw PlatformSecretsError.failed
            case .changesSecret: secret = value.dropLast()
            }
        }

        func services(prefix: String) throws -> [String] { [] }
        func accounts(service: String) throws -> [String] { [] }
        func remove(service: String, account: String) throws { XCTFail("nothing may be removed") }
        func add(_ secret: Data, service: String, account: String) throws { try write(secret) }

        func read(service: String, account: String) throws -> Data? {
            calls += 1
            guard calls != failsAt else { throw PlatformSecretsError.unavailable }
            return secret
        }

        func replace(_ secret: Data, service: String, account: String) throws -> Bool {
            guard self.secret != nil else { return false }
            try write(secret)
            return true
        }
    }

    func testASaveThatFailsAtAnyStepKeepsTheOldSecret() throws {
        let (old, new) = (Data([1, 2]), Data([3, 4]))
        for failure in FailingStore.Failure.allCases {
            for step in 1 ... 3 {
                let store = FailingStore()
                store.secret = old
                store.failure = failure
                store.failsAt = step
                if failure == .losesAnswer, step == 2 {
                    XCTAssertNoThrow(try store.save(new, service: "s", account: "a"))
                    XCTAssertEqual(store.secret, new)
                    continue
                }
                XCTAssertThrowsError(try store.save(new, service: "s", account: "a"), "\(failure) \(step)")
                XCTAssertEqual(store.secret, old, "\(failure) \(step)")
                store.failsAt = .max
                try store.save(new, service: "s", account: "a")
                XCTAssertEqual(store.secret, new, "\(failure) \(step)")
            }
        }
    }

    func testAFirstSaveIsReadBack() throws {
        let store = FailingStore()
        store.failure = .changesSecret
        store.failsAt = 2
        XCTAssertThrowsError(try store.save(Data([1, 2]), service: "s", account: "a")) { XCTAssertEqual($0 as? PlatformSecretsError, .failed) }
    }

    func testNothingIsWrittenWhenTheOldSecretCannotBeRead() throws {
        let store = FailingStore()
        store.secret = Data([1])
        store.failsAt = 1
        XCTAssertThrowsError(try store.save(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(store.calls, 1)
        XCTAssertEqual(store.secret, Data([1]))
    }
}
