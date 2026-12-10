import Foundation
import Network
import XCTest
@testable import LoomPlugins

@available(macOS 10.15, *)
final class LocalWebSocketServer {
    private let listener: NWListener
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "LocalWebSocketServer")
    private(set) var port: UInt16 = 0

    init() throws {
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters, on: .any)
    }

    func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        listener.stateUpdateHandler = { state in
            if case .ready = state { ready.signal() }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.connections.append(connection)
            connection.start(queue: self.queue)
            self.receive(connection)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, let port = listener.port?.rawValue else { return false }
        self.port = port
        return true
    }

    func stop() {
        listener.cancel()
        for connection in connections { connection.cancel() }
    }

    private func receive(_ connection: NWConnection) {
        connection.receiveMessage { [weak self] data, context, _, error in
            guard let self, error == nil, let data,
                  let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata else { return }
            if metadata.opcode == .text, let text = String(data: data, encoding: .utf8) {
                switch text {
                case "big": self.send(connection, .text, Data(String(repeating: "x", count: LoomPluginSocketLimits.incomingBytes + 16).utf8))
                case "bin": self.send(connection, .binary, Data([1, 2, 3]))
                case "bye":
                    let close = NWProtocolWebSocket.Metadata(opcode: .close)
                    close.closeCode = .applicationCode(4001)
                    connection.send(content: Data(), contentContext: .init(identifier: "close", metadata: [close]), isComplete: true, completion: .idempotent)
                default: self.send(connection, .text, Data(("echo:" + text).utf8))
                }
            }
            self.receive(connection)
        }
    }

    private func send(_ connection: NWConnection, _ opcode: NWProtocolWebSocket.Opcode, _ data: Data) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: opcode)
        connection.send(content: data, contentContext: .init(identifier: "frame", metadata: [metadata]), isComplete: true, completion: .idempotent)
    }
}

final class PluginSocketTransportTests: XCTestCase {
    private func pump(seconds: TimeInterval = 5, until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
    }

    func testURLSessionTransportTalksToARealWebSocketServer() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("URLSessionWebSocketTask needs macOS 10.15") }
        let server = try LocalWebSocketServer()
        XCTAssertTrue(server.start())
        defer { server.stop() }
        let url = try XCTUnwrap(URL(string: "ws://127.0.0.1:\(server.port)/room"))
        var events: [LoomPluginSocketEvent] = []
        let transport = LoomPluginSocketURLSession()
        let connection = transport.connect(url) { events.append($0) }
        pump { events.contains(.opened) }
        XCTAssertEqual(events.first, .opened)
        var sent: Bool?
        connection.send(.text("hello")) { sent = $0 }
        pump { events.contains(.received(.text("echo:hello"))) }
        XCTAssertEqual(sent, true)
        XCTAssertTrue(events.contains(.received(.text("echo:hello"))))
        connection.send(.text("bin")) { _ in }
        pump { events.contains(.received(.binary(Data([1, 2, 3])))) }
        XCTAssertTrue(events.contains(.received(.binary(Data([1, 2, 3])))))
        connection.send(.text("bye")) { _ in }
        pump { events.contains { if case .closed = $0 { return true }; return false } }
        guard case let .closed(code, reason)? = events.last else { return XCTFail("the server's close reaches the socket: \(events)") }
        XCTAssertEqual(code, 4001)
        XCTAssertEqual(reason, "server")
    }

    func testURLSessionTransportCutsOversizedMessages() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("URLSessionWebSocketTask needs macOS 10.15") }
        let server = try LocalWebSocketServer()
        XCTAssertTrue(server.start())
        defer { server.stop() }
        let url = try XCTUnwrap(URL(string: "ws://127.0.0.1:\(server.port)/"))
        var events: [LoomPluginSocketEvent] = []
        let connection = LoomPluginSocketURLSession().connect(url) { events.append($0) }
        pump { events.contains(.opened) }
        connection.send(.text("big")) { _ in }
        pump { events.contains { if case .closed = $0 { return true }; return false } }
        XCTAssertFalse(events.contains { if case let .received(frame) = $0 { return frame.byteCount > LoomPluginSocketLimits.incomingBytes }; return false })
        guard case let .closed(_, reason)? = events.last else { return XCTFail("an oversized message closes the connection: \(events)") }
        XCTAssertEqual(reason, "tooLarge")
        connection.close(code: 1000)
    }

    func testClosingStopsEvents() throws {
        guard #available(macOS 10.15, *) else { throw XCTSkip("URLSessionWebSocketTask needs macOS 10.15") }
        let server = try LocalWebSocketServer()
        XCTAssertTrue(server.start())
        defer { server.stop() }
        let url = try XCTUnwrap(URL(string: "ws://127.0.0.1:\(server.port)/"))
        var events: [LoomPluginSocketEvent] = []
        let connection = LoomPluginSocketURLSession().connect(url) { events.append($0) }
        pump { events.contains(.opened) }
        connection.close(code: 1000)
        var sent: Bool?
        connection.send(.text("hello")) { sent = $0 }
        pump(seconds: 0.3) { false }
        XCTAssertEqual(events, [.opened], "nothing is delivered after the plugin closes the socket")
        XCTAssertEqual(sent, false)
    }
}
