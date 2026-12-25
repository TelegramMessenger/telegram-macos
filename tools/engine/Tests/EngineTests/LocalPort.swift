import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif os(Windows)
import WinSDK
#endif

final class LocalPort: @unchecked Sendable {
    #if os(Windows)
    private typealias Socket = SOCKET
    private typealias Length = Int32
    #else
    private typealias Socket = Int32
    private typealias Length = socklen_t
    #endif

    let number: UInt16
    private let listener: Socket
    private let answer: (_ part: Int, _ bytes: Data) -> Data?
    private let lock = NSLock()
    private var accepted = 0, isStopped = false, cuts = 0, texts: [Data] = []

    var connections: Int { lock.withLock { accepted } }
    var requests: [Data] { lock.withLock { texts } }

    init?(answer: @escaping (_ part: Int, _ bytes: Data) -> Data? = { _, _ in nil }) {
        self.answer = answer
        #if canImport(Glibc)
        listener = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #elseif os(Windows)
        var version = WSADATA()
        guard WSAStartup(0x0202, &version) == 0 else { return nil }
        listener = WinSDK.socket(AF_INET, SOCK_STREAM, 0)
        #else
        listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var address = sockaddr()
        address.sa_family = .init(AF_INET)
        address.sa_data = (0, 0, 127, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0)
        var length = Length(MemoryLayout<sockaddr>.size)
        let isReady = bind(listener, &address, length) == 0 && listen(listener, 64) == 0 && getsockname(listener, &address, &length) == 0
        number = UInt16(UInt8(truncatingIfNeeded: address.sa_data.0)) << 8 | UInt16(UInt8(truncatingIfNeeded: address.sa_data.1))
        guard isReady else {
            Self.close(listener)
            return nil
        }
        Thread.detachNewThread { [self] in serve() }
    }

    func stop() { lock.withLock { isStopped = true } }
    func cut() { lock.withLock { cuts += 1 } }

    private func serve() {
        defer { Self.close(listener) }
        while !lock.withLock({ isStopped }) {
            guard Self.isReadable(listener) else { continue }
            let connection = accept(listener, nil, nil)
            #if os(Windows)
            guard connection != INVALID_SOCKET else { continue }
            #else
            guard connection >= 0 else { continue }
            #endif
            let cut = lock.withLock {
                accepted += 1
                return cuts
            }
            Thread.detachNewThread { [self] in talk(connection, until: cut) }
        }
    }

    private func talk(_ connection: Socket, until cut: Int) {
        defer { Self.close(connection) }
        var buffer = [UInt8](repeating: 0, count: 4096), part = 0
        while lock.withLock({ !isStopped && cuts == cut }) {
            guard Self.isReadable(connection) else { continue }
            let count = Int(recv(connection, &buffer, .init(buffer.count), 0))
            guard count > 0 else { return }
            let bytes = Data(buffer[..<count])
            lock.withLock { texts.append(bytes) }
            if let reply = answer(part, bytes) {
                #if os(Windows)
                _ = send(connection, reply.map(CChar.init(bitPattern:)), Int32(reply.count), 0)
                #elseif canImport(Glibc)
                _ = send(connection, Array(reply), reply.count, Int32(MSG_NOSIGNAL))
                #else
                _ = send(connection, Array(reply), reply.count, 0)
                #endif
            }
            part += 1
        }
    }

    private static func close(_ socket: Socket) {
        #if canImport(Glibc)
        _ = Glibc.close(socket)
        #elseif os(Windows)
        closesocket(socket)
        #else
        _ = Darwin.close(socket)
        #endif
    }

    private static func isReadable(_ socket: Socket) -> Bool {
        #if os(Windows)
        var waiting = WSAPOLLFD(fd: socket, events: SHORT(POLLRDNORM), revents: 0)
        return WSAPoll(&waiting, 1, 20) > 0
        #else
        var waiting = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        return poll(&waiting, 1, 20) > 0
        #endif
    }
}
