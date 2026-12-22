#if !os(Windows)
import Foundation
import PlatformServices
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// A client connection to a message bus over a Unix socket. Replies and signals arrive on the connection's own thread.
public final class DBusConnection {
    public let uniqueName: String
    private let link: DBusLink

    public convenience init(environment: [String: String] = ProcessInfo.processInfo.environment) throws {
        let address = environment["DBUS_SESSION_BUS_ADDRESS"] ?? environment["XDG_RUNTIME_DIR"].map { "unix:path=\($0)/bus" }
        guard let address = address else { throw DBusError.unavailable }
        try self.init(address: address)
    }

    public init(address: String) throws {
        guard let socket = Self.paths(address).lazy.compactMap(DBusLink.connect).first else { throw DBusError.unavailable }
        link = DBusLink(socket)
        do {
            uniqueName = try link.handshake()
        } catch {
            link.closeSocket()
            throw error
        }
        let link = self.link
        let thread = Thread { link.run() }
        thread.name = "org.telegram.dbus"
        thread.start()
    }

    deinit { link.stop() }

    public func call(_ destination: String, path: String, interface: String, member: String, _ body: [DBusValue] = [],
                     reply: ((Result<[DBusValue], DBusError>) -> Void)? = nil) {
        var message = DBusMessage(.call)
        message.destination = destination
        message.path = path
        message.interface = interface
        message.member = member
        message.body = body
        message.expectsReply = reply != nil
        link.send(message, reply: reply)
    }

    public func observe(sender: String, path: String, interface: String, member: String, _ handler: @escaping ([DBusValue]) -> Void) -> PlatformObservation {
        let rule = "type='signal',sender='\(sender)',path='\(path)',interface='\(interface)',member='\(member)'"
        let id = link.add(DBusLink.Listener(path: path, interface: interface, member: member, handler: handler))
        call("org.freedesktop.DBus", path: "/org/freedesktop/DBus", interface: "org.freedesktop.DBus", member: "AddMatch", [.string(rule)])
        return PlatformBlockObservation { [weak self] in
            guard let self = self else { return }
            self.link.remove(id)
            self.call("org.freedesktop.DBus", path: "/org/freedesktop/DBus", interface: "org.freedesktop.DBus", member: "RemoveMatch", [.string(rule)])
        }
    }

    public var observationCount: Int { link.observationCount }

    /// Reports each time the owner of a bus name goes away or is replaced, and the loss of the bus itself.
    public func observeLoss(of name: String, _ handler: @escaping () -> Void) -> PlatformObservation {
        let owner = observe(sender: "org.freedesktop.DBus", path: "/org/freedesktop/DBus", interface: "org.freedesktop.DBus", member: "NameOwnerChanged") { body in
            if body.count == 3, body[0].text == name, body[1].text?.isEmpty == false { handler() }
        }
        let id = link.addDisconnect(handler)
        return PlatformBlockObservation { [weak self] in
            owner.cancel()
            self?.link.remove(id)
        }
    }

    static func paths(_ address: String) -> [String] {
        address.split(separator: ";").compactMap { entry in
            guard entry.hasPrefix("unix:") else { return nil }
            for pair in entry.dropFirst(5).split(separator: ",") {
                if pair.hasPrefix("path=") { return pair.dropFirst(5).removingPercentEncoding }
                if pair.hasPrefix("abstract=") { return pair.dropFirst(9).removingPercentEncoding.map { "\0" + $0 } }
            }
            return nil
        }
    }
}

final class DBusLink {
    struct Listener {
        let path: String
        let interface: String
        let member: String
        let handler: ([DBusValue]) -> Void
    }

    private let socket: Int32
    private let lock = NSLock()
    private let writing = NSLock()
    private var isOpen = true
    private var serial: UInt32 = 0
    private var lastID = 0
    private var replies: [UInt32: (Result<[DBusValue], DBusError>) -> Void] = [:]
    private var listeners: [Int: Listener] = [:]
    private var disconnects: [Int: () -> Void] = [:]
    private var buffer: [UInt8] = []

    init(_ socket: Int32) { self.socket = socket }

    static func connect(_ path: String) -> Int32? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let isAbstract = bytes.first == 0
        guard !bytes.isEmpty, bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let descriptor = PlatformSocket.make()
        guard descriptor >= 0 else { return nil }
        let length = socklen_t(MemoryLayout<sockaddr_un>.offset(of: \.sun_path)! + bytes.count + (isAbstract ? 0 : 1))
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { PlatformSocket.connect(descriptor, $0, length) }
        }
        guard connected == 0 else {
            close(descriptor)
            return nil
        }
        return descriptor
    }

    func handshake() throws -> String {
        let user = String(getuid()).utf8.map { String(format: "%02x", $0) }.joined()
        guard write([0] + Array("AUTH EXTERNAL \(user)\r\n".utf8)), try line().hasPrefix("OK "), write(Array("BEGIN\r\n".utf8)) else {
            throw DBusError.unavailable
        }
        var hello = DBusMessage(.call)
        hello.destination = "org.freedesktop.DBus"
        hello.path = "/org/freedesktop/DBus"
        hello.interface = "org.freedesktop.DBus"
        hello.member = "Hello"
        var name: String?
        send(hello) { name = (try? $0.get())?.first?.text }
        while name == nil {
            guard let message = try next() else { throw DBusError.disconnected }
            if message.kind == .error { throw DBusError.unavailable }
            receive(message)
        }
        guard let name = name else { throw DBusError.unavailable }
        return name
    }

    func run() {
        while let message = try? next() { receive(message) }
        lock.lock()
        isOpen = false
        let replies = self.replies.sorted { $0.key < $1.key }.map(\.value)
        let disconnects = self.disconnects.sorted { $0.key < $1.key }.map(\.value)
        self.replies = [:]
        self.listeners = [:]
        self.disconnects = [:]
        lock.unlock()
        replies.forEach { $0(.failure(.disconnected)) }
        disconnects.forEach { $0() }
        writing.withLock { closeSocket() }
    }

    func stop() {
        lock.withLock {
            if isOpen { _ = shutdown(socket, Int32(SHUT_RDWR)) }
            isOpen = false
        }
    }

    func closeSocket() { close(socket) }

    func send(_ message: DBusMessage, reply: ((Result<[DBusValue], DBusError>) -> Void)? = nil) {
        var message = message
        let sent: Bool = writing.withLock {
            let ready: Bool = lock.withLock {
                guard isOpen else { return false }
                serial = serial == .max ? 1 : serial + 1
                message.serial = serial
                replies[serial] = reply
                return true
            }
            // A failed write leaves the reply in place; the reader reports the lost connection.
            if ready, !write(message.encoded()) { _ = shutdown(socket, Int32(SHUT_RDWR)) }
            return ready
        }
        if !sent { reply?(.failure(.disconnected)) }
    }

    var observationCount: Int { lock.withLock { listeners.count + disconnects.count } }

    func add(_ listener: Listener) -> Int {
        lock.withLock {
            lastID += 1
            if isOpen { listeners[lastID] = listener }
            return lastID
        }
    }

    func addDisconnect(_ handler: @escaping () -> Void) -> Int {
        let (id, isOpen): (Int, Bool) = lock.withLock {
            lastID += 1
            if self.isOpen { disconnects[lastID] = handler }
            return (lastID, self.isOpen)
        }
        if !isOpen { handler() }
        return id
    }

    func remove(_ id: Int) {
        lock.withLock {
            listeners[id] = nil
            disconnects[id] = nil
        }
    }

    private func receive(_ message: DBusMessage) {
        switch message.kind {
        case .reply, .error:
            let reply = lock.withLock { message.replySerial.flatMap { replies.removeValue(forKey: $0) } }
            reply?(message.kind == .reply ? .success(message.body) : .failure(.remote(name: message.errorName ?? "")))
        case .signal:
            let matching = lock.withLock {
                listeners.sorted { $0.key < $1.key }.map(\.value).filter {
                    $0.path == message.path && $0.interface == message.interface && $0.member == message.member
                }
            }
            matching.forEach { $0.handler(message.body) }
        case .call:
            guard message.expectsReply else { return }
            var answer = DBusMessage(.error)
            answer.errorName = "org.freedesktop.DBus.Error.UnknownMethod"
            answer.replySerial = message.serial
            answer.destination = message.sender
            answer.expectsReply = false
            send(answer)
        }
    }

    private func next() throws -> DBusMessage? {
        while true {
            if let length = try DBusMessage.length(buffer), buffer.count >= length {
                let bytes = Array(buffer[..<length])
                buffer.removeFirst(length)
                if let message = try DBusMessage.decoded(bytes) { return message }
            } else if !fill() {
                return nil
            }
        }
    }

    private func line() throws -> String {
        while true {
            if let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
                let line = String(decoding: buffer[..<end], as: UTF8.self)
                buffer.removeFirst(end + 1)
                return line
            }
            guard buffer.count < 16384, fill() else { throw DBusError.unavailable }
        }
    }

    private func fill() -> Bool {
        var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            let count = read(socket, &chunk, chunk.count)
            if count > 0 {
                buffer += chunk[..<count]
                return true
            }
            guard count < 0, errno == EINTR else { return false }
        }
    }

    private func write(_ bytes: [UInt8]) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { PlatformSocket.send(socket, $0.baseAddress! + offset, bytes.count - offset) }
            if count > 0 { offset += count } else if errno != EINTR { return false }
        }
        return true
    }
}

private enum PlatformSocket {
    static func connect(_ descriptor: Int32, _ address: UnsafePointer<sockaddr>, _ length: socklen_t) -> Int32 {
        #if canImport(Glibc)
        return Glibc.connect(descriptor, address, length)
        #elseif canImport(Musl)
        return Musl.connect(descriptor, address, length)
        #else
        return Darwin.connect(descriptor, address, length)
        #endif
    }

    static func send(_ descriptor: Int32, _ bytes: UnsafeRawPointer, _ count: Int) -> Int {
        #if canImport(Glibc)
        return Glibc.send(descriptor, bytes, count, Int32(MSG_NOSIGNAL))
        #elseif canImport(Musl)
        return Musl.send(descriptor, bytes, count, MSG_NOSIGNAL)
        #else
        return Darwin.send(descriptor, bytes, count, 0)
        #endif
    }

    static func make() -> Int32 {
        #if canImport(Glibc)
        return Glibc.socket(AF_UNIX, Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue), 0)
        #elseif canImport(Musl)
        return Musl.socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0)
        #else
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        return descriptor
        #endif
    }
}
#endif
