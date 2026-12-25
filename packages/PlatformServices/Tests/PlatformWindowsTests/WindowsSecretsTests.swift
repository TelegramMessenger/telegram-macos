import PlatformServices
import PlatformWindows
import XCTest
#if os(Windows)
import WinSDK
#endif

final class WindowsSecretsTests: XCTestCase {
    private final class FakeProtection: WindowsDataProtection {
        var refuses = false
        var beforeWriting: () throws -> Void = {}

        private func mix(_ data: Data, _ entropy: Data) -> Data {
            let key = entropy.reduce(UInt8(91)) { $0 &* 31 &+ $1 }
            return Data(data.map { $0 ^ key })
        }

        func protect(_ data: Data, entropy: Data) -> Data? {
            XCTAssertNoThrow(try beforeWriting())
            return refuses ? nil : mix(Data("sealed".utf8) + data, entropy)
        }

        func unprotect(_ data: Data, entropy: Data) -> Data? {
            let opened = mix(data, entropy)
            return opened.starts(with: Data("sealed".utf8)) ? Data(opened.dropFirst(6)) : nil
        }
    }

    private let protection = FakeProtection()
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("WindowsSecretsTests-\(UUID().uuidString)")
    private lazy var secrets = WindowsSecrets(folder: folder, protection: protection)

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        super.tearDown()
    }

    private func files() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    private func assertThrows<T>(_ expected: PlatformSecretsError, _ body: @autoclosure () throws -> T, line: UInt = #line) {
        XCTAssertThrowsError(try body(), line: line) { XCTAssertEqual($0 as? PlatformSecretsError, expected, line: line) }
    }

    func testASecretIsAddedReadReplacedAndRemoved() throws {
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        XCTAssertFalse(try secrets.replace(Data([9]), service: "s", account: "a"))
        try secrets.add(Data([1]), service: "s", account: "a")
        XCTAssertEqual(try WindowsSecrets(folder: folder, protection: protection).read(service: "s", account: "a"), Data([1]))
        XCTAssertTrue(try secrets.replace(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([2]))
        XCTAssertEqual(try files().count, 1)
        try secrets.remove(service: "s", account: "a")
        XCTAssertNil(try secrets.read(service: "s", account: "a"))
        XCTAssertEqual(try files(), [])
    }

    func testAnExistingSecretIsNeverOverwrittenByAdd() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        assertThrows(.duplicate, try secrets.add(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
    }

    func testTwoFilesOfOneNameAreAnErrorAndAreRemovedTogether() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        try FileManager.default.copyItem(at: XCTUnwrap(files().first), to: folder.appendingPathComponent("copy.secret"))
        assertThrows(.failed, try secrets.read(service: "s", account: "a"))
        assertThrows(.failed, try secrets.replace(Data([2]), service: "s", account: "a"))
        assertThrows(.failed, try secrets.add(Data([2]), service: "s", account: "a"))
        try secrets.remove(service: "s", account: "a")
        XCTAssertEqual(try files(), [])
    }

    func testAccountsBelongToOneServiceAndMayBeLong() throws {
        let long = String(repeating: "k/..\\:", count: 200)
        try secrets.add(Data([1]), service: "s", account: long)
        try secrets.add(Data([2]), service: "s", account: "a")
        try secrets.add(Data([3]), service: "other", account: "a")
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a", long])
        XCTAssertEqual(try secrets.read(service: "s", account: long), Data([1]))
        XCTAssertEqual(try secrets.read(service: "other", account: "a"), Data([3]))
    }

    func testNamesThatDifferOnlyInUnicodeFormAreDifferentSecrets() throws {
        let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
        try secrets.add(Data([1]), service: "s", account: composed)
        XCTAssertNil(try secrets.read(service: "s", account: decomposed))
        XCTAssertFalse(try secrets.replace(Data([2]), service: "s", account: decomposed))
        try secrets.remove(service: "s", account: decomposed)
        XCTAssertEqual(try secrets.read(service: "s", account: composed), Data([1]))
        try secrets.add(Data([2]), service: "s", account: decomposed)
        XCTAssertEqual(try secrets.read(service: "s", account: composed), Data([1]))
        XCTAssertEqual(try secrets.read(service: "s", account: decomposed), Data([2]))
        XCTAssertEqual(try Set(secrets.accounts(service: "s").map { Array($0.utf8) }), [Array(composed.utf8), Array(decomposed.utf8)])

        try secrets.add(Data([3]), service: composed, account: "a")
        XCTAssertEqual(try secrets.accounts(service: decomposed), [])
        XCTAssertNil(try secrets.read(service: decomposed, account: "a"))
        try secrets.remove(service: decomposed, account: "a")
        XCTAssertEqual(try secrets.read(service: composed, account: "a"), Data([3]))
    }

    func testTheSecretIsNotStoredInTheClear() throws {
        let secret = Data("correct horse battery staple".utf8)
        try secrets.add(secret, service: "s", account: "a")
        XCTAssertNil(try Data(contentsOf: XCTUnwrap(files().first)).range(of: secret))
    }

    func testASecretMovedToAnotherAccountDoesNotOpen() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        let file = try XCTUnwrap(files().first)
        var record = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any])
        record["account"] = "b"
        try PropertyListSerialization.data(fromPropertyList: record, format: .binary, options: 0).write(to: file)
        assertThrows(.failed, try secrets.read(service: "s", account: "b"))
    }

    func testADamagedFileIsAnErrorAndNeverMissing() throws {
        try secrets.add(Data([2]), service: "s", account: "b")
        let file = try XCTUnwrap(files().first)
        try secrets.add(Data([1]), service: "s", account: "a")
        let whole = try Data(contentsOf: file)
        for damaged in [Data(), Data("broken".utf8), Data(whole.dropLast())] {
            try damaged.write(to: file)
            assertThrows(.failed, try secrets.read(service: "s", account: "b"))
            assertThrows(.failed, try secrets.accounts(service: "s"))
            assertThrows(.failed, try secrets.add(Data([3]), service: "s", account: "b"))
            assertThrows(.failed, try secrets.replace(Data([3]), service: "s", account: "b"))
            assertThrows(.failed, try secrets.save(Data([3]), service: "s", account: "b"))
            assertThrows(.failed, try secrets.remove(service: "s", account: "b"))
            XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
            XCTAssertTrue(try secrets.replace(Data([1]), service: "s", account: "a"))
            XCTAssertEqual(try files().count, 2)
            XCTAssertEqual(try Data(contentsOf: file), damaged)
        }
        try whole.write(to: file)
        XCTAssertEqual(try secrets.read(service: "s", account: "b"), Data([2]))
    }

    #if os(Windows)
    private func hold(_ file: URL, for time: TimeInterval) throws {
        let held = CreateFileW(Array(file.path.utf16) + [0], GENERIC_READ, 0, nil, DWORD(OPEN_EXISTING), 0, nil)
        let address = UInt(bitPattern: try XCTUnwrap(held == INVALID_HANDLE_VALUE ? nil : held))
        DispatchQueue.global().asyncAfter(deadline: .now() + time) { CloseHandle(HANDLE(bitPattern: address)) }
    }

    func testAFileThatAnotherProgramHoldsForAMomentIsWaitedFor() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        let file = try XCTUnwrap(files().first)
        let time = 0.3
        try hold(file, for: time)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        try hold(file, for: time)
        try secrets.add(Data([2]), service: "s", account: "b")
        try hold(file, for: time)
        XCTAssertNil(try secrets.read(service: "s", account: "c"))
        try hold(file, for: time)
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a", "b"])
    }

    func testAFileThatStaysHeldIsAnErrorAndNeverMissing() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        try hold(XCTUnwrap(files().first), for: 60)
        assertThrows(.failed, try secrets.read(service: "s", account: "a"))
        assertThrows(.failed, try secrets.add(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1)
    }
    #endif

    func testARefusedProtectionKeepsTheOldSecret() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        protection.refuses = true
        assertThrows(.failed, try secrets.replace(Data([2]), service: "s", account: "a"))
        assertThrows(.failed, try secrets.add(Data([2]), service: "s", account: "b"))
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
        XCTAssertEqual(try secrets.accounts(service: "s"), ["a"])
    }

    func testAReplacementThatCannotBeWrittenKeepsTheOldSecret() throws {
        try secrets.add(Data([1]), service: "s", account: "a")
        let file = try XCTUnwrap(files().first)
        let aside = file.appendingPathExtension("aside")
        protection.beforeWriting = {
            try FileManager.default.moveItem(at: file, to: aside)
            try FileManager.default.createDirectory(at: file.appendingPathComponent("inside"), withIntermediateDirectories: true)
        }
        assertThrows(.failed, try secrets.replace(Data([2]), service: "s", account: "a"))
        XCTAssertEqual(Set(try files().map(\.lastPathComponent)), [file.lastPathComponent, aside.lastPathComponent])
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: aside, to: file)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([1]))
    }

    func testRemovingByPrefixLeavesSimilarNamesAlone() throws {
        XCTAssertEqual(try secrets.services(prefix: ""), [])
        for service in ["org.telegram.ton-wallet.b", "org.telegram.ton-wallet.a", "org.telegram.ton-walletx.a", "org.telegram.ton-wallet"] {
            try secrets.add(Data([1]), service: service, account: "1")
            try secrets.add(Data([2]), service: service, account: "2")
        }
        XCTAssertEqual(try secrets.services(prefix: "org.telegram.ton-wallet."), ["org.telegram.ton-wallet.a", "org.telegram.ton-wallet.b"])
        try secrets.removeAll(servicePrefix: "org.telegram.ton-wallet.")
        XCTAssertEqual(try secrets.services(prefix: ""), ["org.telegram.ton-wallet", "org.telegram.ton-walletx.a"])
        XCTAssertEqual(try files().count, 4)
    }

    func testADamagedFileIsNotReportedAsRemoved() throws {
        try secrets.add(Data([1]), service: "org.telegram.ton-wallet.a", account: "1")
        try Data("broken".utf8).write(to: folder.appendingPathComponent("0.secret"))
        assertThrows(.failed, try secrets.services(prefix: "org.telegram.ton-wallet."))
        assertThrows(.failed, try secrets.removeAll(servicePrefix: "org.telegram.ton-wallet."))
        XCTAssertEqual(try files().count, 2)
    }
}
