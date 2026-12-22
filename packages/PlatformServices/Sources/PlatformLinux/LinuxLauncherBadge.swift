import Foundation

public protocol LinuxLauncherBadgeSender: AnyObject {
    func sendLauncherEntryMessage(_ bytes: [UInt8]) -> Bool
}

public enum LinuxLauncherBadgeState: Equatable {
    case hidden
    case count(Int64)

    var values: (count: Int64, visible: Bool) {
        switch self {
        case .hidden: return (0, false)
        case let .count(n): return (n, true)
        }
    }
}

public enum LinuxLauncherBadgeEncoding {
    public static let objectPath = "/com/canonical/Unity/LauncherEntry"
    public static let interface = "com.canonical.Unity.LauncherEntry"
    public static let member = "Update"

    static func align(_ offset: Int, _ alignment: Int) -> Int {
        (offset + alignment - 1) & ~(alignment - 1)
    }

    static func appendString(_ bytes: inout [UInt8], _ string: String) {
        let raw = Array(string.utf8)
        appendUInt32(&bytes, UInt32(raw.count))
        bytes.append(contentsOf: raw)
        bytes.append(0)
    }

    static func appendUInt32(_ bytes: inout [UInt8], _ value: UInt32) {
        bytes.append(UInt8(value & 0xff))
        bytes.append(UInt8((value >> 8) & 0xff))
        bytes.append(UInt8((value >> 16) & 0xff))
        bytes.append(UInt8((value >> 24) & 0xff))
    }

    static func appendUInt64(_ bytes: inout [UInt8], _ value: UInt64) {
        for shift in stride(from: 0, through: 56, by: 8) {
            bytes.append(UInt8((value >> UInt64(shift)) & 0xff))
        }
    }

    static func pad(_ bytes: inout [UInt8], _ alignment: Int, base: Int = 0) {
        while (bytes.count + base) % alignment != 0 { bytes.append(0) }
    }

    static func appendSignatureString(_ bytes: inout [UInt8], _ signature: String) {
        let raw = Array(signature.utf8)
        bytes.append(UInt8(raw.count))
        bytes.append(contentsOf: raw)
        bytes.append(0)
    }

    static func headerField(code: UInt8, signature: String, value: String) -> [UInt8] {
        var field: [UInt8] = []
        field.append(code)
        appendSignatureString(&field, signature)
        if signature == "g" {
            appendSignatureString(&field, value)
        } else {
            pad(&field, 4)
            appendString(&field, value)
        }
        return field
    }

    public static func message(uri: String, count: Int64, visible: Bool, serial: UInt32 = 1) -> [UInt8] {
        var body: [UInt8] = []
        appendString(&body, uri)
        let entries = dictionaryEntries(count: count, visible: visible)
        appendUInt32(&body, UInt32(entries.count))
        pad(&body, 8)
        body.append(contentsOf: entries)

        var fields: [UInt8] = []
        for (code, signature, value) in [
            (UInt8(1), "o", objectPath),
            (UInt8(2), "s", interface),
            (UInt8(3), "s", member),
            (UInt8(8), "g", "sa{sv}"),
        ] {
            pad(&fields, 8)
            fields.append(contentsOf: headerField(code: code, signature: signature, value: value))
        }

        var message: [UInt8] = [0x6c, 4, 0, 1]
        appendUInt32(&message, UInt32(body.count))
        appendUInt32(&message, serial)
        appendUInt32(&message, UInt32(fields.count))
        message.append(contentsOf: fields)
        pad(&message, 8)
        message.append(contentsOf: body)
        return message
    }

    static func dictionaryEntries(count: Int64, visible: Bool) -> [UInt8] {
        var entries: [UInt8] = []
        for (key, signature) in [("count", "x"), ("count-visible", "b")] {
            pad(&entries, 8)
            appendString(&entries, key)
            appendSignatureString(&entries, signature)
            if signature == "x" {
                pad(&entries, 8)
                appendUInt64(&entries, UInt64(bitPattern: count))
            } else {
                pad(&entries, 4)
                appendUInt32(&entries, visible ? 1 : 0)
            }
        }
        return entries
    }
}

public final class LinuxLauncherBadge {
    public let desktopURI: String
    private let sender: LinuxLauncherBadgeSender?
    private var state: LinuxLauncherBadgeState = .hidden
    private var published: LinuxLauncherBadgeState?
    private var dirty = false
    private var everPublished = false
    private var serial: UInt32 = 0
    private var shutdownSent = false

    public static func validDesktopName(_ name: String) -> String? {
        var cleaned = name
        if cleaned.hasSuffix(".desktop") { cleaned = String(cleaned.dropLast(8)) }
        let allowed = cleaned.utf8.allSatisfy { byte in
            (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 45 || byte == 46 || byte == 95
        }
        guard !cleaned.isEmpty, allowed, !cleaned.hasPrefix("."), !cleaned.hasSuffix(".") else { return nil }
        return cleaned + ".desktop"
    }

    public init?(desktopName: String, sender: LinuxLauncherBadgeSender?) {
        guard let valid = LinuxLauncherBadge.validDesktopName(desktopName) else { return nil }
        self.desktopURI = "application://" + valid
        self.sender = sender
    }

    private func publish(_ next: LinuxLauncherBadgeState, force: Bool = false) {
        guard next != published || force else {
            dirty = false
            return
        }
        guard let sender else {
            published = next
            everPublished = true
            return
        }
        serial &+= 1
        let values = next.values
        if sender.sendLauncherEntryMessage(LinuxLauncherBadgeEncoding.message(uri: desktopURI, count: values.count, visible: values.visible, serial: serial)) {
            published = next
            everPublished = true
            dirty = false
        } else {
            dirty = true
        }
    }

    public var count: Int64? {
        get { state.values.visible ? state.values.count : nil }
        set {
            let next: LinuxLauncherBadgeState
            if let value = newValue, value > 0 {
                next = .count(value)
            } else {
                next = .hidden
            }
            state = next
            guard !shutdownSent else { return }
            publish(next)
        }
    }

    public func retry() {
        guard dirty, !shutdownSent else { return }
        publish(state, force: true)
    }

    public func replay() {
        guard everPublished, !shutdownSent else { return }
        publish(state, force: true)
    }

    public func shutdown() {
        guard !shutdownSent else { return }
        shutdownSent = true
        guard everPublished, published != .hidden else { return }
        state = .hidden
        publish(.hidden, force: true)
    }

    public var pendingDelivery: Bool { dirty }
}
