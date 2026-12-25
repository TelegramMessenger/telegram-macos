import PlatformServices
import XCTest
@testable import PasscodeCore

private final class MemoryFile: SecretsFileAccess {
    var data: Data? {
        didSet {
            self.states.append(self.data)
        }
    }
    private(set) var states: [Data?] = []
    var refusesWrites = false
    var losesAnswers = false
    var dropsWrites = false
    var unreadable = false

    func contents() throws -> Data? {
        if self.unreadable {
            throw PlatformSecretsError.failed
        }
        return self.data
    }

    func save(_ data: Data) throws {
        if self.refusesWrites {
            throw PlatformSecretsError.failed
        }
        if !self.dropsWrites {
            self.data = data
        }
        if self.losesAnswers {
            throw PlatformSecretsError.failed
        }
    }

    func remove() throws {
        self.data = nil
    }

    func locked<Value>(_ body: () throws -> Value) throws -> Value {
        return try body()
    }
}

final class SecretsFileTests: XCTestCase {
    private let file = MemoryFile()
    private lazy var secrets = SecretsFile(file: self.file)
    private let secret = Data("a made up secret".utf8)

    override func setUp() {
        super.setUp()
        PasscodeSession.setApplicationAvailable(true)
    }

    override func tearDown() {
        PasscodeSecrets.use(nil)
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    private func changed(_ change: (inout SecretsFile.Envelope) -> Void) throws -> Data {
        var envelope = try PropertyListDecoder().decode(SecretsFile.Envelope.self, from: XCTUnwrap(self.file.data))
        change(&envelope)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return try encoder.encode(envelope)
    }

    func testSecretsAreKeptListedReplacedAndRemoved() throws {
        XCTAssertNil(try self.secrets.read(service: "a", account: "1"))
        XCTAssertNil(self.file.data)
        try self.secrets.add(self.secret, service: "a.b", account: "1")
        XCTAssertThrowsError(try self.secrets.add(self.secret, service: "a.b", account: "1")) { XCTAssertEqual($0 as? PlatformSecretsError, .duplicate) }
        XCTAssertFalse(try self.secrets.replace(self.secret, service: "a.b", account: "2"))
        XCTAssertTrue(try self.secrets.replace(Data([1]), service: "a.b", account: "1"))
        let again = SecretsFile(file: self.file)
        XCTAssertEqual(try again.read(service: "a.b", account: "1"), Data([1]))
        XCTAssertEqual(try again.services(prefix: "a."), ["a.b"])
        XCTAssertEqual(try again.services(prefix: "b"), [])
        XCTAssertEqual(try again.accounts(service: "a.b"), ["1"])
        try again.remove(service: "a.b", account: "1")
        XCTAssertEqual(try self.secrets.services(prefix: ""), [])
    }

    func testNamesThatOnlyLookTheSameAreKeptApart() throws {
        let names = ["\u{e9}", "e\u{301}"]
        for (index, name) in names.enumerated() {
            try self.secrets.add(Data([UInt8(index)]), service: name, account: name)
        }
        XCTAssertEqual(try names.map { try self.secrets.read(service: $0, account: $0) }, [Data([0]), Data([1])])
        XCTAssertNil(try self.secrets.read(service: names[0], account: names[1]))
        XCTAssertEqual(try self.secrets.services(prefix: "").count, 2)
    }

    func testTheFileShowsNeitherNamesNorSecrets() throws {
        try self.secrets.add(self.secret, service: "a service name", account: "an account name")
        let data = try XCTUnwrap(self.file.data)
        for text in [self.secret, Data("a service name".utf8), Data("an account name".utf8)] {
            XCTAssertNil(data.range(of: text))
        }
    }

    func testADamagedOrUnknownFileIsAnErrorAndStays() throws {
        try self.secrets.add(self.secret, service: "a", account: "1")
        let good = try XCTUnwrap(self.file.data)
        let damaged = try [
            Data(), Data("x".utf8), good.dropLast(1),
            self.changed { $0.version = 2 }, self.changed { $0.version = 0 },
            self.changed { $0.wrap.kind = "passcode" }, self.changed { $0.wrap.hash = .standard },
            self.changed { $0.wrap.secret = nil }, self.changed { $0.wrap.secret?[0] ^= 1 }, self.changed { $0.wrap.salt[0] ^= 1 },
            self.changed { $0.wrap.key[20] ^= 1 }, self.changed { $0.items[20] ^= 1 }, self.changed { $0.items = $0.wrap.key },
        ]
        for data in damaged {
            self.file.data = Data(data)
            XCTAssertThrowsError(try self.secrets.read(service: "a", account: "1"))
            XCTAssertThrowsError(try self.secrets.services(prefix: ""))
            XCTAssertThrowsError(try self.secrets.add(self.secret, service: "b", account: "1"))
            XCTAssertThrowsError(try self.secrets.remove(service: "a", account: "1"))
            XCTAssertEqual(self.file.data, Data(data))
        }
        self.file.data = good
        XCTAssertEqual(try self.secrets.read(service: "a", account: "1"), self.secret)
        self.file.unreadable = true
        XCTAssertThrowsError(try self.secrets.read(service: "a", account: "1"))
        XCTAssertThrowsError(try self.secrets.add(self.secret, service: "b", account: "1"))
    }

    func testAWriteCountsOnlyWhenItReadsBack() throws {
        self.file.losesAnswers = true
        try self.secrets.add(self.secret, service: "a", account: "1")
        self.file.losesAnswers = false
        self.file.refusesWrites = true
        XCTAssertThrowsError(try self.secrets.replace(Data([1]), service: "a", account: "1"))
        self.file.refusesWrites = false
        self.file.dropsWrites = true
        XCTAssertThrowsError(try self.secrets.replace(Data([1]), service: "a", account: "1"))
        XCTAssertEqual(try self.secrets.read(service: "a", account: "1"), self.secret)
    }

    func testEraseRemovesEvenADamagedFile() throws {
        self.file.data = Data("x".utf8)
        try self.secrets.erase()
        XCTAssertNil(self.file.data)
        try self.secrets.add(self.secret, service: "a", account: "1")
        XCTAssertEqual(try self.secrets.read(service: "a", account: "1"), self.secret)
    }

    func testNothingOpensBeforeTheUserHasChosen() throws {
        PasscodeSecrets.use(self.secrets)
        let store = PasscodeCredentialStore(storage: PasscodeKeychain(), requiresChoice: true)
        XCTAssertFalse(try store.hasChosenProtection())
        XCTAssertThrowsError(try store.unprotectedSession(namespace: "wallet"))
        try store.continueWithoutPasscode()
        XCTAssertTrue(try store.hasChosenProtection())
        XCTAssertNoThrow(try store.unprotectedSession(namespace: "wallet"))
    }

    private func records() throws -> [[String: Any]] {
        return try self.file.states.compactMap { state in
            let file = MemoryFile()
            file.data = state
            let secrets = SecretsFile(file: file)
            return try PasscodeKeychain(secrets: { secrets }).read("credential").map { try XCTUnwrap(JSONSerialization.jsonObject(with: $0) as? [String: Any]) }
        }
    }

    func testTheFirstKeyIsWrittenOnlyBehindThePasscode() throws {
        PasscodeSecrets.use(self.secrets)
        _ = try PasscodeCredentialStore(storage: PasscodeKeychain(), requiresChoice: true).setPasscode("a passcode", kind: .alphanumeric, session: nil)
        let records = try self.records()
        XCTAssertFalse(records.isEmpty)
        for record in records {
            XCTAssertNil(record["unprotectedKey"])
            XCTAssertNotNil(record["wrappedKey"])
        }
    }

    func testAnEarlierAppPasscodeIsNoChoiceForTheWallet() throws {
        PasscodeSecrets.use(self.secrets)
        let store = PasscodeCredentialStore(storage: PasscodeKeychain(), requiresChoice: true)
        _ = try store.migrateLegacy(code: "1234", kind: .digits4)
        XCTAssertFalse(try store.hasChosenProtection())
        XCTAssertThrowsError(try store.unprotectedSession(namespace: "wallet"))
        try store.setProtectionEnabled(true, session: store.verify("1234", scope: .settings))
        XCTAssertTrue(try store.hasChosenProtection())
    }

    func testAPasscodeOfAnyLengthIsHashedWithArgon2idAndKeptFifteenMinutes() throws {
        PasscodeSecrets.use(self.secrets)
        var now: TimeInterval = 1000
        let store = PasscodeCredentialStore(storage: PasscodeKeychain(), requiresChoice: true, sessionClock: { now })
        _ = try store.setPasscode("ж", kind: .alphanumeric, session: nil)
        XCTAssertTrue(try store.hasChosenProtection())
        XCTAssertThrowsError(try store.continueWithoutPasscode())
        XCTAssertThrowsError(try store.unprotectedSession(namespace: "wallet"))
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(PasscodeKeychain().read("credential", context: nil))) as? [String: Any])
        XCTAssertNil(record["iterations"])
        XCTAssertEqual((record["hash"] as? [String: Any])?["memory"] as? Int, 65_536)
        XCTAssertEqual((record["hash"] as? [String: Any])?["passes"] as? Int, 8)
        XCTAssertNil(try store.retainedSession(namespace: "wallet"))
        try store.retain(store.verify("ж", scope: .resource(namespace: "wallet")))
        now += 15 * 60 - 1
        XCTAssertNotNil(try store.retainedSession(namespace: "wallet"))
        now += 1
        XCTAssertNil(try store.retainedSession(namespace: "wallet"))
        try store.retain(store.verify("ж", scope: .resource(namespace: "wallet")))
        PasscodeSession.invalidateAll()
        XCTAssertNil(try store.retainedSession(namespace: "wallet"))
        try store.retain(store.verify("ж", scope: .resource(namespace: "wallet")))
        store.endRetention()
        XCTAssertNil(try store.retainedSession(namespace: "wallet"))
    }
}
