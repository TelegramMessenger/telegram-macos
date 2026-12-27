import BuildConfig
import Foundation
import XCTest

final class DatabaseKeyCompatibilityTests: XCTestCase {
    private struct Fixture {
        let name: String
        let passcode: String
        let isDeviceBound: Bool
        let file: String
        let keys: String
    }

    private static let filesOfTheObjectiveCModule = [
        Fixture(name: "v2", passcode: "no-matter-key", isDeviceBound: false,
                file: "54474b4559303032000927c00014a056a69d951bb6176d337b5884947aa9f3e5e1908f0654aa8451a4303879d43fa59a8814c4cad48c73f2f48a35eb130664217137b34888627e7f07b23ba6f59f6cadb6e77955ba00f962212fb2fb884394eb46289397746b29dd5834c7f99eb19a04efa33eacb1edc0a923dc17a6f37a67849853f286de7ab242bc600c7bd9",
                keys: "37c673c892dd4e798c599d9748b03dfec8e6d9a066cf7b89d23f2beec35ae0d6801bc793de5abc6bbf6e2e2580297d8b"),
        Fixture(name: "v2", passcode: "1234", isDeviceBound: false,
                file: "54474b4559303032000927c00188830afcaa49033f5760618a76a04709b917584c99503d3fcbc8879a87c6d0ad46152c395d9edc5f61192fc45cee4b5b285fcebe61dfd9aa362805c88854867db5a38069ff151bf89533f5a629aaf50a5c39e04163dc7b7697723a22b15584ceff49235b5542764f65a5464f47fd410baeec070cdb37fc45e7b642a7bf0ee544",
                keys: "1b502e5ffec8fb721d6d50fec6ff521d416c9bc041f8bdc5497a09ef244d7ea5388e47943603bc0c45e1a54bd6cf27ce"),
        Fixture(name: "v3", passcode: "no-matter-key", isDeviceBound: true,
                file: "54474b45593030330000000000576223f10efe7e158012d15030548074d5e440e1708a792a6c9d6c757cb33b23a7f6f6a99c6f2df8aa771c9047aeab52b831ce978bc83e4ba574ed0a694e7c02be5ae39a3f4875a219bdb54bb5579cda49cb871693471fe59f4b1d9fa33b21a0fb13d5f9b31f98f35195300c36a01b5f576c8d638fcfd787540286c42d514283004e9e6f",
                keys: "9b763b45725ceae8815b1739e8bc5ae8e85fc4423fee60a865a07b2c8ccfbe9f6b90564b118c9a4233ee251eee1a186b"),
        Fixture(name: "v3", passcode: "1234", isDeviceBound: true,
                file: "54474b4559303033000927c001576223f10576bafae02eec3adcc9db7f361a4af0dd93642cb1fb8118fd25b4b700e449bace3be93921a69e1f5f1d9b3df857bca90a3390b100faa8fd8c901dcd0ea3fb6cd7ce78bcd4fa1cfac9c0b91d6179c0ad6de26fcc20ee0d69e5bd43f3be3874ea1f830bbbf2278594ab615748dfa20e31d69a98cb73d9216b01e6efb0f0310284",
                keys: "9459fc561c1e24cebc961547401b8c1de1f9451ea41bef46e70837685603c932090ef6014fb45445489c7a74b3d1df82"),
        Fixture(name: "v3", passcode: "1234", isDeviceBound: true,
                file: "54474b4559303033000927c001576223f1b292747c9f37ee5fa57e3a226299993444b6b6337116e2fa574738164cd6e43dae0e54ad63bff56dad19f5b914bb91bf2b96fd37c93c6b20d611953eb979acf727ddf33147ea5a5c2761ceea3abace29d9c36ba21f94a0fbd58770436a3abd3fa9cb66c48c6aa4492a0e65214eb68191b511a6466f63f3b148fd54f88440b7183816fc2d30e9b7d95a02385ae996d48791faa1b04b30215b754a8da827a56d125827c0edfbe98af7d37135337e6d166b",
                keys: "0136d4ba25fd049c02c6fd67b3f8bc7f5bbc5054e6487f4785a5be1a4a74e3bd84fe1651bf80dd8bd7186c3d54392cc209455875fe5b0074d1101bc89ffbfe0d970113225a63c26bfb9c7e6927b18a32f67790fd20fd9b882e84ad0720cd859f"),
        Fixture(name: "legacy", passcode: "1234", isDeviceBound: false,
                file: "bbd2bdeea2b1bd24bfd33d99308794cbd3b7b4b0359b8e2f4e5207d92e8ea16b616b0d3911bf46e8623f9b0c1cd77b04e38f2f445f501d0705e1bf94bf396f16",
                keys: "6465666768696a6b6c6d6e6f707172737475767778797a7b7c7d7e7f808182838485868788898a8b8c8d8e8f90919293"),
    ]
    private static let deviceKey = Data((0 ..< 32).map { UInt8($0 * 7 + 3) })

    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("database-key-\(UUID().uuidString)", isDirectory: true)
    private var committed: String? = ""

    override func setUp() {
        super.setUp()
        AppEncryptionParameters.setTransactionResolver { [weak self] in self?.committed }
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
    }

    override func tearDown() {
        AppEncryptionParameters.setTransactionResolver { nil }
        AppEncryptionParameters.setDeviceKeyProvider(nil, owner: false)
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    private var envelope: URL { root.appendingPathComponent(".tempkeyEncrypted.v2") }
    private var legacy: URL { root.appendingPathComponent(".tempkeyEncrypted") }

    private func install(_ fixture: Fixture) throws {
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try bytes(fixture.file).write(to: fixture.name == "legacy" ? legacy : envelope)
        useDeviceKey(fixture.isDeviceBound ? Self.deviceKey : nil)
    }

    private func useDeviceKey(_ key: Data?) {
        AppEncryptionParameters.setDeviceKeyProvider(key.map { key in { _, _ in .available(key) } }, owner: true)
    }

    private func open(_ passcode: String) -> AppEncryptionParameters {
        let parameters = AppEncryptionParameters(path: root.path)
        parameters.applyPasscode(passcode)
        return parameters
    }

    private func keys(_ parameters: AppEncryptionParameters) -> Data? {
        parameters.decrypt().map { $0.key + $0.salt + ($0.previousKey ?? Data()) + ($0.previousSalt ?? Data()) }
    }

    private func bytes(_ text: String) -> Data {
        let digits = text.compactMap(\.hexDigitValue)
        return Data(stride(from: 0, to: digits.count, by: 2).map { UInt8(digits[$0] << 4 | digits[$0 + 1]) })
    }

    func testFilesOfTheObjectiveCModuleOpen() throws {
        for fixture in Self.filesOfTheObjectiveCModule {
            try install(fixture)
            XCTAssertEqual(keys(open(fixture.passcode)), bytes(fixture.keys), "\(fixture.name) \(fixture.passcode)")
            XCTAssertNil(keys(open("wrong")), "\(fixture.name) \(fixture.passcode)")
        }
    }

    func testANewPasscodeKeepsTheKeysOfEveryFormat() throws {
        for fixture in Self.filesOfTheObjectiveCModule {
            try install(fixture)
            XCTAssertTrue(open(fixture.passcode).change("5678"))
            XCTAssertEqual(keys(open("5678")), bytes(fixture.keys), fixture.name)
            XCTAssertNil(keys(open(fixture.passcode)))
            XCTAssertEqual(open("5678").passcodeState(), .set)
            XCTAssertTrue(open("5678").remove())
            XCTAssertEqual(keys(AppEncryptionParameters(path: root.path)), bytes(fixture.keys), fixture.name)
        }
    }

    func testWithoutADeviceKeyOnlyAPasscodeTakesManyRounds() throws {
        #if canImport(CommonCrypto)
        let openRounds: [UInt8] = [0, 9, 39, 192]
        #else
        let openRounds: [UInt8] = [0, 0, 0, 1]
        #endif
        for fixture in Self.filesOfTheObjectiveCModule where fixture.name == "v2" {
            try install(fixture)
            AppEncryptionParameters.setDeviceKeyProvider({ _, _ in .unavailable() }, owner: true)
            for _ in 0 ..< 2 { XCTAssertEqual(keys(open(fixture.passcode)), bytes(fixture.keys)) }
            XCTAssertEqual([UInt8](try Data(contentsOf: envelope)[8 ..< 12]), fixture.passcode == "1234" ? [0, 9, 39, 192] : openRounds)
            XCTAssertTrue(open(fixture.passcode).change("5678"))
            let stored = try Data(contentsOf: envelope), derivations = AppEncryptionParameters.keyDerivationCount()
            XCTAssertEqual([UInt8](stored[8 ..< 12]), [0, 9, 39, 192])
            try (stored[..<8] + [0, 0, 0, 1] + stored[12...]).write(to: envelope)
            XCTAssertNil(keys(open("5678")))
            XCTAssertEqual(AppEncryptionParameters.keyDerivationCount(), derivations)
        }
    }

    func testTheOldFileBecomesAGuardDirectory() throws {
        let fixture = try XCTUnwrap(Self.filesOfTheObjectiveCModule.first { $0.name == "legacy" })
        try install(fixture)
        XCTAssertEqual(keys(open(fixture.passcode)), bytes(fixture.keys))
        XCTAssertEqual(try legacy.resourceValues(forKeys: [.isDirectoryKey]).isDirectory, true)
        XCTAssertEqual(try Data(contentsOf: envelope).count, 141)
        let left = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(left.sorted(), [".tempkeyEncrypted", ".tempkeyEncrypted.lock", ".tempkeyEncrypted.v2"])
    }

    func testNoChangedByteOpensTheFile() throws {
        let fixture = try XCTUnwrap(Self.filesOfTheObjectiveCModule.first { $0.isDeviceBound && $0.passcode == AppEncryptionParameters.defaultKey() })
        try install(fixture)
        let original = try Data(contentsOf: envelope)
        for index in original.indices {
            var damaged = original
            damaged[index] ^= 1 << UInt8(index % 8)
            try damaged.write(to: envelope)
            XCTAssertNil(AppEncryptionParameters(path: root.path).decrypt(), "byte \(index)")
            XCTAssertEqual(try Data(contentsOf: envelope), damaged)
        }
        for length in [0, 1, 48, 140, 141, 144] {
            try original.prefix(length).write(to: envelope)
            XCTAssertNil(AppEncryptionParameters(path: root.path).decrypt(), "\(length) bytes")
        }
    }

    func testAnInterruptedChangeEndsWithTheCommittedPasscode() throws {
        for isCommitted in [true, false] {
            useDeviceKey(Self.deviceKey)
            try? FileManager.default.removeItem(at: root)
            let original = try XCTUnwrap(keys(AppEncryptionParameters(path: root.path)))
            var identifier: String?
            XCTAssertFalse(AppEncryptionParameters(path: root.path).change("1234") { pending in
                identifier = pending
                self.committed = nil
                return true
            })
            XCTAssertTrue(AppEncryptionParameters(path: root.path).hasPendingChange())
            XCTAssertEqual(keys(open("1234")), original)
            XCTAssertFalse(open("1234").change("5678"))
            committed = isCommitted ? identifier : ""
            let settled = open(isCommitted ? "1234" : AppEncryptionParameters.defaultKey())
            XCTAssertEqual(keys(settled), original)
            XCTAssertFalse(settled.hasPendingChange())
            XCTAssertEqual(settled.hasPasscode(), isCommitted)
        }
    }

    func testAnotherDeviceKeyIsNamedAsTheReason() throws {
        let fixture = try XCTUnwrap(Self.filesOfTheObjectiveCModule.first { $0.isDeviceBound })
        try install(fixture)
        useDeviceKey(Data(repeating: 1, count: 32))
        XCTAssertEqual(AppEncryptionParameters(path: root.path).status(), .deviceKeyMismatch)
        AppEncryptionParameters.setDeviceKeyProvider({ _, _ in .missing() }, owner: true)
        XCTAssertEqual(AppEncryptionParameters(path: root.path).status(), .deviceKeyMissing)
    }
}
