#if os(Linux)
import Foundation
@testable import PlatformLinux
import XCTest

final class SecurityKeyDevicesTests: XCTestCase {
    private let key: [UInt8] = [
        0x06, 0xd0, 0xf1, 0x09, 0x01, 0xa1, 0x01, 0x09, 0x20, 0x15, 0x00, 0x26, 0xff, 0x00, 0x75, 0x08, 0x95, 0x40, 0x81, 0x02, 0x09, 0x21, 0x15, 0x00, 0x26, 0xff, 0x00, 0x75, 0x08, 0x95, 0x40, 0x91, 0x02, 0xc0,
    ]
    private let keyboard: [UInt8] = [
        0x05, 0x01, 0x09, 0x06, 0xa1, 0x01, 0x05, 0x07, 0x19, 0xe0, 0x29, 0xe7, 0x15, 0x00, 0x25, 0x01, 0x75, 0x01, 0x95, 0x08, 0x81, 0x02, 0x95, 0x01, 0x75, 0x08, 0x81, 0x01, 0xc0,
    ]
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("dev"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    private var devices: SecurityKeyDevices { SecurityKeyDevices(system: folder.appendingPathComponent("class"), devices: folder.appendingPathComponent("dev")) }

    private func add(_ name: String, _ descriptor: [UInt8]) throws {
        let device = folder.appendingPathComponent("class/\(name)/device")
        try FileManager.default.createDirectory(at: device, withIntermediateDirectories: true)
        try Data(descriptor).write(to: device.appendingPathComponent("report_descriptor"))
    }

    func testRecognizesAKeyByItsReportDescriptor() {
        XCTAssertTrue(SecurityKeyDevices.isSecurityKey(reportDescriptor: key))
        XCTAssertTrue(SecurityKeyDevices.isSecurityKey(reportDescriptor: keyboard + key))
        XCTAssertTrue(SecurityKeyDevices.isSecurityKey(reportDescriptor: [0x05, 0x01, 0x0b, 0x01, 0x00, 0xd0, 0xf1, 0xa1, 0x01]))
        XCTAssertTrue(SecurityKeyDevices.isSecurityKey(reportDescriptor: [0xfe, 0x03, 0x10, 0x05, 0x01, 0x06] + key))
        XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: keyboard))
        XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: []))
        XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: [0xfe] + key))
        XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: [0xfe, 0xff] + key))
        XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: [0x06, 0xd0, 0xf1, 0x05, 0x01, 0x09, 0x01]))
        XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: [0x07, 0xd0, 0xf1, 0x00, 0x00, 0x09, 0x01]))
        for count in 0 ..< 5 { XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: Array(key.prefix(count)))) }
        for index in 0 ..< 5 {
            for bit in 0 ..< 8 {
                var changed = key
                changed[index] ^= 1 << UInt8(bit)
                XCTAssertFalse(SecurityKeyDevices.isSecurityKey(reportDescriptor: changed))
            }
        }
    }

    func testListsTheKeysOfTheSystem() throws {
        XCTAssertEqual(devices.names(), [])
        try add("hidraw0", keyboard)
        try add("hidraw12", key)
        try add("hidraw3", key)
        try add("other", key)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("class/hidraw4"), withIntermediateDirectories: true)
        XCTAssertEqual(devices.names(), ["hidraw12", "hidraw3"])
    }

    func testIsReachableOnlyWithTheDeviceFiles() throws {
        XCTAssertFalse(devices.isReachable())
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("class"), withIntermediateDirectories: true)
        XCTAssertTrue(devices.isReachable())
        try add("hidraw0", keyboard)
        try add("hidraw1", key)
        XCTAssertFalse(devices.isReachable())
        XCTAssertTrue(FileManager.default.createFile(atPath: folder.appendingPathComponent("dev/hidraw0").path, contents: nil))
        XCTAssertTrue(devices.isReachable())
    }

    func testOpensTheDeviceFileAndPutsAReportNumberFirst() throws {
        let file = folder.appendingPathComponent("dev/hidraw3"), report = [UInt8](1 ... 64)
        XCTAssertThrowsError(try devices.connect("hidraw3")) { XCTAssertEqual($0 as? SecurityKeyFailure, .removed) }
        XCTAssertTrue(FileManager.default.createFile(atPath: file.path, contents: nil))
        let connection = try devices.connect("hidraw3")
        try connection.send(report)
        XCTAssertEqual([UInt8](try Data(contentsOf: file)), [0] + report)
        XCTAssertThrowsError(try connection.receive(for: 0)) { XCTAssertEqual($0 as? SecurityKeyFailure, .removed) }
        XCTAssertEqual([UInt8](try XCTUnwrap(devices.connect("hidraw3").receive(for: 0))), [0] + report.dropLast())
        guard geteuid() != 0 else { return }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertThrowsError(try devices.connect("hidraw3")) { XCTAssertEqual($0 as? SecurityKeyFailure, .noAccess) }
    }
}
#endif
