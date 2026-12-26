#if os(Linux)
import Foundation
import PlatformServices

public final class LinuxX11ShareServer: LinuxX11ShareSystem {
    private let connect: () -> LinuxX11Connection?

    init(connect: @escaping () -> LinuxX11Connection?) {
        self.connect = connect
    }

    public convenience init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let display = LinuxX11Display(environment: environment) else { return nil }
        let authority = URL(fileURLWithPath: environment["XAUTHORITY"] ?? (environment["HOME"] ?? "") + "/.Xauthority")
        self.init {
            var name = [CChar](repeating: 0, count: 256)
            gethostname(&name, name.count - 1)
            let host = name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let cookie = display.cookie(in: [UInt8]((try? Data(contentsOf: authority)) ?? Data()), host: host)
            return LinuxX11Connection(path: display.socketPath, screen: display.screen, cookie: cookie)
        }
    }

    public func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow]) {
        guard let connection = connect() else { return ([], []) }
        return (connection.monitors(), connection.windowsFromFrontToBack())
    }

    public func pictures(of source: (kind: PlatformShareSource.Kind, number: UInt32), _ settings: PlatformSharePreviewSettings, active: @escaping () -> Bool = { true }) -> () -> LinuxX11SharePicture? {
        var connection: LinuxX11Connection?
        return { [connect] in
            guard active(), Platform.current.workspace.isScreenLocked != true else {
                connection = nil
                return nil
            }
            if connection?.isOpen != true {
                connection = connect()
                connection?.active = active
            }
            return source.kind == .screen ? connection?.picture(ofMonitor: Int(source.number), settings) : connection?.picture(ofWindow: source.number, settings)
        }
    }
}

final class LinuxX11Connection {
    var active: () -> Bool = { true }

    private let socket: LinuxDescriptor
    private var sequence: UInt16 = 0
    private var root: UInt32 = 0
    private var rootSize = (width: 0, height: 0)
    private var readableVisuals: [UInt32: UInt8] = [:]
    private var isRedirected = false
    private(set) var isOpen = true

    convenience init?(path: String, screen: Int, cookie: (name: [UInt8], data: [UInt8])) {
        let socket = LinuxDescriptor(Foundation.socket(AF_UNIX, streamSocket, 0))
        guard socket.number >= 0, connect(socket.number, HandoverSocket.address(of: path), socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 else { return nil }
        self.init(socket, screen: screen, cookie: cookie)
    }

    init?(_ socket: LinuxDescriptor, screen: Int, cookie: (name: [UInt8], data: [UInt8])) {
        self.socket = socket
        let versionAndCounts: [UInt8] = [11, 0, cookie.name.count, cookie.data.count, 0].flatMap(Self.word)
        let setup: [UInt8] = [0x6c, 0] + versionAndCounts + Self.padded(cookie.name) + Self.padded(cookie.data)
        guard HandoverSocket.write(setup, to: socket), let head = receive(8), head[0] == 1, let body = receive(head.word(at: 6) * 4),
              screen < Int(body.byte(at: 20)) else { return nil }
        let isLittleEndian = body.byte(at: 22) == 0
        var offset = 32 + (body.word(at: 16) + 3) / 4 * 4
        var formats = Set<UInt8>()
        for _ in 0 ..< body.byte(at: 21) {
            let depth = body.byte(at: offset)
            if (depth == 24 || depth == 32), body.byte(at: offset + 1) == 32, [8, 16, 32].contains(body.byte(at: offset + 2)) {
                formats.insert(depth)
            }
            offset += 8
        }
        for index in 0 ... screen {
            guard offset + 40 <= body.count else { return nil }
            root = body.long(at: offset)
            rootSize = (body.word(at: offset + 20), body.word(at: offset + 22))
            let depths = body.byte(at: offset + 39)
            offset += 40
            for _ in 0 ..< depths {
                let depth = body.byte(at: offset), visuals = body.word(at: offset + 2)
                guard offset + 8 + visuals * 24 <= body.count else { return nil }
                offset += 8
                for _ in 0 ..< visuals {
                    if index == screen, isLittleEndian, formats.contains(depth), body.byte(at: offset + 4) == 4,
                       [8, 12, 16].map({ body.long(at: offset + $0) }) == [0xff0000, 0xff00, 0xff] {
                        readableVisuals[body.long(at: offset)] = depth
                    }
                    offset += 24
                }
            }
        }
        guard root != 0 else { return nil }
    }

    func monitors() -> [LinuxX11ShareMonitor] {
        let whole = [LinuxX11ShareMonitor(number: 0, monitor: LinuxMonitor(name: "", geometry: LinuxRect(x: 0, y: 0, width: Double(rootSize.width), height: Double(rootSize.height))))]
        guard let randr = opcode(of: "RANDR"), let version = reply(randr, 0, Self.long(1) + Self.long(5)),
              version.long(at: 8) > 1 || version.long(at: 8) == 1 && version.long(at: 12) >= 5, let list = reply(randr, 42, Self.long(root) + [1, 0, 0, 0]) else { return whole }
        var offset = 32
        return (0 ..< min(Int(list.long(at: 12)), 64)).map { _ in
            let start = offset
            offset += 24 + 4 * list.word(at: start + 6)
            let geometry = LinuxRect(x: Double(list.signedWord(at: start + 8)), y: Double(list.signedWord(at: start + 10)),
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

    func picture(ofMonitor number: Int, _ settings: PlatformSharePreviewSettings) -> LinuxX11SharePicture? {
        guard let geometry = monitors().first(where: { $0.number == number })?.monitor.geometry else { return nil }
        return picture(of: root, (Int(geometry.x), Int(geometry.y), Int(geometry.width), Int(geometry.height)), settings)
    }

    func picture(ofWindow window: UInt32, _ settings: PlatformSharePreviewSettings) -> LinuxX11SharePicture? {
        let id = Self.long(window)
        if !isRedirected {
            guard let composite = opcode(of: "Composite"), reply(composite, 0, Self.long(0) + Self.long(4)) != nil,
                  send(composite, 1, id + Self.long(0)) else { return nil }
        }
        guard let geometry = reply(14, 0, id) else {
            isRedirected = false
            return nil
        }
        isRedirected = true
        let width = geometry.word(at: 16), height = geometry.word(at: 18)
        guard let image = picture(of: window, (0, 0, width, height), settings),
              let after = reply(14, 0, id), after.word(at: 16) == width, after.word(at: 18) == height else { return nil }
        return image
    }

    private func picture(of drawable: UInt32, _ area: (x: Int, y: Int, width: Int, height: Int), _ settings: PlatformSharePreviewSettings) -> LinuxX11SharePicture? {
        let pointer = settings.showsCursor ? pointer(over: drawable, area.x, area.y) : nil
        return LinuxX11SharePicture(width: area.width, height: area.height, settings) { top, count in
            guard active(), Platform.current.workspace.isScreenLocked != true, Int16(exactly: area.y + top) != nil else { return nil }
            let place = [area.x, area.y + top, area.width, count].flatMap(Self.word)
            guard let image = reply(73, 2, Self.long(drawable) + place + Self.long(.max)),
                  readableVisuals[image.long(at: 8)] == image[1], image.count == 32 + area.width * count * 4,
                  active(), Platform.current.workspace.isScreenLocked != true else { return nil }
            var rows = Array(image.dropFirst(32))
            pointer?.draw(on: &rows, from: top, width: area.width)
            return rows
        }
    }

    private func pointer(over drawable: UInt32, _ x: Int, _ y: Int) -> LinuxX11SharePointer? {
        guard let fixes = opcode(of: "XFIXES"), reply(fixes, 0, Self.long(4) + Self.long(0)) != nil,
              let place = reply(38, 0, Self.long(drawable)), place.byte(at: 1) == 1, let shape = reply(fixes, 4, []) else { return nil }
        return LinuxX11SharePointer(left: place.signedWord(at: 20) - shape.word(at: 16) - x, top: place.signedWord(at: 22) - shape.word(at: 18) - y,
                                    width: shape.word(at: 12), height: shape.word(at: 14), bgra: shape.dropFirst(32))
    }

    private func opcode(of name: String) -> UInt8? {
        let bytes = [UInt8](name.utf8)
        guard let found = reply(98, 0, Self.word(bytes.count) + Self.word(0) + bytes), found.byte(at: 8) != 0 else { return nil }
        return found.byte(at: 9)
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

    private func send(_ opcode: UInt8, _ detail: UInt8, _ body: [UInt8]) -> Bool {
        let padded = Self.padded(body)
        isOpen = isOpen && HandoverSocket.write([opcode, detail] + Self.word(1 + padded.count / 4) + padded, to: socket)
        sequence &+= 1
        return isOpen
    }

    private func reply(_ opcode: UInt8, _ detail: UInt8, _ body: [UInt8]) -> [UInt8]? {
        guard send(opcode, detail, body) else { return nil }
        while let head = receive(32) {
            let extra = head[0] == 1 || head[0] & 0x7f == 35 ? Int(head.long(at: 4)) * 4 : 0
            guard extra <= LinuxX11SharePicture.largestAnswer, let rest = receive(extra) else { break }
            if head[0] == 0, head.word(at: 2) != Int(sequence) { break }
            if head[0] <= 1, head.word(at: 2) == Int(sequence) { return head[0] == 1 ? head + rest : nil }
        }
        isOpen = false
        return nil
    }

    private func receive(_ count: Int) -> [UInt8]? {
        let end = ProcessInfo.processInfo.systemUptime + 2
        var bytes: [UInt8] = []
        while bytes.count < count {
            let left = end - ProcessInfo.processInfo.systemUptime
            guard left > 0 else { return nil }
            do {
                bytes += try socket.read(upTo: min(count - bytes.count, 1 << 18), for: left) ?? []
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
    func signedWord(at offset: Int) -> Int { Int(Int16(truncatingIfNeeded: word(at: offset))) }
    func long(at offset: Int) -> UInt32 { UInt32(word(at: offset)) | UInt32(word(at: offset + 2)) << 16 }
}
#endif
