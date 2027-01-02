import TelegramRust

public final class OpenTypeOutlines {
    public let ascent: Float, descent: Float, xHeight: Float
    private let id: UInt64

    public init?(_ file: [UInt8]) {
        var line = SIMD4<Float>.zero
        guard let id = telegram_open_type_outlines_create(0, file, file.count).object else { return nil }
        _ = telegram_open_type_outlines_header(id, [], 0, &line, 12)
        (self.id, ascent, descent, xHeight) = (id, line.x, line.y, line.z)
    }

    deinit { _ = loom_bridge_free(id) }

    private static func words(_ values: Int...) -> [UInt8] {
        values.reduce(into: []) { words, value in UInt32(exactly: value).map { words.append(littleEndian: $0) } }
    }

    public func glyph(for scalar: Unicode.Scalar) -> Int? {
        let input = Self.words(Int(scalar.value))
        var glyph: UInt32 = 0
        return telegram_open_type_outlines_glyph(id, input, input.count, &glyph, 4) == TELEGRAM_RUST_DONE ? Int(glyph) : nil
    }

    public func advance(of glyph: Int) -> Float {
        let input = Self.words(glyph)
        var advance: Float = 0
        return telegram_open_type_outlines_advance(id, input, input.count, &advance, 4) == TELEGRAM_RUST_DONE ? advance : 0
    }

    public func kerning(_ first: Int, _ second: Int) -> Float {
        let input = Self.words(first, second)
        var kerning: Float = 0
        return telegram_open_type_outlines_kerning(id, input, input.count, &kerning, 4) == TELEGRAM_RUST_DONE ? kerning : 0
    }

    public func outline(of glyph: Int) -> [[SIMD2<Float>]] {
        let input = Self.words(glyph)
        guard let bytes = telegram_open_type_outlines_outline(id, input, input.count).bytes else { return [] }
        var reader = TelegramRustReader(bytes)
        func number() -> Float { reader.u32().map(Float.init(bitPattern:)) ?? 0 }
        return (0 ..< (reader.items(of: 4) ?? 0)).map { _ in
            (0 ..< (reader.items(of: 8) ?? 0)).map { _ in SIMD2(number(), number()) }
        }
    }
}
