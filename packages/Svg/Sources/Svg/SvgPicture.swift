import Foundation
import TelegramRust

final class SvgWorkingMemory {
    private static let key = "org.telegram.svg.memory", mostText = 1 << 26

    static var current: SvgWorkingMemory {
        if let known = Thread.current.threadDictionary[key] as? SvgWorkingMemory { return known }
        return install(limit: 0)
    }

    static var ofPicture: SvgWorkingMemory { current.limit == nil ? SvgWorkingMemory(limit: 0) : current }

    @discardableResult
    static func install(limit: Int) -> SvgWorkingMemory {
        let memory = SvgWorkingMemory(limit: limit)
        Thread.current.threadDictionary[key] = memory
        return memory
    }

    let limit: Int?
    var isExceeded = false

    private init(limit: Int) { self.limit = limit > 0 ? limit : nil }

    func allows(text units: Int) -> Bool {
        guard units > limit.map({ $0 / 8 }) ?? Self.mostText else { return true }
        isExceeded = true
        return false
    }
}

enum SvgBytes {
    static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }

    static func f32(_ bytes: [UInt8], _ offset: Int) -> Float { Float(bitPattern: u32(bytes, offset)) }
    static func f64(_ bytes: [UInt8], _ offset: Int) -> Double { Double(bitPattern: u64(bytes, offset)) }

    static func appendU32(_ out: inout [UInt8], _ value: UInt32) {
        for shift in stride(from: 0, to: 32, by: 8) { out.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }

    static func appendU64(_ out: inout [UInt8], _ value: UInt64) {
        for shift in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }

    static func appendF32(_ out: inout [UInt8], _ value: Float) {
        appendU32(&out, value.bitPattern)
    }
}

enum SvgPicture {
    static func render(
        _ data: Data,
        size: CGSize,
        scale: CGFloat,
        hidesSlots: Bool,
        isUpright: Bool,
        usePictureSizeWhenZero: Bool,
        background: (Float, Float, Float, Float)?,
        foreground: (Float, Float, Float)?,
        slotImages: [(width: Int, height: Int, isPattern: Bool, pixels: [UInt8])],
        mostWork: Int
    ) -> (width: Int, height: Int, pixels: [UInt8], work: Int)? {
        let memory = SvgWorkingMemory.ofPicture
        let limit = UInt64(max(0, memory.limit ?? 0)) & ((UInt64(1) << 63) - 1)
        let hasSlots = !slotImages.isEmpty
        var textHash: Int64 = 0
        if hasSlots {
            guard let text = String(data: data, encoding: .utf8) else { return nil }
            textHash = Int64((text as NSString).hash)
        }
        var mode: UInt8 = 0
        if hidesSlots { mode |= 1 }
        if isUpright { mode |= 2 }
        if usePictureSizeWhenZero { mode |= 4 }
        if background != nil { mode |= 8 }
        if foreground != nil { mode |= 16 }
        if hasSlots { mode |= 32 }
        let slotBytes = hasSlots ? 20 + slotImages.reduce(0) { $0 + 9 + $1.pixels.count } : 0
        var input: [UInt8] = []
        input.reserveCapacity(65 + data.count + slotBytes)
        input.append(mode)
        SvgBytes.appendU64(&input, Double(size.width).bitPattern)
        SvgBytes.appendU64(&input, Double(size.height).bitPattern)
        SvgBytes.appendU64(&input, Double(scale).bitPattern)
        SvgBytes.appendU64(&input, UInt64(max(0, mostWork)))
        let bg = background ?? (0, 0, 0, 0)
        SvgBytes.appendF32(&input, bg.0)
        SvgBytes.appendF32(&input, bg.1)
        SvgBytes.appendF32(&input, bg.2)
        SvgBytes.appendF32(&input, bg.3)
        let fg = foreground ?? (0, 0, 0)
        SvgBytes.appendF32(&input, fg.0)
        SvgBytes.appendF32(&input, fg.1)
        SvgBytes.appendF32(&input, fg.2)
        guard let svgLen = UInt32(exactly: data.count) else { return nil }
        SvgBytes.appendU32(&input, svgLen)
        input.append(contentsOf: data)
        if hasSlots {
            SvgBytes.appendU64(&input, UInt64(bitPattern: textHash))
            SvgBytes.appendU64(&input, UInt64.random(in: 0 ... .max))
            guard let count = UInt32(exactly: slotImages.count) else { return nil }
            SvgBytes.appendU32(&input, count)
            for item in slotImages {
                guard let w = UInt32(exactly: item.width), let h = UInt32(exactly: item.height) else { return nil }
                SvgBytes.appendU32(&input, w)
                SvgBytes.appendU32(&input, h)
                input.append(item.isPattern ? 1 : 0)
                input.append(contentsOf: item.pixels)
            }
        }
        guard var raw = telegram_svg_monochrome_render(limit, input, input.count).bytes, let tag = raw.last else { return nil }
        if tag == 2 {
            memory.isExceeded = true
            return nil
        }
        guard tag == 1, raw.count >= 17 else { return nil }
        let at = raw.count - 17
        let width = Int(SvgBytes.u32(raw, at)), height = Int(SvgBytes.u32(raw, at + 4))
        let work = Int(clamping: SvgBytes.u64(raw, at + 8))
        raw.removeLast(17)
        guard raw.count == width * height * 4 else { return nil }
        return (width, height, raw, work)
    }

    static func prepare(_ data: Data) -> Data? {
        let memory = SvgWorkingMemory.ofPicture
        let limit = UInt64(max(0, memory.limit ?? 0))
        let input = [UInt8](data)
        guard let raw = telegram_svg_prepare(limit, input, input.count).bytes, let tag = raw.first else { return nil }
        if tag == 2 {
            memory.isExceeded = true
            return nil
        }
        guard tag == 1 else { return nil }
        return Data(raw.dropFirst())
    }

    static func slotsData(_ data: Data, _ imageSize: CGSize) -> [String: Any]? {
        let memory = SvgWorkingMemory.ofPicture
        let limit = UInt64(max(0, memory.limit ?? 0))
        var input = [UInt8]()
        input.reserveCapacity(16 + data.count)
        SvgBytes.appendU64(&input, Double(imageSize.width).bitPattern)
        SvgBytes.appendU64(&input, Double(imageSize.height).bitPattern)
        input.append(contentsOf: data)
        guard let raw = telegram_svg_slots_layout(limit, input, input.count).bytes, let tag = raw.first else { return nil }
        if tag == 2 {
            memory.isExceeded = true
            return nil
        }
        guard tag == 1, raw.count >= 29, let text = String(data: data, encoding: .utf8) else { return nil }
        let scale = SvgBytes.f64(raw, 1), x = SvgBytes.f64(raw, 9), y = SvgBytes.f64(raw, 17)
        let count = Int(SvgBytes.u32(raw, 25))
        guard 29 + count * 32 == raw.count else { return nil }
        var slots: [[String: Any]] = []
        slots.reserveCapacity(count)
        for index in 0 ..< count {
            let at = 29 + index * 32
            slots.append(["i": index, "pixel": ["x": SvgBytes.f64(raw, at), "y": SvgBytes.f64(raw, at + 8),
                                                "w": SvgBytes.f64(raw, at + 16), "h": SvgBytes.f64(raw, at + 24)]])
        }
        let neat = max(0, min(count - 1, count / 2 + (text as NSString).hash % 5 - 2))
        return ["version": 1, "imageSize": ["w": Double(imageSize.width), "h": Double(imageSize.height)],
                "scale": scale, "offset": ["x": x, "y": y], "slots": slots, "neatSpot": neat]
    }
}
