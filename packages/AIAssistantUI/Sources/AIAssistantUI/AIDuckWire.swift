import Darwin
import Foundation

enum DuckWire {
    static let version: UInt16 = 1
    static let oldestVersion: UInt16 = 1
    static let maximumPayload = 80 * 1024
    static let maximumSide = 1024
    static let maximumSlots = 3
    static let maximumAdds = 32
    static let maximumName = 64
    static let maximumSlotPadding = 64 * 1024

    enum ColorSpace: UInt8 {
        case sRGB = 0
        case displayP3 = 1
    }

    struct Hello: Equatable {
        var version: UInt16 = DuckWire.version
        var width: Int
        var height: Int
        var slots: Int
        var colorSpace: ColorSpace = .sRGB
    }

    enum WelcomeStatus: UInt8 {
        case ok = 0
        case unsupportedVersion = 1
        case badConfiguration = 2
        case unavailable = 3
    }

    struct Welcome: Equatable {
        var version: UInt16 = DuckWire.version
        var oldest: UInt16 = DuckWire.oldestVersion
        var status: WelcomeStatus
        var slots: Int = 0
        var width: Int = 0
        var height: Int = 0
        var slotBytes: Int = 0
        var converts: Bool = false
    }

    struct Add: Equatable {
        var name: String
        var value: Float
    }

    struct Render: Equatable {
        var sequence: UInt32
        var slot: Int
        var width: Int
        var height: Int
        var style: UInt8
        var pose: String
        var sample: Double
        var dim: Float = 0
        var lookX: Float = 0
        var lookY: Float = 0
        var adds: [Add] = []
    }

    enum RenderStatus: UInt8 {
        case ok = 0
        case noModel = 1
        case unknownPose = 2
        case failed = 3
        case badRequest = 4
    }

    struct Rendered: Equatable {
        var sequence: UInt32
        var slot: Int
        var status: RenderStatus
        var width: Int = 0
        var height: Int = 0
        var converted: Bool = false
        var beak: SIMD2<Float>? = nil
        var micros: UInt32 = 0
    }

    enum Message: Equatable {
        case hello(Hello)
        case welcome(Welcome)
        case render(Render)
        case rendered(Rendered)
    }

    static func validSize(_ width: Int, _ height: Int) -> Bool {
        return width > 0 && height > 0 && width <= maximumSide && height <= maximumSide
    }

    static func encode(_ message: Message) -> Data {
        var out = Writer()
        switch message {
        case let .hello(hello):
            out.u8(1)
            out.u16(hello.version)
            out.u16(UInt16(clamping: hello.width))
            out.u16(UInt16(clamping: hello.height))
            out.u8(UInt8(clamping: hello.slots))
            out.u8(hello.colorSpace.rawValue)
        case let .welcome(welcome):
            out.u8(2)
            out.u16(welcome.version)
            out.u16(welcome.oldest)
            out.u8(welcome.status.rawValue)
            out.u8(UInt8(clamping: welcome.slots))
            out.u16(UInt16(clamping: welcome.width))
            out.u16(UInt16(clamping: welcome.height))
            out.u32(UInt32(clamping: welcome.slotBytes))
            out.u8(welcome.converts ? 1 : 0)
        case let .render(render):
            out.u8(3)
            out.u32(render.sequence)
            out.u8(UInt8(clamping: render.slot))
            out.u16(UInt16(clamping: render.width))
            out.u16(UInt16(clamping: render.height))
            out.u8(render.style)
            out.f64(render.sample)
            out.f32(render.dim)
            out.f32(render.lookX)
            out.f32(render.lookY)
            out.name(render.pose)
            let adds = render.adds.prefix(maximumAdds)
            out.u8(UInt8(adds.count))
            for add in adds {
                out.name(add.name)
                out.f32(add.value)
            }
        case let .rendered(rendered):
            out.u8(4)
            out.u32(rendered.sequence)
            out.u8(UInt8(clamping: rendered.slot))
            out.u8(rendered.status.rawValue)
            out.u16(UInt16(clamping: rendered.width))
            out.u16(UInt16(clamping: rendered.height))
            out.u8((rendered.converted ? 1 : 0) | (rendered.beak != nil ? 2 : 0))
            out.f32(rendered.beak?.x ?? 0)
            out.f32(rendered.beak?.y ?? 0)
            out.u32(rendered.micros)
        }
        var framed = Data(capacity: out.data.count + 4)
        var length = UInt32(out.data.count).littleEndian
        withUnsafeBytes(of: &length) { framed.append(contentsOf: $0) }
        framed.append(out.data)
        return framed
    }

    static func decode(_ payload: Data) -> Message? {
        var input = Reader(payload)
        guard let kind = input.u8() else {
            return nil
        }
        let message: Message?
        switch kind {
        case 1:
            guard let version = input.u16(), let width = input.u16(), let height = input.u16(), let slots = input.u8(), let raw = input.u8(), let space = ColorSpace(rawValue: raw) else {
                return nil
            }
            message = .hello(Hello(version: version, width: Int(width), height: Int(height), slots: Int(slots), colorSpace: space))
        case 2:
            guard let version = input.u16(), let oldest = input.u16(), let raw = input.u8(), let status = WelcomeStatus(rawValue: raw), let slots = input.u8(), let width = input.u16(), let height = input.u16(), let slotBytes = input.u32(), let converts = input.u8() else {
                return nil
            }
            message = .welcome(Welcome(version: version, oldest: oldest, status: status, slots: Int(slots), width: Int(width), height: Int(height), slotBytes: Int(slotBytes), converts: converts != 0))
        case 3:
            guard let sequence = input.u32(), let slot = input.u8(), let width = input.u16(), let height = input.u16(), let style = input.u8(), let sample = input.f64(), let dim = input.f32(), let lookX = input.f32(), let lookY = input.f32(), let pose = input.name(), let count = input.u8(), Int(count) <= maximumAdds else {
                return nil
            }
            var adds: [Add] = []
            for _ in 0 ..< Int(count) {
                guard let name = input.name(), let value = input.f32() else {
                    return nil
                }
                adds.append(Add(name: name, value: value))
            }
            message = .render(Render(sequence: sequence, slot: Int(slot), width: Int(width), height: Int(height), style: style, pose: pose, sample: sample, dim: dim, lookX: lookX, lookY: lookY, adds: adds))
        case 4:
            guard let sequence = input.u32(), let slot = input.u8(), let raw = input.u8(), let status = RenderStatus(rawValue: raw), let width = input.u16(), let height = input.u16(), let flags = input.u8(), let beakX = input.f32(), let beakY = input.f32(), let micros = input.u32() else {
                return nil
            }
            message = .rendered(Rendered(sequence: sequence, slot: Int(slot), status: status, width: Int(width), height: Int(height), converted: flags & 1 != 0, beak: flags & 2 != 0 ? SIMD2<Float>(beakX, beakY) : nil, micros: micros))
        default:
            return nil
        }
        return input.atEnd ? message : nil
    }

    struct Framer {
        private var buffer = Data()
        private(set) var broken = false

        mutating func feed(_ bytes: UnsafeRawBufferPointer) {
            buffer.append(contentsOf: bytes)
        }

        mutating func next() -> Message? {
            guard !broken, buffer.count >= 4 else {
                return nil
            }
            let length = buffer.withUnsafeBytes { Int(UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))) }
            guard length > 0, length <= DuckWire.maximumPayload else {
                broken = true
                return nil
            }
            guard buffer.count >= 4 + length else {
                return nil
            }
            let start = buffer.startIndex
            let payload = buffer.subdata(in: start + 4 ..< start + 4 + length)
            buffer.removeSubrange(start ..< start + 4 + length)
            guard let message = DuckWire.decode(payload) else {
                broken = true
                return nil
            }
            return message
        }
    }

    static func send(_ fd: Int32, _ data: Data, passing descriptor: Int32? = nil) -> Bool {
        return data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else {
                return false
            }
            var offset = 0
            if let descriptor {
                var vector = iovec(iov_base: UnsafeMutableRawPointer(mutating: base), iov_len: raw.count)
                let space = Int(DuckWire.controlSpace)
                let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: 8)
                defer { control.deallocate() }
                memset(control, 0, space)
                let header = control.assumingMemoryBound(to: cmsghdr.self)
                header.pointee.cmsg_len = socklen_t(DuckWire.controlLength)
                header.pointee.cmsg_level = SOL_SOCKET
                header.pointee.cmsg_type = SCM_RIGHTS
                (control + MemoryLayout<cmsghdr>.size).storeBytes(of: descriptor, as: Int32.self)
                var message = msghdr()
                let sent = withUnsafeMutablePointer(to: &vector) { pointer -> Int in
                    message.msg_iov = pointer
                    message.msg_iovlen = 1
                    message.msg_control = control
                    message.msg_controllen = socklen_t(space)
                    return sendmsg(fd, &message, 0)
                }
                guard sent > 0 else {
                    return false
                }
                offset = sent
            }
            while offset < raw.count {
                let sent = Darwin.send(fd, base + offset, raw.count - offset, 0)
                if sent < 0, errno == EINTR {
                    continue
                }
                guard sent > 0 else {
                    return false
                }
                offset += sent
            }
            return true
        }
    }

    static func receive(_ fd: Int32, into framer: inout Framer, descriptors: inout [Int32]) -> Int {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let space = DuckWire.receiveSpace
        let control = UnsafeMutableRawPointer.allocate(byteCount: space, alignment: 8)
        defer { control.deallocate() }
        memset(control, 0, space)
        var flags: Int32 = 0
        var controlLength = 0
        let count = bytes.withUnsafeMutableBytes { raw -> Int in
            var vector = iovec(iov_base: raw.baseAddress, iov_len: raw.count)
            return withUnsafeMutablePointer(to: &vector) { pointer -> Int in
                var message = msghdr()
                message.msg_iov = pointer
                message.msg_iovlen = 1
                message.msg_control = control
                message.msg_controllen = socklen_t(space)
                var received = recvmsg(fd, &message, 0)
                while received < 0, errno == EINTR {
                    message.msg_controllen = socklen_t(space)
                    received = recvmsg(fd, &message, 0)
                }
                if received >= 0 {
                    flags = message.msg_flags
                    controlLength = Int(message.msg_controllen)
                }
                return received
            }
        }
        guard count >= 0 else {
            return count
        }
        let header = MemoryLayout<cmsghdr>.size
        var passed: [Int32] = []
        var valid = flags & MSG_CTRUNC == 0
        if controlLength > 0 {
            let bounded = min(controlLength, space)
            if bounded < header {
                valid = false
            } else {
                let level = control.load(fromByteOffset: 4, as: Int32.self)
                let type = control.load(fromByteOffset: 8, as: Int32.self)
                let declared = Int(control.load(as: UInt32.self))
                let length = min(declared, bounded)
                if level == SOL_SOCKET, type == SCM_RIGHTS, length > header {
                    for index in 0 ..< (length - header) / MemoryLayout<Int32>.size {
                        passed.append(control.load(fromByteOffset: header + index * MemoryLayout<Int32>.size, as: Int32.self))
                    }
                }
                if level != SOL_SOCKET || type != SCM_RIGHTS || declared != DuckWire.controlLength || controlLength != DuckWire.controlLength || passed.count != 1 {
                    valid = false
                }
            }
        }
        guard valid else {
            for descriptor in passed where descriptor >= 0 && fcntl(descriptor, F_GETFD) != -1 {
                close(descriptor)
            }
            return -1
        }
        descriptors.append(contentsOf: passed)
        if count > 0 {
            bytes.withUnsafeBytes { framer.feed(UnsafeRawBufferPointer(rebasing: $0[0 ..< count])) }
        }
        return count
    }

    private static let controlLength = MemoryLayout<cmsghdr>.size + MemoryLayout<Int32>.size
    private static let controlSpace = (controlLength + 3) & ~3
    private static let receiveSpace = 2048

    private struct Writer {
        var data = Data()

        mutating func u8(_ value: UInt8) {
            data.append(value)
        }

        mutating func u16(_ value: UInt16) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }

        mutating func u32(_ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }

        mutating func f32(_ value: Float) {
            u32(value.bitPattern)
        }

        mutating func f64(_ value: Double) {
            var little = value.bitPattern.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }

        mutating func name(_ value: String) {
            var utf8 = Array(value.utf8.prefix(DuckWire.maximumName))
            while !utf8.isEmpty, String(bytes: utf8, encoding: .utf8) == nil {
                utf8.removeLast()
            }
            u8(UInt8(utf8.count))
            data.append(contentsOf: utf8)
        }
    }

    private struct Reader {
        let data: Data
        var offset = 0

        init(_ data: Data) {
            self.data = data
        }

        var atEnd: Bool {
            return offset == data.count
        }

        mutating func take(_ count: Int) -> Data? {
            guard count >= 0, count <= data.count - offset else {
                return nil
            }
            let start = data.startIndex + offset
            offset += count
            return data.subdata(in: start ..< start + count)
        }

        mutating func u8() -> UInt8? {
            return take(1)?.first
        }

        mutating func u16() -> UInt16? {
            return take(2).map { $0.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) } }
        }

        mutating func u32() -> UInt32? {
            return take(4).map { $0.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) } }
        }

        mutating func f32() -> Float? {
            return u32().map { Float(bitPattern: $0) }
        }

        mutating func f64() -> Double? {
            return take(8).map { $0.withUnsafeBytes { Double(bitPattern: UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self))) } }
        }

        mutating func name() -> String? {
            guard let count = u8(), Int(count) <= DuckWire.maximumName, let raw = take(Int(count)) else {
                return nil
            }
            return String(data: raw, encoding: .utf8)
        }
    }
}
