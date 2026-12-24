import Foundation
import LoomCore
import XCTest
@testable import LoomPluginsCore

final class PluginSocketLimitTests: XCTestCase {
    private final class Transport: LoomPluginSocketTransport {
        final class Connection: LoomPluginSocketConnection {
            let events: (LoomPluginSocketEvent) -> Void
            var sent: [LoomPluginSocketFrame] = []
            var finished: [(Bool) -> Void] = []
            var closedWith: Int?

            init(_ events: @escaping (LoomPluginSocketEvent) -> Void) { self.events = events }

            func send(_ frame: LoomPluginSocketFrame, complete: @escaping (Bool) -> Void) { sent.append(frame); finished.append(complete) }
            func close(code: Int) { closedWith = code }
        }

        var connections: [Connection] = []

        func connect(_ url: URL, events: @escaping (LoomPluginSocketEvent) -> Void) -> LoomPluginSocketConnection {
            let connection = Connection(events)
            connections.append(connection)
            return connection
        }
    }

    private let transport = Transport()
    private lazy var hub = LoomPluginSockets(transport: transport)
    private var now: TimeInterval = 100
    private var allowed = true
    private var last = Value.null

    private func open() throws -> (socket: LoomPluginSocket, connection: Transport.Connection) {
        hub.uptime = { [unowned self] in now }
        hub.retryDelay = { _ in 30 }
        let socket = LoomPluginSocket(hub: hub, owner: self, pluginID: "org.example.socket", name: "room", url: LoomPluginSocketURL.url("wss://chat.example.com/"),
                                      json: false, allowed: { [unowned self] in allowed }, emit: { [unowned self] in last = $0 })
        hub.add(socket)
        socket.start()
        addTeardownBlock { socket.stop() }
        let connection = try XCTUnwrap(transport.connections.last)
        connection.events(.opened)
        XCTAssertEqual(socket.state, .open)
        return (socket, connection)
    }

    private var reason: String? {
        guard case let .record(fields) = last else { return nil }
        return fields["reason"]?.asString
    }

    func testAFrameOverTheLimitClosesTheSocket() throws {
        let limit = LoomPluginSocketLimits.incomingBytes
        for (frame, accepted) in [(LoomPluginSocketFrame.text(String(repeating: "a", count: limit)), true), (.text(String(repeating: "a", count: limit + 1)), false),
                                  (.binary(Data(count: limit)), true), (.binary(Data(count: limit + 1)), false), (.text(String(repeating: "é", count: limit / 2 + 1)), false)] {
            let (socket, connection) = try open()
            connection.events(.received(frame))
            XCTAssertEqual(socket.state, accepted ? .open : .connecting)
            XCTAssertEqual(connection.closedWith, accepted ? nil : 1009)
            XCTAssertEqual(reason, accepted ? "" : "tooLarge")
        }
    }

    func testTooManyFramesInOneSecondCloseTheSocket() throws {
        let (socket, connection) = try open()
        for _ in 0..<2 {
            for _ in 0..<LoomPluginSocketLimits.receivesPerSecond { connection.events(.received(.text("a"))) }
            XCTAssertEqual(socket.state, .open)
            now += 1
        }
        for _ in 0...LoomPluginSocketLimits.receivesPerSecond { connection.events(.received(.text("a"))) }
        XCTAssertEqual(connection.closedWith, 1008)
        XCTAssertEqual(reason, "flood")
    }

    func testOutgoingLimits() throws {
        let (socket, connection) = try open()
        func send(_ bytes: Int) -> Bool {
            let count = connection.sent.count
            socket.send(.string(String(repeating: "a", count: bytes))) { _ in }
            return connection.sent.count > count
        }
        let limit = LoomPluginSocketLimits.outgoingBytes
        XCTAssertFalse(send(limit + 1))
        XCTAssertFalse(send(0))
        for _ in 0..<LoomPluginSocketLimits.sendBytesPerSecond / limit { XCTAssertTrue(send(limit)) }
        XCTAssertFalse(send(1), "bytes in one second")
        now += 1
        for _ in 0..<LoomPluginSocketLimits.sendBytesPerSecond / limit { XCTAssertTrue(send(limit)) }
        now += 1
        XCTAssertFalse(send(1), "bytes that wait")
        connection.finished.forEach { $0(true) }
        for _ in 0..<LoomPluginSocketLimits.sendsPerSecond { XCTAssertTrue(send(1)) }
        XCTAssertFalse(send(1), "frames in one second")
    }

    func testARevokedGrantStopsSendingAndReconnecting() throws {
        let (socket, connection) = try open()
        allowed = false
        var sent: Bool?
        socket.send(.string("a")) { sent = $0 }
        XCTAssertEqual(sent, false)
        XCTAssertTrue(connection.sent.isEmpty)
        socket.pause()
        socket.resume()
        XCTAssertEqual(transport.connections.count, 1)
        XCTAssertEqual(reason, "denied")
        XCTAssertFalse(socket.holdsSlot)
    }

    func testAPolicyCloseIsNotRetried() throws {
        let (socket, connection) = try open()
        connection.events(.closed(code: 1008, reason: "policy"))
        XCTAssertEqual(socket.state, .closed)
        XCTAssertFalse(socket.holdsSlot)
    }
}
