#if os(Linux)
import Foundation
import PlatformServices

public final class LinuxX11ShareServer: LinuxX11ShareSystem, LinuxDisplaySource, LinuxWindowSource, LinuxWindowStacking {
    private let display: LinuxX11Display
    private let authority: URL

    public init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let display = LinuxX11Display(environment: environment) else { return nil }
        self.display = display
        authority = URL(fileURLWithPath: environment["XAUTHORITY"] ?? (environment["HOME"] ?? "") + "/.Xauthority")
    }

    public func read() -> (monitors: [LinuxX11ShareMonitor], windowsFromFrontToBack: [LinuxX11ShareWindow]) {
        guard let connection = connect() else { return ([], []) }
        return (connection.monitors(), connection.windowsFromFrontToBack())
    }

    public func currentMonitors() -> [LinuxMonitor] {
        connect()?.monitors().map(\.monitor) ?? []
    }

    public func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        connect()?.watchRandrEvents(handler) ?? PlatformBlockObservation {}
    }

    public func window(_ handle: UInt) -> LinuxWindowDetails? {
        guard handle > 0, handle <= UInt(UInt32.max) else { return nil }
        return connect()?.window(UInt32(handle), handle: handle)
    }

    public func windowNumber(at screenPoint: CGPoint, below number: Int, in layout: LinuxDisplayLayout) -> Int {
        if number > 0 && number > Int(UInt32.max) { return 0 }
        let target: UInt32? = number > 0 ? UInt32(number) : nil
        return connect()?.windowNumber(at: screenPoint, below: target, in: layout) ?? 0
    }

    private func connect() -> LinuxX11Connection? {
        var name = [CChar](repeating: 0, count: 256)
        gethostname(&name, name.count - 1)
        let host = name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let cookie = display.cookie(in: [UInt8]((try? Data(contentsOf: authority)) ?? Data()), host: host)
        return LinuxX11Connection(path: display.socketPath, screen: display.screen, cookie: cookie)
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
        let areaValues = numbers(root, atom("_NET_WORKAREA"))
        let workArea: LinuxRect? = areaValues.count >= 4
            ? LinuxRect(x: Double(areaValues[0]), y: Double(areaValues[1]), width: Double(areaValues[2]), height: Double(areaValues[3]))
            : nil
        let scale = LinuxX11Display.scale(fromResources: text(root, 23))
        let whole = [LinuxX11ShareMonitor(number: 0, monitor: LinuxMonitor(name: "", geometry: LinuxRect(x: 0, y: 0, width: Double(rootSize.width), height: Double(rootSize.height)), workArea: workArea, scale: scale))]
        guard let opcode = randrOpcode(),
              let version = reply(opcode, 0, Self.long(1) + Self.long(5)), version.long(at: 8) > 1 || version.long(at: 8) == 1 && version.long(at: 12) >= 5,
              let list = reply(opcode, 42, Self.long(root) + [1, 0, 0, 0]) else { return whole }
        var offset = 32
        return (0 ..< min(Int(list.long(at: 12)), 64)).map { _ in
            let start = offset
            offset += 24 + 4 * list.word(at: start + 6)
            let geometry = LinuxRect(x: Double(Int16(truncatingIfNeeded: list.word(at: start + 8))), y: Double(Int16(truncatingIfNeeded: list.word(at: start + 10))),
                                     width: Double(list.word(at: start + 12)), height: Double(list.word(at: start + 14)))
            let atom = list.long(at: start)
            return LinuxX11ShareMonitor(number: Int(atom), monitor: LinuxMonitor(name: name(of: atom), geometry: geometry, workArea: workArea, scale: scale, isPrimary: list.byte(at: start + 4) != 0))
        }
    }

    func watchRandrEvents(_ handler: @escaping () -> Void) -> PlatformObservation? {
        guard let opcode = randrOpcode(), send(opcode, 4, Self.long(root) + Self.word(7) + Self.word(0)) else { return nil }
        let fd = socket.number
        let queue = DispatchQueue(label: "LinuxX11DisplayObserver")
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        let retained = self
        source.setEventHandler {
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = Self.drain(&buffer, from: fd)
            if count > 0 {
                handler()
            } else if count == 0 || (errno != EAGAIN && errno != EINTR) {
                source.cancel()
            }
        }
        source.setCancelHandler {
            withExtendedLifetime(retained) {}
        }
        source.resume()
        return PlatformBlockObservation { source.cancel() }
    }

    func windowsFromFrontToBack() -> [LinuxX11ShareWindow] {
        let state = atom("WM_STATE"), type = atom("_NET_WM_WINDOW_TYPE"), normal = atom("_NET_WM_WINDOW_TYPE_NORMAL")
        let states = atom("_NET_WM_STATE"), skipsTaskbar = atom("_NET_WM_STATE_SKIP_TASKBAR")
        let process = atom("_NET_WM_PID"), fullName = atom("_NET_WM_NAME")
        return stackingList().reversed().compactMap { window in
            guard let geometry = reply(14, 0, Self.long(window)) else { return nil }
            let types = numbers(window, type)
            return LinuxX11ShareWindow(number: window, processIdentifier: numbers(window, process).first.map { Int32(bitPattern: $0) },
                                       isShown: numbers(window, state).first == 1, isOfNormalType: types.isEmpty ? nil : types.contains(normal),
                                       instanceName: text(window, 67), skipsTaskbar: numbers(window, states).contains(skipsTaskbar),
                                       name: text(window, 39), fullName: LinuxX11Display.text(property(window, fullName).value),
                                       width: geometry.word(at: 16), height: geometry.word(at: 18))
        }
    }

    func window(_ id: UInt32, handle: UInt) -> LinuxWindowDetails? {
        let pidAtom = atom("_NET_WM_PID"), extentsAtom = atom("_NET_FRAME_EXTENTS"), wmStateAtom = atom("WM_STATE")
        let stateAtom = atom("_NET_WM_STATE"), hiddenAtom = atom("_NET_WM_STATE_HIDDEN"), aboveAtom = atom("_NET_WM_STATE_ABOVE")
        let typeAtom = atom("_NET_WM_WINDOW_TYPE"), utilityAtom = atom("_NET_WM_WINDOW_TYPE_UTILITY"), dockAtom = atom("_NET_WM_WINDOW_TYPE_DOCK")
        let nameAtom = atom("_NET_WM_NAME")
        guard let attributes = attributes(id), let bounds = frameBounds(of: id, extents: extentsAtom) else { return nil }
        let pid = numbers(id, pidAtom).first.flatMap { $0 <= UInt32(Int32.max) ? Int32($0) : nil } ?? 0
        let states = numbers(id, stateAtom), types = numbers(id, typeAtom)
        let transientFor = numbers(id, 68).first ?? 0
        let netTitle = LinuxX11Display.text(property(id, nameAtom).value)
        let title = netTitle.isEmpty ? text(id, 39) : netTitle
        let record = LinuxWindowRecord(
            handle: handle,
            processIdentifier: pid,
            applicationName: LinuxX11Display.className(property(id, 67).value),
            isVisible: attributes.isViewable,
            isMinimized: wmStateAtom != 0 && numbers(id, wmStateAtom).first == 3,
            isHidden: hiddenAtom != 0 && states.contains(hiddenAtom),
            isTopLevel: !attributes.overrideRedirect && transientFor == 0,
            isUtility: (utilityAtom != 0 && types.contains(utilityAtom)) || (dockAtom != 0 && types.contains(dockAtom))
        )
        return LinuxWindowDetails(window: record, title: title.isEmpty ? nil : title, frameBounds: bounds, isAbove: aboveAtom != 0 && states.contains(aboveAtom))
    }

    func windowNumber(at screenPoint: CGPoint, below target: UInt32?, in layout: LinuxDisplayLayout) -> Int {
        let extentsAtom = atom("_NET_FRAME_EXTENTS"), stateAtom = atom("_NET_WM_STATE"), hiddenAtom = atom("_NET_WM_STATE_HIDDEN")
        let pidAtom = atom("_NET_WM_PID"), wmStateAtom = atom("WM_STATE")
        let listed = stackingList()
        let topDown: [UInt32]
        let candidates: [UInt32]
        if !listed.isEmpty {
            topDown = listed.reversed()
            if let target {
                if let index = topDown.firstIndex(of: target) {
                    candidates = Array(topDown[(index + 1)...])
                } else {
                    candidates = stackingFromTree(below: target, pidAtom: pidAtom)
                }
            } else {
                candidates = topDown
            }
        } else {
            candidates = stackingFromTree(below: target, pidAtom: pidAtom)
        }
        for id in candidates {
            guard let attributes = attributes(id), attributes.isViewable else { continue }
            if hiddenAtom != 0 && numbers(id, stateAtom).contains(hiddenAtom) { continue }
            if wmStateAtom != 0 && numbers(id, wmStateAtom).first == 3 { continue }
            guard let bounds = frameBounds(of: id, extents: extentsAtom), !bounds.isEmpty, let frame = layout.frame(of: bounds) else { continue }
            let left = Double(frame.origin.x), top = Double(frame.origin.y)
            let logical = PlatformWindowBounds(left: left, top: top, right: left + Double(frame.size.width), bottom: top + Double(frame.size.height))
            if logical.contains(x: Double(screenPoint.x), y: Double(screenPoint.y)) {
                return Int(id)
            }
        }
        return 0
    }

    private func stackingList() -> [UInt32] {
        let list = numbers(root, atom("_NET_CLIENT_LIST_STACKING"))
        return list.isEmpty ? numbers(root, atom("_NET_CLIENT_LIST")) : list
    }

    private func stackingFromTree(below target: UInt32?, pidAtom: UInt32) -> [UInt32] {
        let resolved = queryTree(root).reversed().map { unwrapClientWindow($0, pidAtom: pidAtom) }
        guard let target else { return resolved }
        guard let index = resolved.firstIndex(of: target) else { return [] }
        return Array(resolved[(index + 1)...])
    }

    private func unwrapClientWindow(_ candidate: UInt32, pidAtom: UInt32) -> UInt32 {
        if hasClientMarker(candidate, pidAtom: pidAtom) { return candidate }
        var current = candidate
        for _ in 0 ..< 2 {
            let children = queryTree(current)
            guard !children.isEmpty else { return candidate }
            for child in children.reversed() where hasClientMarker(child, pidAtom: pidAtom) { return child }
            guard children.count == 1 else { return candidate }
            current = children[0]
        }
        return candidate
    }

    private func hasClientMarker(_ window: UInt32, pidAtom: UInt32) -> Bool {
        !numbers(window, pidAtom).isEmpty || LinuxX11Display.className(property(window, 67).value) != nil
    }

    private func frameBounds(of window: UInt32, extents extentsAtom: UInt32) -> LinuxRect? {
        guard let geometry = reply(14, 0, Self.long(window)),
              let origin = translateOrigin(of: window) else { return nil }
        let extents = numbers(window, extentsAtom)
        let left = extents.count == 4 ? Double(extents[0]) : 0
        let right = extents.count == 4 ? Double(extents[1]) : 0
        let top = extents.count == 4 ? Double(extents[2]) : 0
        let bottom = extents.count == 4 ? Double(extents[3]) : 0
        return LinuxRect(x: Double(origin.x) - left, y: Double(origin.y) - top,
                         width: Double(geometry.word(at: 16)) + left + right, height: Double(geometry.word(at: 18)) + top + bottom)
    }

    private func randrOpcode() -> UInt8? {
        let extensionName = [UInt8]("RANDR".utf8)
        guard let randr = reply(98, 0, Self.word(extensionName.count) + Self.word(0) + extensionName), randr.byte(at: 8) != 0 else { return nil }
        return randr.byte(at: 9)
    }

    private func attributes(_ window: UInt32) -> (isViewable: Bool, overrideRedirect: Bool)? {
        guard let reply = reply(3, 0, Self.long(window)) else { return nil }
        return (reply.byte(at: 26) == 2, reply.byte(at: 27) != 0)
    }

    private func translateOrigin(of window: UInt32) -> (x: Int, y: Int)? {
        guard let reply = reply(40, 0, Self.long(window) + Self.long(root) + [0, 0, 0, 0]), reply.byte(at: 1) != 0 else { return nil }
        return (Int(Int16(truncatingIfNeeded: reply.word(at: 12))), Int(Int16(truncatingIfNeeded: reply.word(at: 14))))
    }

    private func queryTree(_ window: UInt32) -> [UInt32] {
        guard let reply = reply(15, 0, Self.long(window)) else { return [] }
        let count = reply.word(at: 16)
        guard 32 + count * 4 <= reply.count else { return [] }
        return (0 ..< count).map { reply.long(at: 32 + $0 * 4) }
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
        let unit = Int(reply.byte(at: 1)) / 8
        let count = Int(reply.long(at: 16))
        guard unit > 0, count >= 0 else { return (0, []) }
        return (reply.long(at: 8), reply.dropFirst(32).prefix(count * unit))
    }

    private func numbers(_ window: UInt32, _ property: UInt32) -> [UInt32] {
        let value = [UInt8](self.property(window, property).value)
        return stride(from: 0, to: value.count - (value.count % 4), by: 4).map { value.long(at: $0) }
    }

    private func text(_ window: UInt32, _ property: UInt32) -> String {
        let (type, value) = self.property(window, property)
        return LinuxX11Display.text(value, isLatin1: type == 31)
    }

    private func send(_ opcode: UInt8, _ detail: UInt8, _ body: [UInt8]) -> Bool {
        let padded = Self.padded(body)
        guard HandoverSocket.write([opcode, detail] + Self.word(1 + padded.count / 4) + padded, to: socket) else { return false }
        sequence &+= 1
        return true
    }

    private func reply(_ opcode: UInt8, _ detail: UInt8, _ body: [UInt8]) -> [UInt8]? {
        guard send(opcode, detail, body) else { return nil }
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

    private static func drain(_ bytes: inout [UInt8], from fd: Int32) -> Int {
        recv(fd, &bytes, bytes.count, Int32(MSG_DONTWAIT))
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
