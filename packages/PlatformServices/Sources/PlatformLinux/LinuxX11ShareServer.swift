#if os(Linux)
import Foundation

public final class LinuxX11ShareServer: LinuxX11ShareSystem {
    private let display: LinuxX11Display
    private let authority: URL

    public init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let display = LinuxX11Display(environment: environment) else { return nil }
        self.display = display
        authority = URL(fileURLWithPath: environment["XAUTHORITY"] ?? (environment["HOME"] ?? "") + "/.Xauthority")
    }

    public func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow]) {
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, name.count - 1)
        let host = name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let cookie = display.cookie(in: [UInt8]((try? Data(contentsOf: authority)) ?? Data()), host: host)
        guard let connection = LinuxX11Connection(path: display.socketPath, screen: display.screen, cookie: cookie) else { return ([], []) }
        return (connection.monitors(), connection.windowsFromFrontToBack())
    }
}

private final class LinuxX11Connection {
    private let socket = LinuxDescriptor(Foundation.socket(AF_UNIX, streamSocket, 0))
    private var sequence: UInt16 = 0
    private var root: UInt32 = 0
    private var rootSize = (width: 0, height: 0)

    init?(path: String, screen: Int, cookie: (name: [UInt8], data: [UInt8])) {
        let versionAndCounts: [UInt8] = [11, 0, cookie.name.count, cookie.data.count, 0].flatMap(Self.word)
        let setup: [UInt8] = [0x6c, 0] + versionAndCounts + Self.padded(cookie.name) + Self.padded(cookie.data)
        guard socket.number >= 0, connect(socket.number, HandoverSocket.address(of: path), socklen_t(MemoryLayout<sockaddr_un>.size)) == 0,
              HandoverSocket.write(setup, to: socket), let head = receive(8), head[0] == 1, let body = receive(head.word(at: 6) * 4) else { return nil }
        var offset = 32 + (body.word(at: 16) + 3) / 4 * 4 + 8 * Int(body.byte(at: 21))
        guard screen < Int(body.byte(at: 20)) else { return nil }
        for _ in 0 ..< screen {
            let depths = body.byte(at: offset + 39)
            offset += 40
            for _ in 0 ..< depths { offset += 8 + 24 * body.word(at: offset + 2) }
        }
        root = body.long(at: offset)
        rootSize = (body.word(at: offset + 20), body.word(at: offset + 22))
        guard root != 0 else { return nil }
    }

    func monitors() -> [LinuxX11ShareMonitor] {
        let whole = [LinuxX11ShareMonitor(number: 0, monitor: LinuxMonitor(name: "", geometry: LinuxRect(x: 0, y: 0, width: Double(rootSize.width), height: Double(rootSize.height))))]
        let extensionName = [UInt8]("RANDR".utf8)
        guard let randr = reply(98, 0, Self.word(extensionName.count) + Self.word(0) + extensionName), randr.byte(at: 8) != 0 else { return whole }
        let opcode = randr.byte(at: 9)
        guard let version = reply(opcode, 0, Self.long(1) + Self.long(5)), version.long(at: 8) > 1 || version.long(at: 8) == 1 && version.long(at: 12) >= 5,
              let list = reply(opcode, 42, Self.long(root) + [1, 0, 0, 0]) else { return whole }
        var offset = 32
        return (0 ..< min(Int(list.long(at: 12)), 64)).map { _ in
            let start = offset
            offset += 24 + 4 * list.word(at: start + 6)
            let geometry = LinuxRect(x: Double(Int16(truncatingIfNeeded: list.word(at: start + 8))), y: Double(Int16(truncatingIfNeeded: list.word(at: start + 10))),
                                     width: Double(list.word(at: start + 12)), height: Double(list.word(at: start + 14)))
            let atom = list.long(at: start)
            return LinuxX11ShareMonitor(number: Int(atom), monitor: LinuxMonitor(name: name(of: atom), geometry: geometry, isPrimary: list.byte(at: start + 4) != 0))
        }
    }

    func windowsFromFrontToBack() -> [LinuxX11ShareWindow] {
        let stacking = atom("_NET_CLIENT_LIST_STACKING"), clientList = atom("_NET_CLIENT_LIST"), state = atom("WM_STATE")
        let type = atom("_NET_WM_WINDOW_TYPE"), normal = atom("_NET_WM_WINDOW_TYPE_NORMAL")
        let states = atom("_NET_WM_STATE"), skipsTaskbar = atom("_NET_WM_STATE_SKIP_TASKBAR")
        let process = atom("_NET_WM_PID"), fullName = atom("_NET_WM_NAME")
        var windows = numbers(root, stacking)
        if windows.isEmpty { windows = numbers(root, clientList) }
        return windows.reversed().compactMap { window in
            guard let geometry = reply(14, 0, Self.long(window)) else { return nil }
            let types = numbers(window, type)
            return LinuxX11ShareWindow(number: window, processIdentifier: numbers(window, process).first.map { Int32(bitPattern: $0) },
                                       isShown: numbers(window, state).first == 1, isOfNormalType: types.isEmpty ? nil : types.contains(normal),
                                       instanceName: text(window, 67), skipsTaskbar: numbers(window, states).contains(skipsTaskbar),
                                       name: text(window, 39), fullName: LinuxX11Display.text(property(window, fullName).value),
                                       width: geometry.word(at: 16), height: geometry.word(at: 18))
        }
    }

    private func atom(_ name: String) -> UInt32 {
        let bytes = [UInt8](name.utf8)
        return reply(16, 1, Self.word(bytes.count) + Self.word(0) + bytes)?.long(at: 8) ?? 0
    }

    private func name(of atom: UInt32) -> String {
        guard let reply = reply(17, 0, Self.long(atom)) else { return "" }
        return String(decoding: reply.dropFirst(32).prefix(reply.word(at: 8)), as: UTF8.self)
    }

    private func property(_ window: UInt32, _ property: UInt32) -> (type: UInt32, value: ArraySlice<UInt8>) {
        guard property != 0, let reply = reply(20, 0, Self.long(window) + Self.long(property) + Self.long(0) + Self.long(0) + Self.long(4096)) else { return (0, []) }
        return (reply.long(at: 8), reply.dropFirst(32).prefix(Int(reply.long(at: 16)) * Int(reply.byte(at: 1) / 8)))
    }

    private func numbers(_ window: UInt32, _ property: UInt32) -> [UInt32] {
        let value = [UInt8](self.property(window, property).value)
        return stride(from: 0, to: value.count, by: 4).map { value.long(at: $0) }
    }

    private func text(_ window: UInt32, _ property: UInt32) -> String {
        let (type, value) = self.property(window, property)
        return LinuxX11Display.text(value, isLatin1: type == 31)
    }

    private func reply(_ opcode: UInt8, _ detail: UInt8, _ body: [UInt8]) -> [UInt8]? {
        let padded = Self.padded(body)
        guard HandoverSocket.write([opcode, detail] + Self.word(1 + padded.count / 4) + padded, to: socket) else { return nil }
        sequence &+= 1
        while let head = receive(32) {
            let extra = head[0] == 1 || head[0] & 0x7f == 35 ? Int(head.long(at: 4)) * 4 : 0
            guard extra <= 1 << 22, let rest = receive(extra) else { return nil }
            if head[0] <= 1, head.word(at: 2) == Int(sequence) { return head[0] == 1 ? head + rest : nil }
        }
        return nil
    }

    private func receive(_ count: Int) -> [UInt8]? {
        let end = ProcessInfo.processInfo.systemUptime + 2
        var bytes: [UInt8] = []
        while bytes.count < count {
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return nil }
            do {
                bytes += try socket.read(upTo: count - bytes.count, for: left) ?? []
            } catch {
                return nil
            }
        }
        return bytes
    }

    private static func word(_ value: Int) -> [UInt8] { [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8)] }
    private static func long(_ value: UInt32) -> [UInt8] { word(Int(value & 0xffff)) + word(Int(value >> 16)) }
    private static func padded(_ bytes: [UInt8]) -> [UInt8] { bytes + [UInt8](repeating: 0, count: (4 - bytes.count % 4) % 4) }
}

private extension [UInt8] {
    func byte(at offset: Int) -> UInt8 { indices.contains(offset) ? self[offset] : 0 }
    func word(at offset: Int) -> Int { Int(byte(at: offset)) | Int(byte(at: offset + 1)) << 8 }
    func long(at offset: Int) -> UInt32 { UInt32(word(at: offset)) | UInt32(word(at: offset + 2)) << 16 }
}
#endif
