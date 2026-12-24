import Foundation

struct SecurityKeyDevices {
    let names: () -> [String]
    let connect: (_ name: String) throws -> SecurityKeyConnection
    var isReachable: () -> Bool = { true }

    static func isSecurityKey(reportDescriptor bytes: [UInt8]) -> Bool {
        var usage: UInt32 = 0, rest = bytes[...]
        while let item = rest.popFirst() {
            let isLong = item == 0xfe, length = isLong ? 2 + Int(rest.first ?? 0) : [0, 1, 2, 4][Int(item & 3)]
            guard rest.count >= length else { return false }
            let value = isLong ? 0 : rest.prefix(length).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            rest = rest.dropFirst(length)
            switch item & 0xfc {
            case 0x04:
                guard length < 4 else { return false }
                usage = value << 16
            case 0x08: usage = length == 4 ? value : usage & 0xffff_0000 | value
            default: break
            }
            if usage == 0xf1d0_0001 { return true }
        }
        return false
    }
}

#if os(Linux)
extension SecurityKeyDevices {
    static let maximumNodes = 64
    private static let maximumDescriptor = 4096

    init(system: URL = URL(fileURLWithPath: "/sys/class/hidraw"), devices: URL = URL(fileURLWithPath: "/dev")) {
        self.init(names: {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: system.path)) ?? []
            return names.filter { $0.hasPrefix("hidraw") }.sorted().prefix(Self.maximumNodes).filter { name in
                let file = FileHandle(forReadingAtPath: system.appendingPathComponent(name).appendingPathComponent("device/report_descriptor").path)
                guard let descriptor = try? file?.read(upToCount: Self.maximumDescriptor) else { return false }
                return Self.isSecurityKey(reportDescriptor: [UInt8](descriptor))
            }
        }, connect: { name in
            let file = open(devices.appendingPathComponent(name).path, O_RDWR | O_CLOEXEC | O_NONBLOCK)
            guard file >= 0 else { throw errno == EACCES || errno == EPERM ? SecurityKeyFailure.noAccess : .removed }
            return SecurityKeyFile(LinuxDescriptor(file))
        }, isReachable: {
            guard let nodes = try? FileManager.default.contentsOfDirectory(atPath: system.path) else { return false }
            return nodes.isEmpty || nodes.contains { FileManager.default.fileExists(atPath: devices.appendingPathComponent($0).path) }
        })
    }
}

private func readBytes(_ bytes: inout [UInt8], from number: Int32) -> Int { read(number, &bytes, bytes.count) }

final class LinuxDescriptor {
    let number: Int32

    init(_ number: Int32) {
        self.number = number
    }

    deinit {
        close(number)
    }

    func read(upTo count: Int, for seconds: TimeInterval) throws -> [UInt8]? {
        var state = pollfd(fd: number, events: Int16(POLLIN), revents: 0)
        let ready = poll(&state, 1, Int32((seconds * 1000).rounded(.up)))
        guard ready > 0 else {
            guard ready == 0 || errno == EINTR else { throw SecurityKeyFailure.removed }
            return nil
        }
        var bytes = [UInt8](repeating: 0, count: count)
        let received = readBytes(&bytes, from: number)
        guard received > 0 else {
            guard received < 0, errno == EAGAIN || errno == EINTR else { throw SecurityKeyFailure.removed }
            return nil
        }
        bytes.removeLast(count - received)
        return bytes
    }
}

final class SecurityKeyFile: SecurityKeyConnection {
    private let descriptor: LinuxDescriptor

    init(_ descriptor: LinuxDescriptor) {
        self.descriptor = descriptor
    }

    func send(_ report: [UInt8]) throws {
        let numbered = [0] + report
        guard write(descriptor.number, numbered, numbered.count) == numbered.count else { throw SecurityKeyFailure.removed }
    }

    func receive(for seconds: TimeInterval) throws -> [UInt8]? {
        try descriptor.read(upTo: SecurityKeyChannel.reportLength, for: seconds)
    }
}
#endif
