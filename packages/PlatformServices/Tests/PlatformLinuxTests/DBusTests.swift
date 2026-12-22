import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class DBusTests: XCTestCase {
    private let sample: [DBusValue] = [
        .byte(7), .bool(true), .int16(-2), .uint16(3), .int32(-4), .uint32(5), .int64(-6), .uint64(7), .double(1.5), .string("Отчёт №1"),
        .objectPath("/a/b"), .signature("a{sv}"), .array(of: "t", []), .array(of: "ay", [.array(of: "y", [.byte(1), .byte(2)])]),
        .structure([.byte(1), .structure([.string("x"), .uint64(9)])]), .dictionary(["b": .bool(false), "a": .variant(.array(of: "s", [.string("z")]))])
    ]

    func testEveryTypeSurvivesARoundTrip() throws {
        var message = DBusMessage(.signal)
        message.serial = 9
        message.path = "/org/example"
        message.interface = "org.example.Test"
        message.member = "Changed"
        message.sender = ":1.4"
        message.body = sample
        let bytes = message.encoded()
        XCTAssertEqual(try DBusMessage.length(bytes), bytes.count)
        XCTAssertEqual(try DBusMessage.decoded(bytes), message)
    }

    func testEncodingMatchesTheSpecification() {
        var message = DBusMessage(.reply)
        message.serial = 1
        message.replySerial = 2
        message.expectsReply = false
        message.body = [.string("hi")]
        XCTAssertEqual(message.encoded(), [108, 2, 1, 1, 7, 0, 0, 0, 1, 0, 0, 0, 15, 0, 0, 0, 5, 1, 117, 0, 2, 0, 0, 0, 8, 1, 103, 0, 1, 115, 0, 0,
                                           2, 0, 0, 0, 104, 105, 0])
    }

    func testBigEndianMessagesAreRead() throws {
        let bytes: [UInt8] = [66, 2, 1, 1, 0, 0, 0, 7, 0, 0, 0, 1, 0, 0, 0, 15, 5, 1, 117, 0, 0, 0, 0, 2, 8, 1, 103, 0, 1, 115, 0, 0, 0, 0, 0, 2, 104, 105, 0]
        let message = try XCTUnwrap(try DBusMessage.decoded(bytes))
        XCTAssertEqual(message.replySerial, 2)
        XCTAssertEqual(message.body, [.string("hi")])
    }

    func testDamagedMessagesAreRejected() throws {
        var message = DBusMessage(.signal)
        message.path = "/a"
        message.body = sample
        let bytes = message.encoded()
        for count in 16..<bytes.count { XCTAssertThrowsError(try DBusMessage.decoded(Array(bytes[..<count])), "\(count)") }
        for index in bytes.indices {
            var damaged = bytes
            damaged[index] ^= 0xff
            _ = try? DBusMessage.decoded(damaged)
        }
        XCTAssertNil(try DBusMessage.length(Array(bytes[..<15])))
        XCTAssertThrowsError(try DBusMessage.length([108, 1, 0, 1, 255, 255, 255, 255, 1, 0, 0, 0, 0, 0, 0, 0]))
        XCTAssertThrowsError(try DBusMessage.length([UInt8](repeating: 0, count: 16)))
        var reader = DBusReader([UInt8](repeating: 0, count: 64), bigEndian: false)
        XCTAssertThrowsError(try reader.values(String(repeating: "(", count: 200)))
        for signature in ["a", "(", "()", "{s", "z", "a{s"] { XCTAssertThrowsError(try reader.values(signature), signature) }
    }

    func testPortalArguments() {
        let request = PortalFileChooserRequest(open: PlatformOpenPanelRequest(allowedFileExtensions: ["txt"], directoryURL: URL(fileURLWithPath: "/a", isDirectory: true)),
                                               host: .modal, token: "t")
        let arguments = request.arguments
        XCTAssertEqual(arguments.map(\.signature), ["s", "s", "a{sv}"])
        XCTAssertEqual(arguments[2]["current_folder"], .array(of: "y", [.byte(47), .byte(97), .byte(0)]))
        XCTAssertEqual(arguments[2]["filters"]?.signature, "a(sa(us))")
        XCTAssertEqual(arguments[2]["multiple"], .bool(false))
    }

    #if !os(Windows)
    func testBusAddresses() {
        XCTAssertEqual(DBusConnection.paths("tcp:host=a;unix:guid=1,path=/run/a%20b;unix:abstract=/tmp/x,guid=2"), ["/run/a b", "\0/tmp/x"])
        XCTAssertThrowsError(try DBusConnection(address: "unix:path=/missing/bus")) { XCTAssertEqual($0 as? DBusError, .unavailable) }
        XCTAssertThrowsError(try DBusConnection(environment: [:])) { XCTAssertEqual($0 as? DBusError, .unavailable) }
    }
    #endif

    #if os(Linux)
    func testCallsSignalsAndLossOnARealBus() throws {
        let daemon = try BusDaemon()
        defer { daemon.stop() }
        let connection = try DBusConnection(address: daemon.address)
        XCTAssertTrue(connection.uniqueName.hasPrefix(":"))
        XCTAssertEqual(try call(connection, "GetNameOwner", [.string("org.freedesktop.DBus")]).get(), [.string("org.freedesktop.DBus")])
        XCTAssertEqual(call(connection, "Missing"), .failure(.remote(name: "org.freedesktop.DBus.Error.UnknownMethod")))

        let lost = expectation(description: "service lost")
        let observation = connection.observeLoss(of: "org.example.Service") { lost.fulfill() }
        var service: DBusConnection? = try DBusConnection(address: daemon.address)
        XCTAssertEqual(try call(try XCTUnwrap(service), "RequestName", [.string("org.example.Service"), .uint32(0)]).get(), [.uint32(1)])
        let answered = expectation(description: "peer answered")
        connection.call("org.example.Service", path: "/", interface: "org.example.Test", member: "Anything") { result in
            XCTAssertEqual(result, .failure(.remote(name: "org.freedesktop.DBus.Error.UnknownMethod")))
            answered.fulfill()
        }
        wait(for: [answered], timeout: 10)
        service = nil
        wait(for: [lost], timeout: 10)
        observation.cancel()

        let stopped = expectation(description: "bus lost")
        let bus = connection.observeLoss(of: "org.example.Service") { stopped.fulfill() }
        daemon.stop()
        wait(for: [stopped], timeout: 10)
        bus.cancel()
        XCTAssertEqual(call(connection, "GetId"), .failure(.disconnected))
    }

    private func call(_ connection: DBusConnection, _ member: String, _ body: [DBusValue] = []) -> Result<[DBusValue], DBusError> {
        var result: Result<[DBusValue], DBusError> = .failure(.malformed)
        let replied = expectation(description: member)
        connection.call("org.freedesktop.DBus", path: "/org/freedesktop/DBus", interface: "org.freedesktop.DBus", member: member, body) {
            result = $0
            replied.fulfill()
        }
        wait(for: [replied], timeout: 10)
        return result
    }
    #endif
}

#if os(Linux)
final class BusDaemon {
    let address: String
    private let process = Process()

    init() throws {
        process.executableURL = URL(fileURLWithPath: "/usr/bin/dbus-daemon")
        process.arguments = ["--session", "--nofork", "--print-address"]
        let output = Pipe()
        process.standardOutput = output
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/dbus-daemon") else { throw XCTSkip("dbus-daemon is not installed") }
        try process.run()
        address = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func stop() {
        guard process.isRunning else { return }
        process.terminate()
        process.waitUntilExit()
    }
}
#endif
