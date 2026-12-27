import Foundation
import TelegramRust

private func sendBytes(_ socket: Int32, _ bytes: [UInt8]) -> Int {
    #if os(Linux) || os(Android)
    return send(socket, bytes, bytes.count, Int32(MSG_NOSIGNAL))
    #else
    return send(socket, bytes, bytes.count, 0)
    #endif
}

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
        width > 0 && height > 0 && width <= maximumSide && height <= maximumSide
    }

    static func encode(_ message: Message) -> Data {
        var input: [UInt8] = []
        let capacity: Int
        switch message {
        case let .hello(h):
            input.reserveCapacity(28)
            input.append(1)
            input.appendLE(h.version)
            input.appendLE(Int64(h.width))
            input.appendLE(Int64(h.height))
            input.appendLE(Int64(h.slots))
            input.append(h.colorSpace.rawValue)
            capacity = 13
        case let .welcome(w):
            input.reserveCapacity(39)
            input.append(2)
            input.appendLE(w.version)
            input.appendLE(w.oldest)
            input.append(w.status.rawValue)
            input.appendLE(Int64(w.slots))
            input.appendLE(Int64(w.width))
            input.appendLE(Int64(w.height))
            input.appendLE(Int64(w.slotBytes))
            input.append(w.converts ? 1 : 0)
            capacity = 20
        case let .render(r):
            let adds = r.adds.prefix(maximumAdds)
            let poseLen = r.pose.utf8.count
            var addNames = 0
            var addOut = 0
            for add in adds {
                let len = add.name.utf8.count
                addNames += len
                addOut += 5 + min(maximumName, len)
            }
            input.reserveCapacity(58 + poseLen + adds.count * 8 + addNames)
            input.append(3)
            input.appendLE(r.sequence)
            input.appendLE(Int64(r.slot))
            input.appendLE(Int64(r.width))
            input.appendLE(Int64(r.height))
            input.append(r.style)
            input.appendLE(r.sample.bitPattern)
            input.appendLE(r.dim.bitPattern)
            input.appendLE(r.lookX.bitPattern)
            input.appendLE(r.lookY.bitPattern)
            input.appendSizedUTF8(r.pose)
            input.appendLE(UInt32(adds.count))
            for add in adds {
                input.appendSizedUTF8(add.name)
                input.appendLE(add.value.bitPattern)
            }
            capacity = 41 + min(maximumName, poseLen) + addOut
        case let .rendered(r):
            input.reserveCapacity(43)
            input.append(4)
            input.appendLE(r.sequence)
            input.appendLE(Int64(r.slot))
            input.append(r.status.rawValue)
            input.appendLE(Int64(r.width))
            input.appendLE(Int64(r.height))
            input.append((r.converted ? 1 : 0) | (r.beak != nil ? 2 : 0))
            input.appendLE((r.beak?.x ?? 0).bitPattern)
            input.appendLE((r.beak?.y ?? 0).bitPattern)
            input.appendLE(r.micros)
            capacity = 28
        }
        var out = [UInt8](repeating: 0, count: capacity)
        guard telegram_duck_wire_encode(0, input, input.count, &out, out.count) == TELEGRAM_RUST_DONE else { return Data() }
        let total = 4 + Int(out.nativeWord(at: 0, as: UInt32.self))
        if total < out.count { out.removeLast(out.count - total) }
        return Data(out)
    }

    static func decode(_ payload: Data) -> Message? {
        let raw = [UInt8](payload)
        var out = [UInt8](repeating: 0, count: raw.count + 4)
        guard telegram_duck_wire_decode(0, raw, raw.count, &out, out.count) == TELEGRAM_RUST_DONE else { return nil }
        var offset = 0
        return unpackFramed(out, at: &offset)
    }

    private static func unpackFramed(_ frames: [UInt8], at cursor: inout Int) -> Message? {
        let payloadLen = Int(frames.nativeWord(at: cursor, as: UInt32.self))
        var offset = cursor + 4
        cursor = offset + payloadLen
        func u8() -> UInt8 { defer { offset += 1 }; return frames[offset] }
        func u16() -> UInt16 { defer { offset += 2 }; return frames.nativeWord(at: offset, as: UInt16.self) }
        func u32() -> UInt32 { defer { offset += 4 }; return frames.nativeWord(at: offset, as: UInt32.self) }
        func f32() -> Float { Float(bitPattern: u32()) }
        func f64() -> Double { defer { offset += 8 }; return Double(bitPattern: frames.nativeWord(at: offset, as: UInt64.self)) }
        func name() -> String {
            let len = Int(u8())
            defer { offset += len }
            return String(decoding: frames[offset ..< offset + len], as: UTF8.self)
        }
        switch u8() {
        case 1:
            let version = u16(), width = Int(u16()), height = Int(u16()), slots = Int(u8())
            guard let space = ColorSpace(rawValue: u8()) else { return nil }
            return .hello(Hello(version: version, width: width, height: height, slots: slots, colorSpace: space))
        case 2:
            let version = u16(), oldest = u16()
            guard let status = WelcomeStatus(rawValue: u8()) else { return nil }
            return .welcome(Welcome(version: version, oldest: oldest, status: status, slots: Int(u8()), width: Int(u16()), height: Int(u16()), slotBytes: Int(u32()), converts: u8() != 0))
        case 3:
            let sequence = u32(), slot = Int(u8()), width = Int(u16()), height = Int(u16()), style = u8()
            let sample = f64(), dim = f32(), lookX = f32(), lookY = f32(), pose = name()
            let count = Int(u8())
            var adds: [Add] = []
            adds.reserveCapacity(count)
            for _ in 0 ..< count { adds.append(Add(name: name(), value: f32())) }
            return .render(Render(sequence: sequence, slot: slot, width: width, height: height, style: style, pose: pose, sample: sample, dim: dim, lookX: lookX, lookY: lookY, adds: adds))
        case 4:
            let sequence = u32(), slot = Int(u8())
            guard let status = RenderStatus(rawValue: u8()) else { return nil }
            let width = Int(u16()), height = Int(u16()), flags = u8(), beakX = f32(), beakY = f32(), micros = u32()
            return .rendered(Rendered(sequence: sequence, slot: slot, status: status, width: width, height: height, converted: flags & 1 != 0, beak: flags & 2 != 0 ? SIMD2<Float>(beakX, beakY) : nil, micros: micros))
        default:
            return nil
        }
    }

    struct Framer {
        private final class Handle {
            let id: UInt64
            init?() {
                let none: [UInt8] = []
                guard let id = telegram_duck_wire_framer_open(0, none, 0).object else { return nil }
                self.id = id
            }
            deinit { _ = loom_bridge_free(id) }
        }

        private var handle: Handle?
        private var scratch = [UInt8](repeating: 0, count: 512)
        private var pending: [UInt8] = []
        private var cursor = 0
        private var streamBroken = false
        private(set) var broken = false

        mutating func feed<Bytes: Sequence>(_ bytes: Bytes) where Bytes.Element == UInt8 {
            guard !broken, !streamBroken else { return }
            let raw = Array(bytes)
            guard !raw.isEmpty else { return }
            if handle == nil { handle = Handle() }
            guard let id = handle?.id else { streamBroken = true; return }
            let ok = telegram_duck_wire_framer_feed(id, raw, raw.count, &scratch, scratch.count) == TELEGRAM_RUST_DONE
            let written = Int(scratch.nativeWord(at: 0, as: UInt32.self))
            if scratch.nativeWord(at: 4, as: UInt32.self) != 0 { streamBroken = true }
            if cursor == pending.count {
                pending.removeAll(keepingCapacity: true)
                cursor = 0
            }
            if ok {
                if written > 0 { pending.append(contentsOf: scratch[8 ..< 8 + written]) }
            } else if written > 0 {
                let none: [UInt8] = []
                if let more = telegram_duck_wire_framer_drain(id, none, 0).bytes {
                    pending.append(contentsOf: more)
                } else {
                    streamBroken = true
                }
            }
        }

        mutating func next() -> Message? {
            guard !broken else { return nil }
            if cursor < pending.count {
                return DuckWire.unpackFramed(pending, at: &cursor)
            }
            if !pending.isEmpty {
                pending.removeAll(keepingCapacity: true)
                cursor = 0
            }
            if streamBroken { broken = true }
            return nil
        }
    }

    static func send(_ fd: Int32, _ data: Data) -> Bool {
        var pending = [UInt8](data)
        while !pending.isEmpty {
            let sent = sendBytes(fd, pending)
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

    static func passedDescriptors(in control: [UInt8], length receivedLength: Int, truncated: Bool) -> (descriptors: [Int32], valid: Bool) {
        guard receivedLength > 0 else { return ([], receivedLength == 0 && !truncated) }
        var passed: [Int32] = []
        let bounded = min(receivedLength, control.count)
        var offset = 0
        while bounded - offset >= controlHeader {
            let declared = Int(control.nativeWord(at: offset, as: type(of: cmsghdr().cmsg_len)))
            guard declared >= controlHeader else { break }
            let length = min(declared, bounded - offset)
            let levelOffset = offset + MemoryLayout.size(ofValue: cmsghdr().cmsg_len)
            let level = control.nativeWord(at: levelOffset, as: Int32.self)
            let kind = control.nativeWord(at: levelOffset + MemoryLayout<Int32>.size, as: Int32.self)
            if level == SOL_SOCKET, kind == Int32(SCM_RIGHTS) {
                for index in 0 ..< (length - controlHeader) / descriptorSize {
                    passed.append(control.nativeWord(at: offset + controlHeader + index * descriptorSize, as: Int32.self))
                }
                if offset == 0, declared == controlHeader + descriptorSize, receivedLength == aligned(declared),
                   bounded == receivedLength, !truncated {
                    return (passed, true)
                }
            }
            offset += aligned(length)
        }
        return (passed, false)
    }

    private static func aligned(_ length: Int) -> Int {
        let mask = MemoryLayout<cmsghdr>.alignment - 1
        return (length + mask) & ~mask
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
                var received: Int
                repeat {
                    message.msg_controllen = numericCast(space)
                    received = recvmsg(fd, &message, receiveFlags)
                } while received < 0 && errno == EINTR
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
    private static let descriptorSize = MemoryLayout<Int32>.size
    private static let receiveSpace = 2048
    #if os(Linux) || os(Android)
    private static let receiveFlags = Int32(MSG_CMSG_CLOEXEC)
    #else
    private static let receiveFlags: Int32 = 0
    #endif
}

private extension Array where Element == UInt8 {
    func nativeWord<Word: FixedWidthInteger>(at offset: Int, as: Word.Type) -> Word {
        var result: Word = 0
        for index in 0 ..< MemoryLayout<Word>.size {
            result |= Word(self[offset + index]) << (index * 8)
        }
        return Word(littleEndian: result)
    }

    mutating func appendLE<Word: FixedWidthInteger>(_ value: Word) {
        let bits = value.littleEndian
        for index in 0 ..< MemoryLayout<Word>.size {
            append(UInt8(truncatingIfNeeded: bits >> (index * 8)))
        }
    }

    mutating func appendSizedUTF8(_ value: String) {
        let utf8 = value.utf8
        appendLE(UInt32(utf8.count))
        append(contentsOf: utf8)
    }
}
