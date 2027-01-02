import Foundation
import ImageDecodeTIFF
import XCTest

final class TIFFFloatYCbCrTests: XCTestCase {
    private func pixels(_ file: [UInt8], width: Int? = nil, height: Int? = nil, isTurned: Bool = false) -> [UInt8]? {
        guard let picture = TIFFPicture(file, page: 0),
              var pixels = picture.premultipliedBGRA(width: width ?? picture.width, height: height ?? picture.height, isTurned: isTurned, isCancelled: { false }, jpeg: { _, _, _ in nil }) else { return nil }
        for index in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(index, index + 2) }
        return pixels
    }

    private func floatBytes(_ value: Float, littleEndian: Bool = true) -> [UInt8] {
        let bits = value.bitPattern
        let bytes = (0 ..< 4).map { UInt8(truncatingIfNeeded: bits >> ($0 * 8)) }
        return littleEndian ? bytes : bytes.reversed()
    }

    private func floatToHalfBits(_ value: Float) -> UInt16 {
        let bits = value.bitPattern
        let sign = UInt16((bits >> 16) & 0x8000)
        let exp = Int((bits >> 23) & 0xff) - 127
        let mant = bits & 0x7f_ffff
        if exp == 128 { return sign | 0x7c00 | (mant == 0 ? 0 : UInt16(max(1, mant >> 13))) }
        if exp > 15 { return sign | 0x7c00 }
        if exp < -24 { return sign }
        if exp < -14 {
            let full = mant | 0x80_0000
            let shift = -14 - exp + 13
            return sign | UInt16((full + (1 << (shift - 1))) >> shift)
        }
        return sign | UInt16((exp + 15) << 10) &+ UInt16((mant + 0x1000) >> 13)
    }

    private func halfBytes(_ value: Float, littleEndian: Bool = true) -> [UInt8] {
        let bits = floatToHalfBits(value)
        let bytes = [UInt8(bits & 0xff), UInt8(bits >> 8)]
        return littleEndian ? bytes : bytes.reversed()
    }

    private func uint32Bytes(_ value: UInt32, littleEndian: Bool = true) -> [UInt8] {
        let bytes = (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        return littleEndian ? bytes : bytes.reversed()
    }

    private func encodePred3Row(_ values: [Float], bits: Int, step: Int) -> [UInt8] {
        let bps = bits / 8
        let bigEndian: [UInt8] = bits == 32 ? values.flatMap { floatBytes($0, littleEndian: false) } : values.flatMap { halfBytes($0, littleEndian: false) }
        let count = values.count
        var shuffled = [UInt8](repeating: 0, count: bigEndian.count)
        for plane in 0 ..< bps {
            for index in 0 ..< count { shuffled[plane * count + index] = bigEndian[index * bps + plane] }
        }
        if step < shuffled.count {
            for index in stride(from: shuffled.count - 1, through: step, by: -1) { shuffled[index] = shuffled[index] &- shuffled[index - step] }
        }
        return shuffled
    }

    private func storedZlib(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var offset = 0
        while offset < raw.count || out.count == 2 {
            let chunk = min(65535, raw.count - offset)
            let isLast: UInt8 = offset + chunk >= raw.count ? 1 : 0
            out.append(isLast)
            let len = UInt16(chunk), nlen = ~len
            out += [UInt8(len & 0xff), UInt8(len >> 8), UInt8(nlen & 0xff), UInt8(nlen >> 8)]
            if chunk > 0 { out += raw[offset ..< offset + chunk] }
            offset += chunk
        }
        var s1: UInt32 = 1, s2: UInt32 = 0
        for byte in raw { s1 = (s1 + UInt32(byte)) % 65521; s2 = (s2 + s1) % 65521 }
        let adler = (s2 << 16) | s1
        out += [UInt8((adler >> 24) & 0xff), UInt8((adler >> 16) & 0xff), UInt8((adler >> 8) & 0xff), UInt8(adler & 0xff)]
        return out
    }

    private func lzwEncode(_ raw: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [], bitPos = 0
        func emit(_ code: Int, _ width: Int) {
            for bit in stride(from: width - 1, through: 0, by: -1) {
                if bitPos & 7 == 0 { bytes.append(0) }
                if (code >> bit) & 1 != 0 { bytes[bytes.count - 1] |= UInt8(1 << (7 - (bitPos & 7))) }
                bitPos += 1
            }
        }
        emit(256, 9)
        var next = 258, width = 9
        for byte in raw {
            emit(Int(byte), width)
            next += 1
            if next == (1 << width) - 1, width < 12 { width += 1 }
            if next == 4094 { emit(256, width); next = 258; width = 9 }
        }
        emit(257, width)
        return bytes
    }

    private func packBitsEncode(_ raw: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [], offset = 0
        while offset < raw.count {
            let chunk = min(128, raw.count - offset)
            out.append(UInt8(chunk - 1))
            out += raw[offset ..< offset + chunk]
            offset += chunk
        }
        return out
    }

    private func makeICCProfile(space: String, primaries: [(Double, Double, Double)]?, gamma: Double?, srgbCurve: Bool = false) -> [Int] {
        func be32(_ value: UInt32) -> [UInt8] { [UInt8((value >> 24) & 0xff), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)] }
        func fixed(_ value: Double) -> [UInt8] { be32(UInt32(bitPattern: Int32((value * 65536).rounded()))) }
        func xyzTag(_ triple: (Double, Double, Double)) -> [UInt8] { Array("XYZ ".utf8) + [0, 0, 0, 0] + fixed(triple.0) + fixed(triple.1) + fixed(triple.2) }
        func trcTag() -> [UInt8] {
            if srgbCurve {
                return Array("para".utf8) + [0, 0, 0, 0, 0, 3, 0, 0] + [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045].flatMap(fixed)
            }
            if let gamma {
                let g = UInt16((gamma * 256).rounded())
                return Array("curv".utf8) + [0, 0, 0, 0] + be32(1) + [UInt8(g >> 8), UInt8(g & 0xff), 0, 0]
            }
            return Array("curv".utf8) + [0, 0, 0, 0] + be32(0)
        }
        var header = [UInt8](repeating: 0, count: 128)
        header.replaceSubrange(16 ..< 20, with: Array(space.utf8))
        header.replaceSubrange(20 ..< 24, with: Array("XYZ ".utf8))
        header.replaceSubrange(36 ..< 40, with: Array("acsp".utf8))
        var tags: [(String, [UInt8])] = []
        let trc = trcTag()
        if let primaries {
            tags = [("rXYZ", xyzTag(primaries[0])), ("gXYZ", xyzTag(primaries[1])), ("bXYZ", xyzTag(primaries[2])), ("rTRC", trc), ("gTRC", trc), ("bTRC", trc)]
        } else {
            tags = [("kTRC", trc)]
        }
        var body = be32(UInt32(tags.count))
        var dataOffset = 128 + 4 + tags.count * 12
        var payloads: [UInt8] = []
        for (name, payload) in tags {
            body += Array(name.utf8) + be32(UInt32(dataOffset)) + be32(UInt32(payload.count))
            let padded = payload + [UInt8](repeating: 0, count: (4 - payload.count % 4) % 4)
            payloads += padded
            dataOffset += padded.count
        }
        var full = header + body + payloads
        full.replaceSubrange(0 ..< 4, with: be32(UInt32(full.count)))
        return full.map(Int.init)
    }

    func testIEEEFloatHalfAndSingleDecodeInBothByteOrdersAndCompressions() throws {
        let curve: [Float] = [0.0, 0.001, 0.0031308, 0.01, 0.05, 0.1, 0.18, 0.5, 0.73, 1.0, 1.5, -0.5, .nan, .infinity, -.infinity]
        let expected: [UInt8] = [0, 3, 10, 25, 63, 89, 118, 188, 222, 255, 255, 0, 0, 255, 0]
        for littleEndian in [true, false] {
            for bits in [32, 16] {
                let encode: (Float) -> [UInt8] = bits == 32 ? { self.floatBytes($0, littleEndian: littleEndian) } : { self.halfBytes($0, littleEndian: littleEndian) }
                let rgb = curve.flatMap { [$0, $0, $0] }
                let raw = rgb.flatMap(encode)
                let pred = encodePred3Row(rgb, bits: bits, step: 3)
                let cases: [(String, Int, Int, [UInt8])] = [
                    ("none", 1, 1, raw),
                    ("packBits", 32773, 1, packBitsEncode(raw)),
                    ("lzw", 5, 1, lzwEncode(raw)),
                    ("deflate", 8, 1, storedZlib(raw)),
                    ("lzw+pred3", 5, 3, lzwEncode(pred)),
                    ("deflate+pred3", 8, 3, storedZlib(pred)),
                    ("oldDeflate+pred3", 32946, 3, storedZlib(pred)),
                ]
                for (name, compression, predictor, payload) in cases {
                    var writer = TIFFWriter(curve.count, 1, bits: bits, samples: 3, photometric: 2, compression: compression, cells: [payload])
                    writer.isLittleEndian = littleEndian
                    writer.fields[317] = [predictor]
                    writer.fields[339] = [3, 3, 3]
                    let decoded = try XCTUnwrap(pixels(writer.file), "\(bits) \(name) le=\(littleEndian)")
                    let reds = stride(from: 0, to: decoded.count, by: 4).map { decoded[$0] }
                    XCTAssertEqual(reds, expected, "\(bits) \(name) le=\(littleEndian)")
                }
            }
        }
        let subnormals: [UInt16] = [0x0000, 0x8000, 0x0001, 0x03ff, 0x0400, 0x3800, 0x3c00, 0x7c00, 0xfc00, 0x7e00]
        var subWriter = TIFFWriter(subnormals.count, 1, bits: 16, samples: 3, photometric: 2, cells: [subnormals.flatMap { [UInt8($0 & 0xff), UInt8($0 >> 8), UInt8($0 & 0xff), UInt8($0 >> 8), UInt8($0 & 0xff), UInt8($0 >> 8)] }])
        subWriter.fields[339] = [3, 3, 3]
        let subDecoded = try XCTUnwrap(pixels(subWriter.file))
        XCTAssertEqual(stride(from: 0, to: subDecoded.count, by: 4).map { subDecoded[$0] }, [0, 0, 0, 0, 0, 188, 255, 255, 0, 0])
    }

    func testFloatPlanarTiledAlphaGrayscaleCMYKAndProfiles() throws {
        for bits in [32, 16] {
            let encode: (Float) -> [UInt8] = bits == 32 ? { self.floatBytes($0) } : { self.halfBytes($0) }
            var unassoc = TIFFWriter(1, 1, bits: bits, samples: 4, photometric: 2, cells: [[Float(0.8), 0.4, 0.2, 0.5].flatMap(encode)])
            unassoc.fields[338] = [2]
            unassoc.fields[339] = [3, 3, 3, 3]
            XCTAssertEqual(pixels(unassoc.file), [116, 85, 62, 128])
            var assoc = TIFFWriter(2, 1, bits: bits, samples: 4, photometric: 2, cells: [[Float(0.4), 0.2, 0.1, 0.5, 0.8, 0.4, 0.2, 0.5].flatMap(encode)])
            assoc.fields[338] = [1]
            assoc.fields[339] = [3, 3, 3, 3]
            XCTAssertEqual(pixels(assoc.file), [116, 85, 62, 128, 128, 116, 85, 128])
            var assocEdge = TIFFWriter(4, 1, bits: bits, samples: 4, photometric: 2, cells: [[Float(0.75), 0.5, 0.25, 1.5, 0.75, 0.5, 0.25, .infinity, 0.5, 0.5, 0.5, -0.5, 0.5, 0.5, 0.5, .nan].flatMap(encode)])
            assocEdge.fields[338] = [1]
            assocEdge.fields[339] = [3, 3, 3, 3]
            XCTAssertEqual(pixels(assocEdge.file), [225, 188, 137, 255, 225, 188, 137, 255, 0, 0, 0, 0, 0, 0, 0, 0])
            var singleFmt = TIFFWriter(1, 1, bits: bits, samples: 3, photometric: 2, cells: [[Float(0.5), 0.18, 0.0].flatMap(encode)])
            singleFmt.fields[339] = [3]
            XCTAssertEqual(pixels(singleFmt.file), [188, 118, 0, 255])
            var gray = TIFFWriter(5, 1, bits: bits, samples: 1, photometric: 1, cells: [[Float(0.0), 0.25, 0.5, 0.75, 1.0].flatMap(encode)])
            gray.fields[339] = [3]
            XCTAssertEqual(pixels(gray.file), [0, 0, 0, 255, 64, 64, 64, 255, 128, 128, 128, 255, 191, 191, 191, 255, 255, 255, 255, 255])
            var white = TIFFWriter(3, 1, bits: bits, samples: 1, photometric: 0, cells: [[Float(0.0), 0.5, 1.0].flatMap(encode)])
            white.fields[339] = [3]
            XCTAssertEqual(pixels(white.file), [255, 255, 255, 255, 127, 127, 127, 255, 0, 0, 0, 255])
            var whiteAlpha = TIFFWriter(1, 1, bits: bits, samples: 2, photometric: 0, cells: [[Float(0.2), 0.5].flatMap(encode)])
            whiteAlpha.fields[338] = [2]
            whiteAlpha.fields[339] = [3, 3]
            XCTAssertEqual(pixels(whiteAlpha.file), [26, 26, 26, 128])
            var grayAssoc = TIFFWriter(2, 1, bits: bits, samples: 2, photometric: 1, cells: [[Float(0.4), 0.5, 0.8, 0.5].flatMap(encode)])
            grayAssoc.fields[338] = [1]
            grayAssoc.fields[339] = [3, 3]
            XCTAssertEqual(pixels(grayAssoc.file), [102, 102, 102, 128, 128, 128, 128, 128])
            var cmyk = TIFFWriter(1, 1, bits: bits, samples: 4, photometric: 5, cells: [[Float(1.0), 0.0, 0.5, 0.2].flatMap(encode)])
            cmyk.fields[339] = [3, 3, 3, 3]
            XCTAssertEqual(pixels(cmyk.file), [0, 204, 102, 255])
            let rP: [Float] = [0.1, 0.5, 0.9], gP: [Float] = [0.2, 0.4, 0.8], bP: [Float] = [0.3, 0.6, 0.7]
            var planar = TIFFWriter(3, 1, bits: bits, samples: 3, photometric: 2, compression: 8, cells: [storedZlib(encodePred3Row(rP, bits: bits, step: 1)), storedZlib(encodePred3Row(gP, bits: bits, step: 1)), storedZlib(encodePred3Row(bP, bits: bits, step: 1))])
            planar.fields[284] = [2]
            planar.fields[317] = [3]
            planar.fields[339] = [3, 3, 3]
            XCTAssertEqual(pixels(planar.file), [89, 124, 149, 255, 188, 170, 203, 255, 243, 231, 218, 255])
            var tiles: [[UInt8]] = [], expectedTiles: [UInt8] = []
            for ty in 0 ..< 2 {
                for tx in 0 ..< 2 {
                    var pred: [UInt8] = []
                    for y in 0 ..< 16 {
                        var row: [Float] = []
                        for x in 0 ..< 16 {
                            let gx = tx * 16 + x, gy = ty * 16 + y
                            row += [Float(gx % 19) / 18.0, Float(gy % 17) / 16.0, 0.5]
                        }
                        pred += encodePred3Row(row, bits: bits, step: 3)
                    }
                    tiles.append(storedZlib(pred))
                }
            }
            var tiled = TIFFWriter(19, 17, bits: bits, samples: 3, photometric: 2, compression: 8, cells: tiles)
            tiled.fields[278] = nil
            tiled.fields[317] = [3]
            tiled.fields[322] = [16]
            tiled.fields[323] = [16]
            tiled.fields[339] = [3, 3, 3]
            var flatRows: [UInt8] = []
            for y in 0 ..< 17 {
                for x in 0 ..< 19 {
                    flatRows += [Float(x) / 18.0, Float(y) / 16.0, 0.5].flatMap(encode)
                }
            }
            var flat = TIFFWriter(19, 17, bits: bits, samples: 3, photometric: 2, cells: [flatRows])
            flat.fields[339] = [3, 3, 3]
            expectedTiles = try XCTUnwrap(pixels(flat.file))
            XCTAssertEqual(pixels(tiled.file), expectedTiles)
        }
        let srgbICC = makeICCProfile(space: "RGB ", primaries: [(0.43607, 0.22249, 0.01392), (0.38515, 0.71687, 0.09708), (0.14307, 0.06061, 0.71410)], gamma: nil, srgbCurve: true)
        var srgbFloat = TIFFWriter(2, 1, bits: 32, samples: 3, photometric: 2, cells: [[Float(0.05), 0.18, 0.5, 0.8, 0.4, 0.2].flatMap { floatBytes($0) }])
        srgbFloat.fields[339] = [3, 3, 3]
        srgbFloat.fields[34675] = srgbICC
        let srgbFound = try XCTUnwrap(pixels(srgbFloat.file))
        XCTAssertLessThanOrEqual(zip(srgbFound, [13, 46, 128, 255, 204, 102, 51, 255]).map { abs(Int($0) - Int($1)) }.max() ?? 9, 1)
        let p3ICC = makeICCProfile(space: "RGB ", primaries: [(0.51512, 0.24120, -0.00105), (0.29198, 0.69225, 0.04189), (0.15710, 0.06657, 0.78407)], gamma: nil, srgbCurve: true)
        var p3Assoc = TIFFWriter(1, 1, bits: 32, samples: 4, photometric: 2, cells: [[Float(0.4), 0.2, 0.1, 0.5].flatMap { floatBytes($0) }])
        p3Assoc.fields[338] = [1]
        p3Assoc.fields[339] = [3, 3, 3, 3]
        p3Assoc.fields[34675] = p3ICC
        let p3Found = try XCTUnwrap(pixels(p3Assoc.file))
        XCTAssertLessThanOrEqual(zip(p3Found, [110, 47, 16, 128]).map { abs(Int($0) - Int($1)) }.max() ?? 9, 1)
        let linearGrayICC = makeICCProfile(space: "GRAY", primaries: nil, gamma: 1.0)
        var grayICC = TIFFWriter(3, 1, bits: 32, samples: 1, photometric: 1, cells: [[Float(0.0), 0.18, 0.5].flatMap { floatBytes($0) }])
        grayICC.fields[339] = [3]
        grayICC.fields[34675] = linearGrayICC
        XCTAssertEqual(pixels(grayICC.file), [0, 0, 0, 255, 118, 118, 118, 255, 188, 188, 188, 255])
        var grayICCAssoc = TIFFWriter(2, 1, bits: 32, samples: 2, photometric: 1, cells: [[Float(0.25), 0.5, 0.09, 0.5].flatMap { floatBytes($0) }])
        grayICCAssoc.fields[338] = [1]
        grayICCAssoc.fields[339] = [3, 3]
        grayICCAssoc.fields[34675] = linearGrayICC
        XCTAssertEqual(pixels(grayICCAssoc.file), [94, 94, 94, 128, 59, 59, 59, 128])
    }

    func testEmbeddedProfilesReachTheReaderInTIFFAndPhotoshop() throws {
        let profile = makeICCProfile(space: "GRAY", primaries: nil, gamma: 1.0), levels: [UInt8] = [0, 46, 128, 255]
        let untagged: [UInt8] = [0, 46, 128, 255], linear: [UInt8] = [0, 118, 188, 255]
        for (embedded, expected) in [([], untagged), (profile, linear), (Array(profile.dropLast()), untagged)] {
            var tiff = TIFFWriter(4, 1, samples: 1, photometric: 1, cells: [levels])
            if !embedded.isEmpty { tiff.fields[34675] = embedded }
            let photoshop = PhotoshopWriter(height: 1, mode: 1, planes: [levels], resources: [(1039, embedded.map(UInt8.init))])
            let picture = try XCTUnwrap(PhotoshopPicture(photoshop.file)), wanted: [UInt8] = expected.flatMap { [$0, $0, $0, 255] }
            XCTAssertEqual(pixels(tiff.file), wanted)
            XCTAssertEqual(picture.premultipliedBGRA(width: 4, height: 1, isTurned: false, isCancelled: { false }), wanted)
        }
    }

    func testUInt32SamplesPredictorsPlanarTiledAndProfiles() throws {
        let vals: [UInt32] = [0, 0x0080_0000, 0x0100_0000, 0x4000_0000, 0x8000_0000, 0xc000_0000, 0xffff_ffff]
        let expected: [UInt8] = [0, 0, 1, 64, 128, 191, 255]
        let diff = vals.enumerated().map { $0 == 0 ? $1 : $1 &- vals[$0 - 1] }
        for littleEndian in [true, false] {
            var plain = TIFFWriter(vals.count, 1, bits: 32, samples: 1, photometric: 1, cells: [vals.flatMap { uint32Bytes($0, littleEndian: littleEndian) }])
            plain.isLittleEndian = littleEndian
            let found = try XCTUnwrap(pixels(plain.file))
            XCTAssertEqual(stride(from: 0, to: found.count, by: 4).map { found[$0] }, expected)
            for compression in [5, 8, 32946] {
                let payload = compression == 5 ? lzwEncode(diff.flatMap { uint32Bytes($0, littleEndian: littleEndian) }) : storedZlib(diff.flatMap { uint32Bytes($0, littleEndian: littleEndian) })
                var pred = TIFFWriter(vals.count, 1, bits: 32, samples: 1, photometric: 1, compression: compression, cells: [payload])
                pred.isLittleEndian = littleEndian
                pred.fields[317] = [2]
                pred.fields[339] = [1]
                let predFound = try XCTUnwrap(pixels(pred.file))
                XCTAssertEqual(stride(from: 0, to: predFound.count, by: 4).map { predFound[$0] }, expected)
            }
            var white = TIFFWriter(3, 1, bits: 32, samples: 1, photometric: 0, cells: [[UInt32(0), 0x8000_0000, 0xffff_ffff].flatMap { uint32Bytes($0, littleEndian: littleEndian) }])
            white.isLittleEndian = littleEndian
            white.fields[339] = [1]
            let whiteFound = try XCTUnwrap(pixels(white.file))
            XCTAssertEqual(stride(from: 0, to: whiteFound.count, by: 4).map { whiteFound[$0] }, [255, 127, 0])
        }
        var rgba = TIFFWriter(2, 1, bits: 32, samples: 4, photometric: 2, cells: [[UInt32(0xc800_0000), 0x6400_0000, 0x3200_0000, 0x8000_0000, 0xffff_ffff, 0, 0x8000_0000, 0xffff_ffff].flatMap { uint32Bytes($0) }])
        rgba.fields[338] = [2]
        rgba.fields[339] = [1, 1, 1, 1]
        XCTAssertEqual(pixels(rgba.file), [100, 50, 25, 128, 255, 0, 128, 255])
        var planar = TIFFWriter(2, 1, bits: 32, samples: 3, photometric: 2, cells: [
            [UInt32(0xffff_ffff), 0x4000_0000].flatMap { uint32Bytes($0) },
            [UInt32(0x8000_0000), 0xc000_0000].flatMap { uint32Bytes($0) },
            [UInt32(0), 0x2000_0000].flatMap { uint32Bytes($0) },
        ])
        planar.fields[284] = [2]
        planar.fields[339] = [1, 1, 1]
        XCTAssertEqual(pixels(planar.file), [255, 128, 0, 255, 64, 191, 32, 255])
        let p3ICC = makeICCProfile(space: "RGB ", primaries: [(0.51512, 0.24120, -0.00105), (0.29198, 0.69225, 0.04189), (0.15710, 0.06657, 0.78407)], gamma: nil, srgbCurve: true)
        var p3 = TIFFWriter(1, 1, bits: 32, samples: 3, photometric: 2, cells: [[UInt32(0xcccc_cccc), 0x6666_6666, 0x3333_3333].flatMap { uint32Bytes($0) }])
        p3.fields[339] = [1, 1, 1]
        p3.fields[34675] = p3ICC
        let p3Found = try XCTUnwrap(pixels(p3.file))
        XCTAssertLessThanOrEqual(zip(p3Found, [219, 94, 31, 255]).map { abs(Int($0) - Int($1)) }.max() ?? 9, 1)
        var u32Tiles: [[UInt8]] = [], u32Flat: [UInt8] = []
        for ty in 0 ..< 2 {
            for tx in 0 ..< 2 {
                var tile: [UInt8] = []
                for y in 0 ..< 16 {
                    var rowVals: [UInt32] = []
                    for x in 0 ..< 16 {
                        let gx = UInt32((tx * 16 + x) % 19), gy = UInt32((ty * 16 + y) % 17)
                        rowVals += [gx * 220_000_000, gy * 250_000_000, 0x8000_0000]
                    }
                    for i in stride(from: rowVals.count - 1, through: 3, by: -1) { rowVals[i] = rowVals[i] &- rowVals[i - 3] }
                    tile += rowVals.flatMap { uint32Bytes($0) }
                }
                u32Tiles.append(storedZlib(tile))
            }
        }
        var tiled32 = TIFFWriter(19, 17, bits: 32, samples: 3, photometric: 2, compression: 8, cells: u32Tiles)
        tiled32.fields[278] = nil
        tiled32.fields[317] = [2]
        tiled32.fields[322] = [16]
        tiled32.fields[323] = [16]
        tiled32.fields[339] = [1, 1, 1]
        for y in 0 ..< 17 {
            for x in 0 ..< 19 {
                u32Flat += [UInt32(x) * 220_000_000, UInt32(y) * 250_000_000, 0x8000_0000].flatMap { uint32Bytes($0) }
            }
        }
        var flat32 = TIFFWriter(19, 17, bits: 32, samples: 3, photometric: 2, cells: [u32Flat])
        flat32.fields[339] = [1, 1, 1]
        XCTAssertEqual(pixels(tiled32.file), pixels(flat32.file))
    }

    func testNonJPEGYCbCrSubsamplingCoefficientsAndReferenceBlackWhite() throws {
        let ycc11: [UInt8] = [76, 85, 255, 150, 44, 21, 29, 255, 107, 128, 128, 128]
        var yccDiff = ycc11
        for index in stride(from: yccDiff.count - 1, through: 3, by: -1) { yccDiff[index] = yccDiff[index] &- yccDiff[index - 3] }
        let expected601: [UInt8] = [254, 0, 0, 255, 0, 255, 1, 255, 0, 0, 254, 255, 128, 128, 128, 255]
        for (compression, predictor, payload) in [(1, 1, ycc11), (5, 1, lzwEncode(ycc11)), (8, 1, storedZlib(ycc11)), (32946, 1, storedZlib(ycc11)), (32773, 1, packBitsEncode(ycc11)), (8, 2, storedZlib(yccDiff))] {
            var writer = TIFFWriter(4, 1, bits: 8, samples: 3, photometric: 6, compression: compression, cells: [payload])
            writer.fields[317] = [predictor]
            writer.fields[530] = [1, 1]
            XCTAssertEqual(pixels(writer.file), expected601, "comp=\(compression) pred=\(predictor)")
        }
        var rec709 = TIFFWriter(4, 1, bits: 8, samples: 3, photometric: 6, cells: [ycc11])
        rec709.fields[530] = [1, 1]
        rec709.fields[529] = [2126, 10000, 7152, 10000, 722, 10000]
        XCTAssertEqual(pixels(rec709.file), [255, 25, 0, 255, 0, 216, 0, 255, 0, 15, 255, 255, 128, 128, 128, 255])
        var studio = TIFFWriter(4, 1, bits: 8, samples: 3, photometric: 6, cells: [ycc11])
        studio.fields[530] = [1, 1]
        studio.fields[532] = [16, 1, 235, 1, 128, 1, 240, 1, 128, 1, 240, 1]
        XCTAssertEqual(pixels(studio.file), [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 130, 130, 130, 255])

        let chunky22Data: [UInt8] = [76, 120, 180, 220, 85, 255, 150, 100, 50, 200, 44, 21]
        let expected22: [UInt8] = [254, 0, 0, 255, 255, 44, 44, 255, 0, 255, 1, 255, 0, 205, 0, 255, 255, 104, 104, 255, 255, 144, 144, 255, 0, 155, 0, 255, 50, 255, 51, 255]
        let defaultSub = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, cells: [chunky22Data])
        XCTAssertEqual(pixels(defaultSub.file), expected22)
        var planar22 = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, compression: 8, cells: [
            storedZlib([76, 44, 30, 206, 180, 40, 86, 150]),
            storedZlib([85, 215]),
            storedZlib([255, 22]),
        ])
        planar22.fields[284] = [2]
        planar22.fields[317] = [2]
        planar22.fields[530] = [2, 2]
        XCTAssertEqual(pixels(planar22.file), expected22)

        var odd3x3 = TIFFWriter(3, 3, bits: 8, samples: 3, photometric: 6, rows: 4, cells: [[76, 120, 180, 220, 85, 255, 150, 0, 50, 0, 44, 21, 100, 140, 0, 0, 200, 60, 200, 0, 0, 0, 128, 128]])
        odd3x3.fields[530] = [2, 2]
        XCTAssertEqual(pixels(odd3x3.file), [254, 0, 0, 255, 255, 44, 44, 255, 0, 255, 1, 255, 255, 104, 104, 255, 255, 144, 144, 255, 0, 155, 0, 255, 5, 124, 228, 255, 45, 164, 255, 255, 200, 200, 200, 255])

        var sub21 = TIFFWriter(4, 1, bits: 8, samples: 3, photometric: 6, cells: [[76, 200, 85, 255, 150, 50, 44, 21]])
        sub21.fields[530] = [2, 1]
        XCTAssertEqual(pixels(sub21.file), [254, 0, 0, 255, 255, 124, 124, 255, 0, 255, 1, 255, 0, 155, 0, 255])

        var sub41 = TIFFWriter(4, 1, bits: 8, samples: 3, photometric: 6, cells: [[50, 100, 150, 200, 85, 255]])
        sub41.fields[530] = [4, 1]
        XCTAssertEqual(pixels(sub41.file), [228, 0, 0, 255, 255, 24, 24, 255, 255, 74, 74, 255, 255, 124, 124, 255])

        var sub42 = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, cells: [[50, 100, 150, 200, 60, 110, 160, 210, 85, 255]])
        sub42.fields[530] = [4, 2]
        XCTAssertEqual(pixels(sub42.file), [228, 0, 0, 255, 255, 24, 24, 255, 255, 74, 74, 255, 255, 124, 124, 255, 238, 0, 0, 255, 255, 34, 34, 255, 255, 84, 84, 255, 255, 134, 134, 255])

        var sub44 = TIFFWriter(8, 4, bits: 8, samples: 3, photometric: 6, cells: [[UInt8](repeating: 76, count: 16) + [85, 255] + [UInt8](repeating: 150, count: 16) + [44, 21]])
        sub44.fields[530] = [4, 4]
        let found44 = try XCTUnwrap(pixels(sub44.file))
        XCTAssertEqual(Array(found44[0 ..< 16]), [254, 0, 0, 255, 254, 0, 0, 255, 254, 0, 0, 255, 254, 0, 0, 255])
        XCTAssertEqual(Array(found44[16 ..< 32]), [0, 255, 1, 255, 0, 255, 1, 255, 0, 255, 1, 255, 0, 255, 1, 255])

        var tileBytes: [UInt8] = []
        for by in 0 ..< 8 {
            for bx in 0 ..< 8 {
                let y: UInt8 = by < 4 ? 76 : 150, cb: UInt8 = bx < 4 ? 85 : 44, cr: UInt8 = bx < 4 ? 255 : 21
                tileBytes += [y, y, y, y, cb, cr]
            }
        }
        var tiled = TIFFWriter(16, 16, bits: 8, samples: 3, photometric: 6, compression: 8, cells: [storedZlib(tileBytes)])
        tiled.fields[278] = nil
        tiled.fields[322] = [16]
        tiled.fields[323] = [16]
        tiled.fields[530] = [2, 2]
        let foundTiled = try XCTUnwrap(pixels(tiled.file))
        XCTAssertEqual(Array(foundTiled[0 ..< 4]), [254, 0, 0, 255])
        XCTAssertEqual(Array(foundTiled[8 * 4 ..< 9 * 4]), [0, 181, 0, 255])
        XCTAssertEqual(Array(foundTiled[(8 * 16 + 8) * 4 ..< (8 * 16 + 9) * 4]), [0, 255, 1, 255])

        var multi5x5 = TIFFWriter(5, 5, bits: 8, samples: 3, photometric: 6, rows: 2, cells: [
            [76, 120, 180, 220, 85, 255, 150, 100, 50, 200, 44, 21, 29, 0, 90, 0, 255, 107],
            [100, 140, 160, 200, 200, 60, 80, 90, 100, 110, 128, 128, 200, 0, 100, 0, 44, 21],
            [50, 100, 0, 0, 85, 255, 150, 200, 0, 0, 44, 21, 250, 0, 0, 0, 128, 128],
        ])
        multi5x5.fields[530] = [2, 2]
        let found5x5 = try XCTUnwrap(pixels(multi5x5.file))
        XCTAssertEqual(Array(found5x5[0 ..< 4]), [254, 0, 0, 255])
        XCTAssertEqual(Array(found5x5[(4 * 5 + 4) * 4 ..< (4 * 5 + 5) * 4]), [250, 250, 250, 255])

        var extremeRBW = TIFFWriter(2, 1, bits: 8, samples: 3, photometric: 6, cells: [[255, 255, 255, 0, 0, 0]])
        extremeRBW.fields[530] = [1, 1]
        extremeRBW.fields[529] = [1, 2, 2, 1_000_000, 1, 4]
        extremeRBW.fields[532] = [0, 1, 1, 1_000_000_000, 128, 1, 129, 1, 128, 1, 129, 1]
        let extremePixels = try XCTUnwrap(pixels(extremeRBW.file))
        XCTAssertEqual(extremePixels.count, 8)
    }

    func testScalingOrientationCancellationAndTruncatedStrips() throws {
        var f32 = TIFFWriter(4, 2, bits: 32, samples: 3, photometric: 2, compression: 8, cells: [
            storedZlib(encodePred3Row([1, 0, 0, 1, 0, 0, 0, 1, 0, 0, 1, 0], bits: 32, step: 3) + encodePred3Row([0, 0, 1, 0, 0, 1, 1, 1, 1, 1, 1, 1], bits: 32, step: 3)),
        ])
        f32.fields[274] = [6]
        f32.fields[317] = [3]
        f32.fields[339] = [3, 3, 3]
        XCTAssertEqual(pixels(f32.file, width: 2, height: 2, isTurned: true), [0, 0, 255, 255, 255, 0, 0, 255, 255, 255, 255, 255, 0, 255, 0, 255])
        var ycc = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, cells: [[76, 76, 76, 76, 85, 255, 150, 150, 150, 150, 44, 21]])
        ycc.fields[274] = [6]
        ycc.fields[530] = [2, 2]
        XCTAssertEqual(pixels(ycc.file, width: 2, height: 1, isTurned: true), [254, 0, 0, 255, 0, 255, 1, 255])
        for file in [f32.file, ycc.file] {
            var calls = 0
            let pic = try XCTUnwrap(TIFFPicture(file, page: 0))
            XCTAssertNil(pic.premultipliedBGRA(width: pic.width, height: pic.height, isTurned: false, isCancelled: {
                calls += 1
                return calls >= 1
            }, jpeg: { _, _, _ in nil }))
        }
        var emptyYccP2 = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, compression: 8, rows: 1, cells: [storedZlib([76, 85, 255, 0, 0, 0, 0, 0, 0, 0, 0, 0]), []])
        emptyYccP2.fields[317] = [2]
        emptyYccP2.fields[530] = [1, 1]
        let foundTrunc = try XCTUnwrap(pixels(emptyYccP2.file))
        XCTAssertEqual(Array(foundTrunc[16 ..< 32]), [0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255, 0, 0, 0, 255])
    }

    func testInvalidFloatUInt32AndYCbCrAreRefusedAndFuzzingNeverCrashes() {
        let baseFloat = TIFFWriter(4, 2, bits: 32, samples: 3, photometric: 2, cells: [[UInt8](repeating: 0, count: 4 * 2 * 12)])
        let refusedFloat: [[Int: [Int]]] = [
            [258: [8, 8, 8], 339: [3, 3, 3]],
            [258: [24, 24, 24], 339: [3, 3, 3]],
            [258: [64, 64, 64], 339: [3, 3, 3]],
            [262: [3], 277: [1], 258: [32], 339: [3]],
            [262: [6], 339: [3, 3, 3]],
            [262: [8], 339: [3, 3, 3]],
            [262: [9], 339: [3, 3, 3]],
            [262: [8], 258: [16, 16, 16], 339: [3, 3, 3]],
            [262: [8], 339: [1, 1, 1]],
            [262: [9], 339: [1, 1, 1]],
            [259: [7], 339: [3, 3, 3]],
            [259: [8], 317: [2], 339: [3, 3, 3]],
            [259: [8], 317: [3], 339: [1, 1, 1]],
            [259: [8], 317: [4], 339: [3, 3, 3]],
            [339: [3, 1, 3]],
            [339: [2, 2, 2]],
            [256: [10000], 257: [10000], 339: [3, 3, 3]],
            [256: [1024], 257: [1], 277: [8], 258: [32, 32, 32, 32, 32, 32, 32, 32], 322: [1024], 323: [65536], 339: [3, 3, 3, 3, 3, 3, 3, 3]],
        ]
        for tags in refusedFloat {
            var writer = baseFloat
            writer.fields.merge(tags) { $1 }
            XCTAssertNil(TIFFPicture(writer.file, page: 0), "float \(tags)")
        }
        let baseYcc = TIFFWriter(4, 4, bits: 8, samples: 3, photometric: 6, cells: [[UInt8](repeating: 0, count: 48)])
        let refusedYcc: [[Int: [Int]]] = [
            [258: [16, 16, 16]],
            [277: [1], 258: [8]],
            [277: [4], 258: [8, 8, 8, 8]],
            [259: [3]],
            [259: [4]],
            [259: [8], 317: [2], 530: [2, 2]],
            [259: [8], 317: [3], 530: [1, 1]],
            [530: [0, 0]],
            [530: [3, 1]],
            [530: [1, 2]],
            [530: [2, 4]],
            [530: [8, 1]],
            [530: [2]],
            [529: [299, 1000, 0, 1000, 114, 1000]],
            [529: [299, 0, 587, 1000, 114, 1000]],
            [529: [299, 1000, 587, 1000]],
            [532: [255, 1, 0, 1, 128, 1, 255, 1, 128, 1, 255, 1]],
            [532: [0, 0, 255, 1, 128, 1, 255, 1, 128, 1, 255, 1]],
            [532: [0, 1, 255, 1]],
            [278: [3], 530: [2, 2]],
        ]
        for tags in refusedYcc {
            var writer = baseYcc
            writer.fields.merge(tags) { $1 }
            XCTAssertNil(TIFFPicture(writer.file, page: 0), "ycc \(tags)")
        }

        var corpus: [[UInt8]] = []
        var f32Pred = TIFFWriter(4, 2, bits: 32, samples: 3, photometric: 2, compression: 8, cells: [storedZlib(encodePred3Row([Float](repeating: 0.4, count: 24), bits: 32, step: 3))])
        f32Pred.fields[317] = [3]
        f32Pred.fields[339] = [3, 3, 3]
        corpus.append(f32Pred.file)
        var f16Pred = TIFFWriter(4, 2, bits: 16, samples: 4, photometric: 2, compression: 5, cells: [lzwEncode(encodePred3Row([Float](repeating: 0.5, count: 32), bits: 16, step: 4))])
        f16Pred.fields[317] = [3]
        f16Pred.fields[338] = [1]
        f16Pred.fields[339] = [3, 3, 3, 3]
        corpus.append(f16Pred.file)
        var u32Pred = TIFFWriter(4, 2, bits: 32, samples: 3, photometric: 2, compression: 8, cells: [storedZlib([UInt8](repeating: 0x20, count: 96))])
        u32Pred.fields[317] = [2]
        u32Pred.fields[339] = [1, 1, 1]
        corpus.append(u32Pred.file)
        var yccChunky = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, compression: 8, cells: [storedZlib([76, 120, 180, 220, 85, 255, 150, 100, 50, 200, 44, 21])])
        yccChunky.fields[530] = [2, 2]
        corpus.append(yccChunky.file)
        var yccPlanar = TIFFWriter(4, 2, bits: 8, samples: 3, photometric: 6, compression: 8, cells: [storedZlib([76, 120, 150, 100, 180, 220, 50, 200]), storedZlib([85, 44]), storedZlib([255, 21])])
        yccPlanar.fields[284] = [2]
        yccPlanar.fields[317] = [2]
        yccPlanar.fields[530] = [2, 2]
        corpus.append(yccPlanar.file)

        let next = makeDamageTestRandom(seed: 42)
        var decoded = 0
        for _ in 0 ..< 600 {
            var file = corpus[next(corpus.count)]
            for _ in 0 ... next(4) { file[next(file.count)] = [0, 1, 0x7f, 0x80, 0xff, UInt8(next(256))][next(6)] }
            if next(6) == 0, file.count > 8 { file.removeLast(next(file.count - 8) + 1) }
            guard let pic = TIFFPicture(file, page: 0), pic.width * pic.height <= 4096 else { continue }
            let w = 1 + next(pic.width), h = 1 + next(pic.height)
            guard let px = pic.premultipliedBGRA(width: w, height: h, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }) else { continue }
            XCTAssertEqual(px.count, w * h * 4)
            decoded += 1
        }
        XCTAssertGreaterThan(decoded, 100)
    }
}
