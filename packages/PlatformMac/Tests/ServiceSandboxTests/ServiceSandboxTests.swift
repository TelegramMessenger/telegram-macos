import Foundation
import XCTest
@testable import ServiceSandbox

final class ServiceSandboxTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("service-sandbox-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try FileManager.default.removeItem(at: root)
    }

    private func closeRoot() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: root.path)
    }

    func testThisProcessIsNotSandboxed() {
        XCTAssertFalse(ServiceSandbox.isActive)
    }

    func testEveryConditionIsNeeded() throws {
        try closeRoot()
        XCTAssertTrue(ServiceSandbox.isConfined(entitled: true, container: "org.telegram.helper", home: root.path))
        XCTAssertFalse(ServiceSandbox.isConfined(entitled: false, container: "org.telegram.helper", home: root.path))
        XCTAssertFalse(ServiceSandbox.isConfined(entitled: true, container: nil, home: root.path))
        XCTAssertFalse(ServiceSandbox.isConfined(entitled: true, container: "", home: root.path))
        XCTAssertFalse(ServiceSandbox.isConfined(entitled: true, container: "org.telegram.helper", home: nil))
    }

    func testAHomeFolderThatOpensMeansNoSandbox() {
        XCTAssertFalse(ServiceSandbox.isConfined(entitled: true, container: "org.telegram.helper", home: root.path))
    }

    func testAMissingHomeFolderProvesNothing() {
        XCTAssertFalse(ServiceSandbox.isConfined(entitled: true, container: "org.telegram.helper", home: root.appendingPathComponent("missing").path))
    }
}
