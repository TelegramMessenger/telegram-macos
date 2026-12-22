#if os(Linux)
import Glibc
#else
import Darwin
#endif
import Foundation
import LoomWireBytes

enum DuckWire {
    static let version: UInt16 = 1
    static let oldestVersion: UInt16 = 1
    static let maximumPayload = 80 * 1024
    static let maximumSide = 1024
    static let maximumSlots = 3
    static let maximumAdds = 32
    static let maximumName = 64
    static let maximumSlotPadding = 64 * 1024
    private static let frameHeaderSize = MemoryLayout<UInt32>.size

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
        var out = [UInt8](repeating: 0, count: frameHeaderSize)
        switch message {
        case let .hello(hello):
            out.append(1)
            out.appendWord(hello.version)
            out.appendDimensions(width: hello.width, height: hello.height)
            out.append(UInt8(clamping: hello.slots))
            out.append(hello.colorSpace.rawValue)
        case let .welcome(welcome):
            out.append(2)
            out.appendWord(welcome.version)
            out.appendWord(welcome.oldest)
            out.append(welcome.status.rawValue)
            out.append(UInt8(clamping: welcome.slots))
            out.appendDimensions(width: welcome.width, height: welcome.height)
            out.appendWord(UInt32(clamping: welcome.slotBytes))
            out.append(welcome.converts ? 1 : 0)
        case let .render(render):
            out.append(3)
            out.appendWord(render.sequence)
            out.append(UInt8(clamping: render.slot))
            out.appendDimensions(width: render.width, height: render.height)
            out.append(render.style)
            out.appendWord(render.sample.bitPattern)
            out.appendWord(render.dim.bitPattern)
            out.appendWord(render.lookX.bitPattern)
            out.appendWord(render.lookY.bitPattern)
            out.appendWireName(render.pose)
            let adds = render.adds.prefix(maximumAdds)
            out.append(UInt8(adds.count))
            for add in adds {
                out.appendWireName(add.name)
                out.appendWord(add.value.bitPattern)
            }
        case let .rendered(rendered):
            out.append(4)
            out.appendWord(rendered.sequence)
            out.append(UInt8(clamping: rendered.slot))
            out.append(rendered.status.rawValue)
            out.appendDimensions(width: rendered.width, height: rendered.height)
            out.append((rendered.converted ? 1 : 0) | (rendered.beak != nil ? 2 : 0))
            out.appendWord((rendered.beak?.x ?? 0).bitPattern)
            out.appendWord((rendered.beak?.y ?? 0).bitPattern)
            out.appendWord(rendered.micros)
        }
        let length = UInt32(out.count - frameHeaderSize)
        for index in 0 ..< frameHeaderSize {
            out[index] = UInt8(truncatingIfNeeded: length >> (index * 8))
        }
        return Data(out)
    }

    static func decode(_ payload: Data) -> Message? {
        var input = Reader(payload)
        guard let kind = input.word(UInt8.self) else {
            return nil
        }
        let message: Message?
        switch kind {
        case 1:
            guard let version = input.word(UInt16.self), let size = input.dimensions(), let slots = input.word(UInt8.self),
                  let raw = input.word(UInt8.self), let space = ColorSpace(rawValue: raw) else {
                return nil
            }
            message = .hello(Hello(version: version, width: size.width, height: size.height, slots: Int(slots), colorSpace: space))
        case 2:
            guard let version = input.word(UInt16.self), let oldest = input.word(UInt16.self),
                  let raw = input.word(UInt8.self), let status = WelcomeStatus(rawValue: raw), let slots = input.word(UInt8.self),
                  let size = input.dimensions(), let slotBytes = input.word(UInt32.self), let converts = input.word(UInt8.self) else {
                return nil
            }
            message = .welcome(Welcome(version: version, oldest: oldest, status: status, slots: Int(slots), width: size.width, height: size.height, slotBytes: Int(slotBytes), converts: converts != 0))
        case 3:
            guard let sequence = input.word(UInt32.self), let slot = input.word(UInt8.self), let size = input.dimensions(),
                  let style = input.word(UInt8.self), let sample = input.f64(), let dim = input.f32(), let lookX = input.f32(),
                  let lookY = input.f32(), let pose = input.name(), let count = input.word(UInt8.self), Int(count) <= maximumAdds else {
                return nil
            }
            var adds: [Add] = []
            for _ in 0 ..< Int(count) {
                guard let name = input.name(), let value = input.f32() else {
                    return nil
                }
                adds.append(Add(name: name, value: value))
            }
            message = .render(Render(sequence: sequence, slot: Int(slot), width: size.width, height: size.height, style: style, pose: pose, sample: sample, dim: dim, lookX: lookX, lookY: lookY, adds: adds))
        case 4:
            guard let sequence = input.word(UInt32.self), let slot = input.word(UInt8.self),
                  let raw = input.word(UInt8.self), let status = RenderStatus(rawValue: raw), let size = input.dimensions(),
                  let flags = input.word(UInt8.self), let beakX = input.f32(), let beakY = input.f32(),
                  let micros = input.word(UInt32.self) else {
                return nil
            }
            message = .rendered(Rendered(sequence: sequence, slot: Int(slot), status: status, width: size.width, height: size.height, converted: flags & 1 != 0, beak: flags & 2 != 0 ? SIMD2<Float>(beakX, beakY) : nil, micros: micros))
        default:
            return nil
        }
        return input.atEnd ? message : nil
    }

    struct Framer {
        private var buffer = Data()
        private(set) var broken = false

        mutating func feed<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 {
            buffer.append(contentsOf: bytes)
        }

        mutating func next() -> Message? {
            guard !broken, buffer.count >= frameHeaderSize else {
                return nil
            }
            let length = Int(LoomWireBytes.word(buffer, at: buffer.startIndex, as: UInt32.self))
            guard length > 0, length <= DuckWire.maximumPayload else {
                broken = true
                return nil
            }
            guard buffer.count >= frameHeaderSize + length else {
                return nil
            }
            let start = buffer.startIndex
            let end = start + frameHeaderSize + length
            let payload = buffer.subdata(in: start + frameHeaderSize ..< end)
            buffer.removeSubrange(start ..< end)
            guard let message = DuckWire.decode(payload) else {
                broken = true
                return nil
            }
            return message
        }
    }

    static func send(_ fd: Int32, _ data: Data) -> Bool {
        var pending = [UInt8](data)
        while !pending.isEmpty {
            #if os(Linux)
            let sent = Glibc.send(fd, pending, pending.count, 0)
            #else
            let sent = Darwin.send(fd, pending, pending.count, 0)
            #endif
            if sent < 0, errno == EINTR {
                continue
            }
            guard sent > 0 else {
                return false
            }
            pending.removeFirst(sent)
        }
        return true
    }

    static func rightsControl(passing descriptors: [Int32]) -> [UInt8] {
        let length = controlHeader + descriptors.count * descriptorSize
        var control: [UInt8] = []
        control.appendNativeWord(UInt64(length), width: controlLengthWidth)
        control.appendWord(UInt32(bitPattern: Int32(SOL_SOCKET)))
        control.appendWord(UInt32(bitPattern: Int32(SCM_RIGHTS)))
        for descriptor in descriptors {
            control.appendWord(UInt32(bitPattern: descriptor))
        }
        return control
    }

    static func passedDescriptors(in control: [UInt8], length receivedLength: Int, truncated: Bool) -> (descriptors: [Int32], valid: Bool) {
        var passed: [Int32] = []
        var valid = !truncated
        guard receivedLength > 0 else {
            return (passed, valid)
        }
        let bounded = min(receivedLength, control.count)
        guard bounded >= controlHeader else {
            return (passed, false)
        }
        guard let declaredWord = control.nativeWord(at: 0, width: controlLengthWidth), declaredWord <= UInt64(Int.max) else {
            return (passed, false)
        }
        let declared = Int(declaredWord)
        let level = Int32(bitPattern: control.word(at: controlLengthWidth))
        let type = Int32(bitPattern: control.word(at: controlTypeOffset))
        let length = min(declared, bounded)
        if level == SOL_SOCKET, type == SCM_RIGHTS, length > controlHeader {
            for index in 0 ..< (length - controlHeader) / descriptorSize {
                passed.append(Int32(bitPattern: control.word(at: controlHeader + index * descriptorSize)))
            }
        }
        if level != SOL_SOCKET || type != SCM_RIGHTS || declared != controlLength || (receivedLength != controlLength && receivedLength != alignedControlLength) || passed.count != 1 {
            valid = false
        }
        return (passed, valid)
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
                #if os(Linux)
                message.msg_controllen = space
                #else
                message.msg_controllen = socklen_t(space)
                #endif
                var received = recvmsg(fd, &message, 0)
                while received < 0, errno == EINTR {
                    #if os(Linux)
                    message.msg_controllen = space
                    #else
                    message.msg_controllen = socklen_t(space)
                    #endif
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
        var received = [UInt8](repeating: 0, count: min(controlLength, space))
        memcpy(&received, control, received.count)
        let rights = passedDescriptors(in: received, length: controlLength, truncated: flags & Int32(MSG_CTRUNC) != 0)
        guard rights.valid else {
            for descriptor in rights.descriptors where descriptor >= 0 && fcntl(descriptor, F_GETFD) != -1 {
                close(descriptor)
            }
            return -1
        }
        descriptors.append(contentsOf: rights.descriptors)
        if count > 0 {
            framer.feed(bytes[0 ..< count])
        }
        return count
    }

    private static let controlHeader = MemoryLayout<cmsghdr>.size
    private static let controlLengthWidth = MemoryLayout<cmsghdr>.offset(of: \.cmsg_level) ?? (controlHeader - 2 * MemoryLayout<Int32>.size)
    private static let controlTypeOffset = MemoryLayout<cmsghdr>.offset(of: \.cmsg_type) ?? (controlLengthWidth + MemoryLayout<Int32>.size)
    private static let descriptorSize = MemoryLayout<Int32>.size
    private static let controlLength = controlHeader + descriptorSize
    private static let alignedControlLength = (controlLength + MemoryLayout<cmsghdr>.alignment - 1) & ~(MemoryLayout<cmsghdr>.alignment - 1)
    private static let receiveSpace = 2048

    private struct Reader {
        let data: Data
        private var index: Int

        init(_ data: Data) {
            self.data = data
            self.index = data.startIndex
        }

        var atEnd: Bool { index == data.endIndex }

        private mutating func take(_ count: Int) -> Range<Int>? {
            guard count <= data.endIndex - index else { return nil }
            let start = index
            index += count
            return start ..< index
        }

        mutating func word<Word: FixedWidthInteger & UnsignedInteger>(_ type: Word.Type) -> Word? {
            guard let range = take(MemoryLayout<Word>.size) else { return nil }
            return LoomWireBytes.word(data, at: range.lowerBound, as: type)
        }

        mutating func dimensions() -> (width: Int, height: Int)? {
            guard let width = word(UInt16.self), let height = word(UInt16.self) else { return nil }
            return (Int(width), Int(height))
        }

        mutating func f32() -> Float? {
            word(UInt32.self).map(Float.init(bitPattern:))
        }

        mutating func f64() -> Double? {
            word(UInt64.self).map(Double.init(bitPattern:))
        }

        mutating func name() -> String? {
            guard let count = word(UInt8.self), Int(count) <= DuckWire.maximumName, let raw = take(Int(count)) else {
                return nil
            }
            return String(data: data.subdata(in: raw), encoding: .utf8)
        }
    }
}

private extension Array where Element == UInt8 {
    func word(at offset: Int) -> UInt32 {
        return UInt32(self[offset]) | UInt32(self[offset + 1]) << 8 | UInt32(self[offset + 2]) << 16 | UInt32(self[offset + 3]) << 24
    }

    func nativeWord(at offset: Int, width: Int) -> UInt64? {
        guard width == 4 || width == 8 else { return nil }
        var value: UInt64 = 0
        for index in 0 ..< width {
            value |= UInt64(self[offset + index]) << (index * 8)
        }
        return value
    }

    mutating func appendNativeWord(_ value: UInt64, width: Int) {
        for index in 0 ..< width {
            append(UInt8(truncatingIfNeeded: value >> (index * 8)))
        }
    }

    mutating func appendWord<Word: FixedWidthInteger & UnsignedInteger>(_ value: Word) {
        for index in 0..<MemoryLayout<Word>.size {
            append(UInt8(truncatingIfNeeded: value >> (index * 8)))
        }
    }

    mutating func appendDimensions(width: Int, height: Int) {
        appendWord(UInt16(clamping: width))
        appendWord(UInt16(clamping: height))
    }

    mutating func appendWireName(_ value: String) {
        var utf8 = Array(value.utf8.prefix(DuckWire.maximumName))
        while !utf8.isEmpty, String(bytes: utf8, encoding: .utf8) == nil {
            utf8.removeLast()
        }
        append(UInt8(utf8.count))
        append(contentsOf: utf8)
    }
}
