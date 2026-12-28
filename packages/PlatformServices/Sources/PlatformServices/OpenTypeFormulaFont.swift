import Foundation
import TelegramRust

enum FormulaOutlineElement {
    case move(CGPoint)
    case line(CGPoint)
    case curve(CGPoint, CGPoint, CGPoint)
}

final class OpenTypeFormulaFonts: PlatformFormulaFonts {
    private static let maximumBytes = 1 << 20
    private let lock = NSLock()
    private var fonts: [URL: OpenTypeFormulaFont] = [:]

    func font(contentsOf url: URL) -> PlatformFormulaFont? {
        lock.withLock {
            if let font = fonts[url] { return font }
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maximumBytes,
                  let file = try? Data(contentsOf: url) else { return nil }
            let font = OpenTypeFormulaFont([UInt8](file))
            fonts[url] = font
            return font
        }
    }
}

final class OpenTypeFormulaFont: PlatformFormulaFont {
    private static let maximumSteps = 1 << 20
    let unitsPerEm: Int
    private let handle: UInt64
    private let lock = NSLock()
    private var drawn: [UInt16: (path: [FormulaOutlineElement], steps: Int)] = [:]

    init?(_ bytes: [UInt8]) {
        let answer = telegram_open_type_formula_create(0, bytes, bytes.count)
        guard answer.state == TELEGRAM_RUST_DONE, answer.length > 0 else { return nil }
        handle = answer.id
        unitsPerEm = answer.length
    }

    deinit {
        _ = loom_bridge_free(handle)
    }

    func glyph(named name: String) -> UInt16 {
        let input = Array(name.utf8)
        var out = [UInt8](repeating: 0, count: 2)
        guard telegram_open_type_formula_glyph_named(handle, input, input.count, &out, 2) == TELEGRAM_RUST_DONE else { return 0 }
        return OpenTypeCodec.readU16(out, 0)
    }

    func name(of glyph: UInt16) -> String {
        let input = OpenTypeCodec.u16(glyph)
        guard let raw = telegram_open_type_formula_name(handle, input, 2).bytes else { return "" }
        return String(decoding: raw, as: UTF8.self)
    }

    func glyphIndex(for scalar: Unicode.Scalar) -> UInt16 {
        let input = OpenTypeCodec.u32(scalar.value)
        var out = [UInt8](repeating: 0, count: 2)
        guard telegram_open_type_formula_glyph_index(handle, input, 4, &out, 2) == TELEGRAM_RUST_DONE else { return 0 }
        return OpenTypeCodec.readU16(out, 0)
    }

    func glyph(for character: Character) -> UInt16 {
        let input = Array(String(character).utf8)
        var out = [UInt8](repeating: 0, count: 2)
        guard telegram_open_type_formula_glyph_char(handle, input, input.count, &out, 2) == TELEGRAM_RUST_DONE else { return 0 }
        return OpenTypeCodec.readU16(out, 0)
    }

    func advance(of glyph: UInt16) -> Int? {
        let input = OpenTypeCodec.u16(glyph)
        var out = [UInt8](repeating: 0, count: 4)
        guard telegram_open_type_formula_advance(handle, input, 2, &out, 4) == TELEGRAM_RUST_DONE else { return nil }
        return Int(OpenTypeCodec.readU32(out, 0))
    }

    func outline(of glyph: UInt16, steps: inout Int) -> [FormulaOutlineElement]? {
        guard steps >= 0 else { return nil }
        if let known = lock.withLock({ drawn[glyph] }) {
            guard steps + known.steps <= Self.maximumSteps else { return nil }
            steps += known.steps
            return known.path
        }
        let input = OpenTypeCodec.u16(glyph) + OpenTypeCodec.u32(0)
        guard let raw = telegram_open_type_formula_outline(handle, input, 6).bytes, raw.count >= 4 else { return nil }
        let used = Int(OpenTypeCodec.readU32(raw, 0))
        guard steps + used <= Self.maximumSteps else { return nil }
        var path: [FormulaOutlineElement] = []
        var at = 4
        while at < raw.count {
            let tag = raw[at]
            at += 1
            if tag == 0 || tag == 1 {
                guard at + 16 <= raw.count else { return nil }
                let point = NSMakePoint(CGFloat(OpenTypeCodec.readF64(raw, at)), CGFloat(OpenTypeCodec.readF64(raw, at + 8)))
                at += 16
                path.append(tag == 0 ? .move(point) : .line(point))
            } else if tag == 2 {
                guard at + 48 <= raw.count else { return nil }
                let a = NSMakePoint(CGFloat(OpenTypeCodec.readF64(raw, at)), CGFloat(OpenTypeCodec.readF64(raw, at + 8)))
                let b = NSMakePoint(CGFloat(OpenTypeCodec.readF64(raw, at + 16)), CGFloat(OpenTypeCodec.readF64(raw, at + 24)))
                let p = NSMakePoint(CGFloat(OpenTypeCodec.readF64(raw, at + 32)), CGFloat(OpenTypeCodec.readF64(raw, at + 40)))
                at += 48
                path.append(.curve(a, b, p))
            } else {
                return nil
            }
        }
        lock.withLock { drawn[glyph] = (path, used) }
        steps += used
        return path
    }

    func metrics(of glyph: UInt16, size: CGFloat) -> PlatformGlyphMetrics {
        let bits = Double(size).bitPattern
        let input: [UInt8] = [
            0,
            UInt8(truncatingIfNeeded: bits), UInt8(truncatingIfNeeded: bits >> 8),
            UInt8(truncatingIfNeeded: bits >> 16), UInt8(truncatingIfNeeded: bits >> 24),
            UInt8(truncatingIfNeeded: bits >> 32), UInt8(truncatingIfNeeded: bits >> 40),
            UInt8(truncatingIfNeeded: bits >> 48), UInt8(truncatingIfNeeded: bits >> 56),
            UInt8(truncatingIfNeeded: glyph), UInt8(truncatingIfNeeded: glyph >> 8),
        ]
        return readMetrics(input)
    }

    func metrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        guard size > 0, let letters = Platform.formulaText else { return ownMetrics(of: text, size: size) }
        return metrics(of: pieces(of: text, with: letters), size: size, with: letters)
    }

    func ownMetrics(of text: String, size: CGFloat) -> PlatformGlyphMetrics {
        let bits = Double(size).bitPattern
        var input: [UInt8] = [
            1,
            UInt8(truncatingIfNeeded: bits), UInt8(truncatingIfNeeded: bits >> 8),
            UInt8(truncatingIfNeeded: bits >> 16), UInt8(truncatingIfNeeded: bits >> 24),
            UInt8(truncatingIfNeeded: bits >> 32), UInt8(truncatingIfNeeded: bits >> 40),
            UInt8(truncatingIfNeeded: bits >> 48), UInt8(truncatingIfNeeded: bits >> 56),
        ]
        input.append(contentsOf: text.utf8)
        return readMetrics(input)
    }

    private func readMetrics(_ input: [UInt8]) -> PlatformGlyphMetrics {
        var out: [UInt8] = [
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
            0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        ]
        guard telegram_open_type_formula_metrics(handle, input, input.count, &out, 40) == TELEGRAM_RUST_DONE else {
            return PlatformGlyphMetrics(advance: 0, bounds: CGRect())
        }
        let advance = CGFloat(OpenTypeCodec.readF64(out, 0))
        let bounds = NSMakeRect(
            CGFloat(OpenTypeCodec.readF64(out, 8)),
            CGFloat(OpenTypeCodec.readF64(out, 16)),
            CGFloat(OpenTypeCodec.readF64(out, 24)),
            CGFloat(OpenTypeCodec.readF64(out, 32))
        )
        return PlatformGlyphMetrics(advance: advance, bounds: bounds)
    }
}
