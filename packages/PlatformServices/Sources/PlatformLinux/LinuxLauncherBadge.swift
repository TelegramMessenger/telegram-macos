import Foundation

public struct LinuxLauncherUpdate {
    public let uri: String
    public let count: Int64

    public func message(serial: UInt32) -> Data? {
        guard serial != 0 else { return nil }
        var header = BusFields()
        header.field(1, "o", "/com/canonical/unity/launcherentry/telegram")
        header.field(2, "s", "com.canonical.Unity.LauncherEntry")
        header.field(3, "s", "Update")
        header.field(8, "g", "sa{sv}")

        var properties = BusFields()
        properties.string("count")
        properties.signature("x")
        properties.align(8)
        properties.integer(count)
        properties.string("count-visible")
        properties.signature("b")
        properties.align(4)
        properties.integer(UInt32(count > 0 ? 1 : 0))

        var body = BusFields()
        body.string(uri)
        body.align(4)
        body.integer(UInt32(properties.bytes.count))
        body.align(8)
        body.bytes.append(properties.bytes)

        var message = BusFields()
        message.bytes.append(contentsOf: [108, 4, 1, 1])
        message.integer(UInt32(body.bytes.count))
        message.integer(serial)
        message.integer(UInt32(header.bytes.count))
        message.bytes.append(header.bytes)
        message.align(8)
        message.bytes.append(body.bytes)
        return message.bytes
    }
}

private struct BusFields {
    var bytes = Data()

    mutating func align(_ width: Int) {
        while bytes.count % width != 0 { bytes.append(0) }
    }

    mutating func integer<T: FixedWidthInteger>(_ value: T) {
        for offset in stride(from: 0, to: T.bitWidth, by: 8) {
            bytes.append(UInt8(truncatingIfNeeded: value >> offset))
        }
    }

    mutating func signature(_ value: String) {
        bytes.append(UInt8(value.utf8.count))
        bytes.append(contentsOf: value.utf8)
        bytes.append(0)
    }

    mutating func string(_ value: String) {
        integer(UInt32(value.utf8.count))
        bytes.append(contentsOf: value.utf8)
        bytes.append(0)
    }

    mutating func field(_ code: UInt8, _ type: String, _ value: String) {
        align(8)
        bytes.append(code)
        signature(type)
        if type == "g" { signature(value) } else { string(value) }
    }
}

public final class LinuxLauncherBadge {
    private let uri: String
    private let send: (LinuxLauncherUpdate) -> Bool
    private var desired: Int64 = 0
    private var delivered: Int64?
    private var sending = false
    private var invalidated = false

    public init?(desktopFile: String, send: @escaping (LinuxLauncherUpdate) -> Bool) {
        guard desktopFile.hasSuffix(".desktop"), desktopFile.utf8.count <= 255,
              desktopFile.first != ".", desktopFile.utf8.allSatisfy({
                  (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
              }) else { return nil }
        uri = "application://" + desktopFile
        self.send = send
    }

    public func update(_ label: String?) {
        desired = max(0, label.flatMap(Int64.init) ?? 0)
        flush()
    }

    public func launcherDidRestart() {
        invalidated = true
        flush()
    }

    private func flush() {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        while invalidated || delivered != desired {
            invalidated = false
            let count = desired
            let accepted = send(LinuxLauncherUpdate(uri: uri, count: count))
            delivered = accepted ? count : nil
            if !accepted && desired == count { break }
        }
    }
}
