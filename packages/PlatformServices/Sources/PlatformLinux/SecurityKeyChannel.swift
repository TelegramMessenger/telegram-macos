import Foundation
import PlatformServices

enum SecurityKeyFailure: Error, Equatable {
    case cancelled, timedOut, removed, silent, malformed, unsupported, noAccess, noPINProgram
    case status(UInt8)
}

protocol SecurityKeyConnection: AnyObject {
    func send(_ report: [UInt8]) throws
    func receive(for seconds: TimeInterval) throws -> [UInt8]?
}

final class SecurityKeyChannel {
    enum Command: UInt8 {
        case open = 0x86, message = 0x90, cancel = 0x91, waiting = 0xbb, error = 0xbf
    }

    enum Event: Equatable {
        case answer([UInt8])
        case waiting(forTouch: Bool)
        case busy
    }

    static let reportLength = 64
    static let maximumPayload = 7609

    private struct Incoming {
        let command: UInt8
        let count: Int
        var bytes: [UInt8]
        var sequence: UInt8 = 0
    }

    private let connection: SecurityKeyConnection
    private var channel: [UInt8] = [0xff, 0xff, 0xff, 0xff]
    private var incoming: Incoming?

    init(_ connection: SecurityKeyConnection, silenceLimit: TimeInterval, while check: () throws -> Void) throws {
        self.connection = connection
        var generator = SystemRandomNumberGenerator()
        let nonce: [UInt8] = (0 ..< 8).map { _ in generator.next() }
        let limit = PlatformClock.now + silenceLimit
        var repeats = PlatformClock.now
        while PlatformClock.now < limit {
            try check()
            if PlatformClock.now >= repeats {
                try send(.open, nonce)
                repeats += 0.5
            }
            guard let (command, bytes) = try packet(for: 0.1), command == Command.open.rawValue, bytes.count >= 17, bytes.starts(with: nonce) else { continue }
            guard bytes[16] & 4 != 0 else { throw SecurityKeyFailure.unsupported }
            channel = Array(bytes[8 ..< 12])
            return
        }
        throw SecurityKeyFailure.silent
    }

    func send(_ command: Command, _ payload: [UInt8]) throws {
        guard payload.count <= Self.maximumPayload else { throw SecurityKeyFailure.malformed }
        incoming = nil
        var rest = payload[...], header = [command.rawValue, UInt8(payload.count >> 8), UInt8(payload.count & 0xff)], sequence: UInt8 = 0
        repeat {
            let part = rest.prefix(Self.reportLength - channel.count - header.count)
            rest = rest.dropFirst(part.count)
            let packet = channel + header + part
            try connection.send(packet + [UInt8](repeating: 0, count: Self.reportLength - packet.count))
            header = [sequence]
            sequence += 1
        } while !rest.isEmpty
    }

    func next(for seconds: TimeInterval) throws -> Event? {
        guard let (command, bytes) = try packet(for: seconds) else { return nil }
        switch Command(rawValue: command) {
        case .message?: return .answer(bytes)
        case .waiting?: return .waiting(forTouch: bytes.first == 2)
        case .error? where bytes.first == 6: return .busy
        default: throw SecurityKeyFailure.malformed
        }
    }

    func cancel() {
        try? send(.cancel, [])
    }

    private func packet(for seconds: TimeInterval) throws -> (command: UInt8, bytes: [UInt8])? {
        let limit = PlatformClock.now + seconds
        repeat {
            guard let report = try connection.receive(for: max(0, limit - PlatformClock.now)) else { return nil }
            guard report.count == Self.reportLength, report.starts(with: channel) else { continue }
            if report[4] & 0x80 != 0 {
                let count = Int(report[5]) << 8 | Int(report[6])
                guard incoming == nil, count <= Self.maximumPayload else { throw SecurityKeyFailure.malformed }
                incoming = Incoming(command: report[4], count: count, bytes: Array(report[7...].prefix(count)))
            } else {
                guard var message = incoming else { continue }
                guard report[4] == message.sequence else { throw SecurityKeyFailure.malformed }
                message.bytes += report[5...].prefix(message.count - message.bytes.count)
                message.sequence += 1
                incoming = message
            }
            guard let message = incoming, message.bytes.count == message.count else { continue }
            incoming = nil
            return (message.command, message.bytes)
        } while PlatformClock.now < limit
        return nil
    }
}
