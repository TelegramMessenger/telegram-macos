import Foundation
import TelegramRust

public struct OpenTypeOutlines {
    public let ascent: Float, descent: Float, xHeight: Float
    private let handle: OpenTypeHandle

    public init?(_ face: OpenTypeFace) {
        let bytes = face.pack(["head", "maxp", "hhea", "hmtx", "cmap", "loca", "kern", "OS/2"], large: "glyf") + (face.part("glyf") ?? [])
        let answer = telegram_open_type_outlines_create(0, bytes, bytes.count)
        guard answer.state == TELEGRAM_RUST_DONE else { return nil }
        let handle = OpenTypeHandle(answer.id)
        var header = [UInt8](repeating: 0, count: 12)
        guard telegram_open_type_outlines_header(handle.id, [], 0, &header, 12) == TELEGRAM_RUST_DONE else { return nil }
        (self.handle, ascent, descent, xHeight) = (handle, OpenTypeCodec.readF32(header, 0), OpenTypeCodec.readF32(header, 4), OpenTypeCodec.readF32(header, 8))
    }

    public func glyph(for scalar: Unicode.Scalar) -> Int? {
        let input = OpenTypeCodec.u32(scalar.value)
        var out = [UInt8](repeating: 0, count: 4)
        guard telegram_open_type_outlines_glyph(handle.id, input, 4, &out, 4) == TELEGRAM_RUST_DONE else { return nil }
        return Int(OpenTypeCodec.readU32(out, 0))
    }

    public func advance(of glyph: Int) -> Float {
        guard let index = UInt32(exactly: glyph) else { return 0 }
        let input = OpenTypeCodec.u32(index)
        var out = [UInt8](repeating: 0, count: 4)
        guard telegram_open_type_outlines_advance(handle.id, input, 4, &out, 4) == TELEGRAM_RUST_DONE else { return 0 }
        return OpenTypeCodec.readF32(out, 0)
    }

    public func kerning(_ first: Int, _ second: Int) -> Float {
        guard let a = UInt32(exactly: first), let b = UInt32(exactly: second) else { return 0 }
        let input = OpenTypeCodec.u32(a) + OpenTypeCodec.u32(b)
        var out = [UInt8](repeating: 0, count: 4)
        guard telegram_open_type_outlines_kerning(handle.id, input, 8, &out, 4) == TELEGRAM_RUST_DONE else { return 0 }
        return OpenTypeCodec.readF32(out, 0)
    }

    public func outline(of glyph: Int) -> [[SIMD2<Float>]] {
        guard let index = UInt32(exactly: glyph) else { return [] }
        let input = OpenTypeCodec.u32(index)
        guard let raw = telegram_open_type_outlines_outline(handle.id, input, 4).bytes, raw.count >= 4 else { return [] }
        let contourCount = Int(OpenTypeCodec.readU32(raw, 0))
        var contours: [[SIMD2<Float>]] = []
        contours.reserveCapacity(contourCount)
        var at = 4
        for _ in 0..<contourCount {
            guard at + 4 <= raw.count else { break }
            let pointCount = Int(OpenTypeCodec.readU32(raw, at))
            at += 4
            guard at + pointCount * 8 <= raw.count else { break }
            var contour: [SIMD2<Float>] = []
            contour.reserveCapacity(pointCount)
            for _ in 0..<pointCount {
                contour.append(SIMD2(OpenTypeCodec.readF32(raw, at), OpenTypeCodec.readF32(raw, at + 4)))
                at += 8
            }
            contours.append(contour)
        }
        return contours
    }
}
