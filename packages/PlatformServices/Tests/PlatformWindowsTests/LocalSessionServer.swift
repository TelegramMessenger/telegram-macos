#if canImport(FoundationNetworking)
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif os(Windows)
import WinSDK
#endif

final class LocalSessionServer: @unchecked Sendable {
    enum Step {
        case text(String)
        case bytes([UInt8])
        case flood(pieces: Int)
        case wait(TimeInterval)
        case accept
    }

    #if os(Windows)
    private typealias Socket = SOCKET
    private typealias Length = Int32
    #else
    private typealias Socket = Int32
    private typealias Length = socklen_t
    #endif

    static let piece = 16384

    let port: UInt16
    private let listener: Socket
    private let answer: (String) -> [Step]
    private let lock = NSLock()
    private var texts: [String] = []
    private var bytesSent = 0, finished = 0, isStopped = false

    var requests: [String] { lock.withLock { texts } }
    var sent: Int { lock.withLock { bytesSent } }
    var finishedConnections: Int { lock.withLock { finished } }

    init?(_ answer: @escaping (_ path: String) -> [Step]) {
        self.answer = answer
        #if os(Windows)
        var version = WSADATA()
        guard WSAStartup(0x0202, &version) == 0 else { return nil }
        listener = WinSDK.socket(AF_INET, SOCK_STREAM, 0)
        #elseif canImport(Glibc)
        listener = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        listener = Musl.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var address = sockaddr()
        address.sa_family = .init(AF_INET)
        address.sa_data = (0, 0, 127, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0)
        var length = Length(MemoryLayout<sockaddr>.size)
        let isReady = bind(listener, &address, length) == 0 && listen(listener, 16) == 0 && getsockname(listener, &address, &length) == 0
        port = UInt16(UInt8(truncatingIfNeeded: address.sa_data.0)) << 8 | UInt16(UInt8(truncatingIfNeeded: address.sa_data.1))
        guard isReady else {
            Self.close(listener)
            return nil
        }
        Thread.detachNewThread { [self] in serve() }
    }

    func stop() { lock.withLock { isStopped = true } }

    static func reply(_ status: String, _ headers: [String] = [], body: String = "") -> Step {
        .text((["HTTP/1.1 \(status)", "Content-Length: \(body.utf8.count)", "Connection: close"] + headers + ["", body]).joined(separator: "\r\n"))
    }

    static func endless(pieces: Int) -> [Step] {
        [.text("HTTP/1.1 200 OK\r\nContent-Length: \(pieces * piece)\r\nConnection: close\r\n\r\n"), .flood(pieces: pieces)]
    }

    private static func close(_ socket: Socket) {
        #if os(Windows)
        closesocket(socket)
        #elseif canImport(Glibc)
        _ = Glibc.close(socket)
        #else
        _ = Musl.close(socket)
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

    private static func send(_ bytes: [UInt8], to socket: Socket) -> Int {
        #if os(Windows)
        return Int(WinSDK.send(socket, bytes.map(CChar.init(bitPattern:)), Int32(bytes.count), 0))
        #elseif canImport(Glibc)
        return Glibc.send(socket, bytes, bytes.count, Int32(MSG_NOSIGNAL))
        #else
        return Musl.send(socket, bytes, bytes.count, Int32(MSG_NOSIGNAL))
        #endif
    }

    private func serve() {
        while !lock.withLock({ isStopped }) {
            guard Self.isReadable(listener) else { continue }
            let connection = accept(listener, nil, nil)
            #if os(Windows)
            guard connection != INVALID_SOCKET else { continue }
            #else
            guard connection >= 0 else { continue }
            #endif
            Thread.detachNewThread { [self] in serve(connection) }
        }
        Self.close(listener)
    }

    private func serve(_ connection: Socket) {
        var text = "", buffer = [UInt8](repeating: 0, count: 4096)
        while !text.contains("\r\n\r\n") {
            let count = Int(recv(connection, &buffer, .init(buffer.count), 0))
            guard count > 0 else { break }
            text += String(decoding: buffer[..<count], as: UTF8.self)
        }
        lock.withLock { texts.append(text) }
        let parts = text.split(separator: " ")
        for step in answer(parts.count > 1 ? String(parts[1]) : "") {
            guard run(step, text, connection) else { break }
        }
        Self.close(connection)
        lock.withLock { finished += 1 }
    }

    private func run(_ step: Step, _ request: String, _ connection: Socket) -> Bool {
        switch step {
        case let .text(text): return deliver(Array(text.utf8), connection)
        case let .bytes(bytes): return deliver(bytes, connection)
        case let .flood(pieces):
            let piece = [UInt8](repeating: 97, count: Self.piece)
            return (0..<pieces).allSatisfy { _ in deliver(piece, connection) }
        case let .wait(seconds):
            Thread.sleep(forTimeInterval: seconds)
            return true
        case .accept:
            let key = request.components(separatedBy: "\r\n").first { $0.lowercased().hasPrefix("sec-websocket-key:") }?
                .split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? ""
            let proof = LocalSHA1.digest(Array((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
            return deliver(Array(["HTTP/1.1 101 Switching Protocols", "Upgrade: websocket", "Connection: Upgrade",
                                  "Sec-WebSocket-Accept: " + Data(proof).base64EncodedString(), "", ""].joined(separator: "\r\n").utf8), connection)
        }
    }

    private func deliver(_ bytes: [UInt8], _ connection: Socket) -> Bool {
        var left = bytes
        while !left.isEmpty {
            let count = Self.send(left, to: connection)
            guard count > 0 else { return false }
            left.removeFirst(count)
            lock.withLock { bytesSent += count }
        }
        return true
    }
}

private enum LocalSHA1 {
    static func digest(_ message: [UInt8]) -> [UInt8] {
        var state: [UInt32] = [0x6745_2301, 0xefcd_ab89, 0x98ba_dcfe, 0x1032_5476, 0xc3d2_e1f0]
        var bytes = message + [0x80]
        while bytes.count % 64 != 56 { bytes.append(0) }
        bytes += (0..<8).map { UInt8(truncatingIfNeeded: (message.count * 8) >> (56 - 8 * $0)) }
        for start in stride(from: 0, to: bytes.count, by: 64) {
            var words = (0..<16).map { word in (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(bytes[start + word * 4 + $1]) } }
            for index in 16..<80 { words.append(rotated(words[index - 3] ^ words[index - 8] ^ words[index - 14] ^ words[index - 16], 1)) }
            var (a, b, c, d, e) = (state[0], state[1], state[2], state[3], state[4])
            for (index, word) in words.enumerated() {
                let mix: UInt32, constant: UInt32
                switch index {
                case ..<20: (mix, constant) = (b & c | ~b & d, 0x5a82_7999)
                case ..<40: (mix, constant) = (b ^ c ^ d, 0x6ed9_eba1)
                case ..<60: (mix, constant) = (b & c | b & d | c & d, 0x8f1b_bcdc)
                default: (mix, constant) = (b ^ c ^ d, 0xca62_c1d6)
                }
                (a, b, c, d, e) = (rotated(a, 5) &+ mix &+ e &+ constant &+ word, a, rotated(b, 30), c, d)
            }
            state = zip(state, [a, b, c, d, e]).map { $0 &+ $1 }
        }
        return state.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (24 - 8 * UInt32($0))) } }
    }

    private static func rotated(_ value: UInt32, _ count: UInt32) -> UInt32 { value << count | value >> (32 - count) }
}
#endif
