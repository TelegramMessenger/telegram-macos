import ContentDigest
import Foundation

protocol SecurityKeyDialog: AnyObject {
    func ask(_ question: SecurityKeyQuestion, while check: () throws -> Void) throws -> SecurityKeyReply
}

struct SecurityKeyQuestion: Equatable {
    let command: String
    let settings: [String: String]
}

enum SecurityKeyReply {
    case accepted(WipedBytes)
    case declined
}

#if os(Linux)
final class Pinentry: SecurityKeyDialog {
    private static let programs = ["pinentry", "pinentry-gnome3", "pinentry-qt", "pinentry-qt5", "pinentry-gtk-2", "pinentry-gtk", "pinentry-x11"]
    private static let maximumReply = 4096
    private static let cancelled = 99, notConfirmed = 114
    #if canImport(Glibc)
    private static let stream = Int32(SOCK_STREAM.rawValue | SOCK_CLOEXEC.rawValue)
    #else
    private static let stream = SOCK_STREAM | SOCK_CLOEXEC
    #endif

    private let folders: [String]

    init(folders: [String] = (ProcessInfo.processInfo.environment["PATH"] ?? "").components(separatedBy: ":") + ["/usr/bin", "/usr/local/bin", "/bin"]) {
        self.folders = folders.filter { $0.hasPrefix("/") }
    }

    func ask(_ question: SecurityKeyQuestion, while check: () throws -> Void) throws -> SecurityKeyReply {
        let candidates = Self.programs.lazy.flatMap { program in self.folders.lazy.map { $0 + "/" + program } }
        var ends: [Int32] = [-1, -1]
        guard let program = candidates.first(where: FileManager.default.isExecutableFile),
              socketpair(AF_UNIX, Self.stream, 0, &ends) == 0 else { throw SecurityKeyFailure.noPINProgram }
        let socket = LinuxDescriptor(ends[0]), remote = FileHandle(fileDescriptor: ends[1], closeOnDealloc: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: program)
        process.standardInput = remote
        process.standardOutput = remote
        process.standardError = FileHandle.nullDevice
        var unblocked = sigset_t(), blocked = sigset_t()
        sigemptyset(&unblocked)
        pthread_sigmask(SIG_SETMASK, &unblocked, &blocked)
        let isStarted = (try? process.run()) != nil
        pthread_sigmask(SIG_SETMASK, &blocked, nil)
        guard isStarted else { throw SecurityKeyFailure.noPINProgram }
        try? remote.close()
        defer {
            if process.isRunning { kill(-process.processIdentifier, SIGKILL) }
        }
        do {
            return try converse(question, over: socket, check)
        } catch SecurityKeyFailure.removed {
            throw SecurityKeyFailure.noPINProgram
        }
    }

    private func converse(_ question: SecurityKeyQuestion, over socket: LinuxDescriptor, _ check: () throws -> Void) throws -> SecurityKeyReply {
        _ = try reply(from: socket, check)
        for (name, text) in question.settings {
            try say(name + " " + Self.escaped(text), to: socket)
            _ = try reply(from: socket, check)
        }
        try say(question.command, to: socket)
        let answer = try reply(from: socket, check)
        switch answer.error {
        case nil: return .accepted(answer.data)
        case Self.notConfirmed?: return .declined
        case Self.cancelled?: throw SecurityKeyFailure.cancelled
        default: throw SecurityKeyFailure.noPINProgram
        }
    }

    private func say(_ line: String, to socket: LinuxDescriptor) throws {
        let bytes = [UInt8]((line + "\n").utf8)
        guard send(socket.number, bytes, bytes.count, Int32(MSG_NOSIGNAL)) == bytes.count else { throw SecurityKeyFailure.removed }
    }

    private func reply(from socket: LinuxDescriptor, _ check: () throws -> Void) throws -> (data: WipedBytes, error: Int?) {
        var received = WipedBytes([])
        while received.bytes.count < Self.maximumReply {
            try check()
            guard let part = try socket.receive(upTo: Self.maximumReply, for: 0.1).map(WipedBytes.init) else { continue }
            received = WipedBytes(received.bytes + part.bytes)
            guard received.bytes.last == UInt8(ascii: "\n") else { continue }
            var data = WipedBytes([])
            for line in received.bytes.split(separator: UInt8(ascii: "\n")) {
                if line.starts(with: "D ".utf8) {
                    data = WipedBytes(data.bytes + Self.unescaped(line.dropFirst(2)).bytes)
                } else if line.starts(with: "OK".utf8) {
                    return (data, nil)
                } else if line.starts(with: "ERR ".utf8) {
                    let digits = line.dropFirst(4).prefix { (48 ... 57).contains($0) }
                    return (data, (Int(String(decoding: digits, as: UTF8.self)) ?? 0) & 0xffff)
                }
            }
        }
        throw SecurityKeyFailure.noPINProgram
    }

    private static func escaped(_ text: String) -> String {
        text.unicodeScalars.map { $0.value < 0x20 || $0 == "%" ? String(format: "%%%02X", $0.value) : String($0) }.joined()
    }

    private static func unescaped(_ bytes: ArraySlice<UInt8>) -> WipedBytes {
        var result: [UInt8] = [], rest = bytes
        result.reserveCapacity(bytes.count)
        while let byte = rest.popFirst() {
            let digits = rest.prefix(2).compactMap { Character(UnicodeScalar($0)).hexDigitValue }
            if byte == UInt8(ascii: "%"), digits.count == 2 {
                result.append(UInt8(digits[0] * 16 + digits[1]))
                rest = rest.dropFirst(2)
            } else {
                result.append(byte)
            }
        }
        return WipedBytes(result)
    }
}
#endif
