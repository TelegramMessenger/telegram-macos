import Foundation
import PasscodeCore
import XCTest
@testable import TelegramStart

final class SecretsFolderTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("secrets-\(UUID().uuidString)", isDirectory: true)
    private lazy var file = SecretsFolder(folder: folder)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func entries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testOnlyTheNewestStateStaysOnTheDisk() throws {
        let secrets = SecretsFile(file: file)
        try secrets.save(Data([1]), service: "s", account: "a")
        let first = try file.contents()
        try Data([7]).write(to: folder.appendingPathComponent("wallet.secrets.writing-interrupted"))
        try secrets.save(Data([2]), service: "s", account: "a")
        XCTAssertNotEqual(try file.contents(), first)
        XCTAssertEqual(try secrets.read(service: "s", account: "a"), Data([2]))
        XCTAssertEqual(try entries(), ["wallet.secrets", "wallet.secrets.lock"])
        try secrets.erase()
        XCTAssertEqual(try entries(), ["wallet.secrets.lock"])
    }

    func testALinkInPlaceOfTheFileIsAnError() throws {
        #if !os(Windows)
        let other = folder.appendingPathComponent("other")
        try Data([1]).write(to: other)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("wallet.secrets"), withDestinationURL: other)
        XCTAssertThrowsError(try file.contents())
        XCTAssertThrowsError(try file.save(Data([2])))
        XCTAssertEqual(try Data(contentsOf: other), Data([1]))
        #endif
    }
}
