import Foundation
import TelegramContext
import XCTest

final class ProfileDataFormatTests: XCTestCase {
    private var directory: String!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("data-format-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: directory)
    }

    private var marker: String { (directory as NSString).appendingPathComponent(".data-format") }

    func testAMissingMarkerAllowsEveryBuild() {
        XCTAssertEqual(ProfileDataFormat.markerName, ".data-format")
        XCTAssertNil(readProfileDataFormat(rootPath: directory))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed)
        XCTAssertEqual(profileDataAccess(rootPath: directory + "/missing"), .allowed)
    }

    func testTheMarkerIsWrittenAtomicallyAndNeverLowered() throws {
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(readProfileDataFormat(rootPath: directory), ProfileDataFormat.current)
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory, format: ProfileDataFormat.current + 2))
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(readProfileDataFormat(rootPath: directory), ProfileDataFormat.current + 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory), [".data-format"])
        XCTAssertEqual(try String(contentsOfFile: marker, encoding: .utf8), "\(ProfileDataFormat.current + 2)\n")
        #if !os(Windows)
        let permissions = try FileManager.default.attributesOfItem(atPath: marker)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
        #endif
        XCTAssertFalse(recordProfileDataFormat(rootPath: directory, format: 0))
    }

    func testOnlyANewerDataFormatIsRefused() {
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed)
        XCTAssertEqual(profileDataAccess(rootPath: directory, supported: ProfileDataFormat.current + 1), .allowed)
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory, format: ProfileDataFormat.current + 1))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .newerFormat(ProfileDataFormat.current + 1))
        XCTAssertEqual(profileDataAccess(rootPath: directory, supported: ProfileDataFormat.current + 1), .allowed)
    }

    func testAnOlderBuildWithTheSameFormatStillOpensTheProfile() {
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        for _ in 0 ..< 3 {
            XCTAssertEqual(profileDataAccess(rootPath: directory, supported: ProfileDataFormat.current), .allowed)
        }
    }

    func testAnUnreadableMarkerDoesNotLockTheProfileAndIsReplaced() throws {
        for contents in ["", "abc", "-5", "2x", "1.2", "283566.4", String(repeating: "9", count: 80)] {
            try Data(contents.utf8).write(to: URL(fileURLWithPath: marker))
            XCTAssertNil(readProfileDataFormat(rootPath: directory), contents)
            XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed, contents)
        }
        try FileManager.default.removeItem(atPath: marker)
        let target = (directory as NSString).appendingPathComponent("elsewhere")
        try Data("999999\n".utf8).write(to: URL(fileURLWithPath: target))
        guard (try? FileManager.default.createSymbolicLink(atPath: marker, withDestinationPath: target)) != nil else { throw XCTSkip("No symbolic links here") }
        XCTAssertNil(readProfileDataFormat(rootPath: directory))
        XCTAssertEqual(profileDataAccess(rootPath: directory), .allowed)
        XCTAssertTrue(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(readProfileDataFormat(rootPath: directory), ProfileDataFormat.current)
        XCTAssertEqual(try String(contentsOfFile: target, encoding: .utf8), "999999\n")
    }

    #if !os(Windows)
    func testAFifoMarkerDoesNotBlockLaunch() throws {
        XCTAssertEqual(mkfifo(marker, 0o600), 0)
        let finished = expectation(description: "fifo marker read returns")
        DispatchQueue.global().async {
            XCTAssertNil(readProfileDataFormat(rootPath: self.directory))
            XCTAssertEqual(profileDataAccess(rootPath: self.directory), .allowed)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 5)
    }
    #endif

    func testAMarkerThatCannotBeWrittenIsReported() throws {
        XCTAssertFalse(recordProfileDataFormat(rootPath: directory + "/missing"))
        try FileManager.default.createDirectory(atPath: marker, withIntermediateDirectories: false)
        XCTAssertFalse(recordProfileDataFormat(rootPath: directory))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory), [".data-format"])
    }
}
