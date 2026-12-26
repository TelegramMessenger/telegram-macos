import Foundation
import ImageDecodeTIFF
import XCTest

final class CMYKProfileTests: XCTestCase {
    private let inks: [[UInt8]] = [[0, 0, 0, 0], [255, 0, 0, 0], [0, 255, 0, 0], [0, 0, 255, 0], [0, 0, 0, 255], [85, 85, 170, 85]]
    private let lab: [UInt8] = [210, 128, 128, 150, 113, 128, 210, 158, 113, 210, 128, 173, 120, 128, 128, 140, 128, 163]

    private func mftTable(_ bytes: Int, pcs: String = "Lab ", grid: ((Int, Int, Int, Int) -> [Int])? = nil) -> [UInt8] {
        let number = PhotoshopWriter.number
        var table = Array((bytes == 1 ? "mft1" : "mft2").utf8) + [0, 0, 0, 0, 4, 3, 2, 0]
        for i in 0 ..< 9 { table += number(i % 4 == 0 ? 65536 : 0, 4) }
        if bytes == 2 { table += [1, 0, 1, 0] }
        let scale = bytes == 1 ? 1 : 257
        for channel in 0 ..< 4 {
            for i in 0 ... 255 { table += number((grid == nil && channel == 0 ? min(255, i * 2) : i) * scale, bytes) }
        }
        for i in 0 ..< 16 {
            let cyan = i >> 3, magenta = i >> 2 & 1, yellow = i >> 1 & 1, black = i & 1
            let color = grid?(cyan, magenta, yellow, black) ?? [210 - 60 * cyan - 90 * black, 128 + 30 * magenta - 15 * cyan, 140 + 45 * yellow - 15 * magenta + 30 * magenta * black]
            for value in color { table += number(grid == nil ? value * scale : bytes == 1 ? (value + 128) / 257 : value, bytes) }
        }
        for channel in 0 ..< 3 {
            for i in 0 ... 255 {
                let value = grid == nil ? max(0, i - (channel == 2 ? 12 : 0)) * (bytes == 1 ? 1 : 256) : i * scale
                table += number(value, bytes)
            }
        }
        return table
    }

    private func profile(_ bytes: Int, pcs: String = "Lab ") -> [UInt8] {
        ProfileWriter.icc(version: 2, space: "CMYK", pcs: pcs, intent: 0, tags: [("A2B0", mftTable(bytes, pcs: pcs))])
    }

    private func pixels(_ writer: TIFFWriter, width: Int? = nil) throws -> [UInt8] {
        let picture = try XCTUnwrap(TIFFPicture(writer.file, page: 0))
        return try XCTUnwrap(picture.premultipliedBGRA(width: width ?? picture.width, height: 1, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }))
    }

    private func pictures(_ profile: [UInt8]?, depth: Int, inks: [[UInt8]]? = nil) throws -> [[UInt8]] {
        let samplesInks = inks ?? self.inks
        func samples(_ values: [UInt8]) -> [UInt8] { depth == 8 ? values : values.flatMap { [$0, $0] } }
        var tiff = TIFFWriter(samplesInks.count, 1, bits: depth, samples: 4, photometric: 5, cells: [samples(samplesInks.flatMap { $0 })])
        let planes = (0 ..< 4).map { channel in samples(samplesInks.map { 255 - $0[channel] }) }
        var psd = PhotoshopWriter(width: samplesInks.count, height: 1, mode: 4, depth: depth, planes: planes)
        if let profile {
            tiff.fields[34675] = profile.map(Int.init)
            psd.resources = [(1039, profile)]
        }
        let picture = try XCTUnwrap(PhotoshopPicture(psd.file))
        let row = picture.premultipliedBGRA(width: samplesInks.count, height: 1, isTurned: false, isCancelled: { false })
        return try [pixels(tiff), XCTUnwrap(row)]
    }

    func testBothTableWidthsMatchICCLabInTIFFAndPhotoshop() throws {
        let expected = try pixels(TIFFWriter(inks.count, 1, samples: 3, photometric: 9, cells: [lab]))
        for bytes in [1, 2] {
            for depth in [8, 16] {
                for (index, row) in try pictures(profile(bytes), depth: depth).enumerated() {
                    XCTAssertEqual(row.count, expected.count)
                    let error = zip(row, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255
                    XCTAssertLessThanOrEqual(error, 1, "\(index == 0 ? "TIFF" : "PSD") \(depth) mft\(bytes) \(row)")
                }
            }
        }
    }

    func testTIFFConvertsInkBeforePremultiplicationAndScaling() throws {
        var tiff = TIFFWriter(2, 1, samples: 5, photometric: 5, cells: [inks[4] + [128] + inks[2] + [0]])
        tiff.fields[338] = [2]
        tiff.fields[34675] = profile(2).map(Int.init)
        let black = try pixels(TIFFWriter(1, 1, samples: 3, photometric: 9, cells: [Array(lab[12 ..< 15])]))
        let expected = black.map { UInt8((Int($0) * 128 + 127) / 255) }
        XCTAssertEqual(try pixels(tiff), expected + [0, 0, 0, 0])
        XCTAssertEqual(try pixels(tiff, width: 1), expected.map { $0 / 2 })
        tiff.fields[338] = [1]
        tiff.cells = [[0, 0, 0, 128, 128, 0, 0, 0, 0, 0]]
        XCTAssertEqual(try pixels(tiff), expected + [0, 0, 0, 0])
    }

    func testPhotoshopRemovesTheWhiteMatteBeforeApplyingTheInkTable() throws {
        let white: [UInt8] = [255, 255, 255]
        let planes = [white, white, white, [255, 127, 255], [128, 128, 0]]
        let writer = PhotoshopWriter(width: 3, height: 1, mode: 4, planes: planes, resources: [(1039, profile(2)), (1053, [0, 0, 0, 0])])
        let picture = try XCTUnwrap(PhotoshopPicture(writer.file))
        let row = picture.premultipliedBGRA(width: 3, height: 1, isTurned: false, isCancelled: { false })
        let ink = Array(lab.prefix(3)) + Array(lab[12 ..< 15])
        let opaque = try pixels(TIFFWriter(2, 1, samples: 3, photometric: 9, cells: [ink]))
        XCTAssertEqual(row, opaque.map { UInt8((Int($0) * 128 + 127) / 255) } + [0, 0, 0, 0])
    }

    func testRelativeIntentUsesItsOwnTableOrFallsBackToPerceptual() throws {
        var icc = profile(1)
        let expected = try pictures(icc, depth: 8)
        icc[67] = 1
        XCTAssertEqual(try pictures(icc, depth: 8), expected)
        icc[132 ..< 136] = Array("A2B1".utf8)[...]
        XCTAssertEqual(try pictures(icc, depth: 8), expected)
        icc[67] = 0
        XCTAssertEqual(try pictures(icc, depth: 8), try pictures(nil, depth: 8))
    }

    func testUnreadableOrUnsupportedTablesKeepTheUntaggedInkMix() throws {
        let expected = try pictures(nil, depth: 8)
        let valid = profile(2)
        for (index, value) in [(16, 0), (20, 0), (36, 0), (132, 0), (136, 255), (143, 0), (147, 0), (152, 3), (153, 4), (154, 1), (154, 255), (192, 0), (194, 0)] {
            var damaged = valid
            damaged[index] = UInt8(value)
            XCTAssertEqual(try pictures(damaged, depth: 8), expected, "offset \(index)")
        }
        XCTAssertEqual(try pictures(Array(valid.dropLast()), depth: 8), expected)
    }

    func testMABBothPrecisionsAndNonUniformGridMatchICCV4LabInTIFFAndPhotoshop() throws {
        let dims = [2, 3, 2, 4]
        func clutValue(_ c: Int, _ m: Int, _ y: Int, _ k: Int) -> [Int] {
            let l = max(0, min(65535, 65535 - 12000 * c - 8000 * m - 10000 * k))
            let a = max(0, min(65535, 0x8080 + 5000 * m - 6000 * c))
            let b = max(0, min(65535, 0x8080 + 7000 * y - 3000 * m + 1500 * k))
            return [l, a, b]
        }
        let aCurves = [
            ProfileWriter.identityCurve(),
            ProfileWriter.gammaCurve(2.0),
            ProfileWriter.tableCurve([0, 16384, 65535]),
            ProfileWriter.paraCurve(3, [1.0, 1.0, 0.0, 0.5, 0.2]),
        ]
        let mCurves = [
            ProfileWriter.paraCurve(4, [2.0, 1.0, 0.0, 0.5, 0.7, 0.05, 0.02]),
            ProfileWriter.gammaCurve(1.25),
            ProfileWriter.identityCurve(),
        ]
        let matrix: [Double] = [
            0.8, 0.1, 0.0,
            0.0, 0.9, 0.1,
            0.0, 0.0, 1.0,
            0.05, -0.02, 0.0,
        ]
        let bCurves = [
            ProfileWriter.paraCurve(0, [0.9]),
            ProfileWriter.paraCurve(1, [1.2, 0.9, 0.05]),
            ProfileWriter.paraCurve(2, [1.0, 0.8, 0.1, 0.02]),
        ]
        let sampleInks: [[UInt8]] = [
            [0, 0, 0, 0],
            [255, 0, 0, 0],
            [0, 128, 0, 0],
            [0, 255, 128, 0],
            [0, 0, 0, 255],
            [128, 128, 128, 170],
        ]
        func expectedColor(_ ink: [UInt8]) -> [UInt8] {
            let c = Double(ink[0]) / 255
            let m = pow(Double(ink[1]) / 255, 2.0) * 2
            let yRaw = Double(ink[2]) / 255
            let y = yRaw <= 0.5 ? yRaw * 0.5 : 0.25 + (yRaw - 0.5) * 1.5
            let kRaw = Double(ink[3]) / 255
            let k = (kRaw >= 0.2 ? kRaw : 0.5 * kRaw) * 3
            func sample(_ ci: Int, _ mi: Int, _ yi: Int, _ ki: Int) -> [Double] {
                clutValue(ci, mi, yi, ki).map { Double($0) / 65535 }
            }
            let ci = min(0, Int(c)), mi = min(1, Int(m)), yi = min(0, Int(y)), ki = min(2, Int(k))
            func lerp(_ a: [Double], _ b: [Double], _ t: Double) -> [Double] {
                zip(a, b).map { $0 + ($1 - $0) * t }
            }
            func tetra(_ cv: Int) -> [Double] {
                let mf = m - Double(mi), yf = y - Double(yi), kf = k - Double(ki)
                var legs = [(mf, (1, 0, 0)), (yf, (0, 1, 0)), (kf, (0, 0, 1))]
                legs.sort { $0.0 > $1.0 }
                let p0 = sample(cv, mi, yi, ki)
                let p1 = sample(cv, mi + legs[0].1.0, yi + legs[0].1.1, ki + legs[0].1.2)
                let p2 = sample(cv, mi + legs[0].1.0 + legs[1].1.0, yi + legs[0].1.1 + legs[1].1.1, ki + legs[0].1.2 + legs[1].1.2)
                let p3 = sample(cv, mi + 1, yi + 1, ki + 1)
                return (0 ..< 3).map { index -> Double in
                    let first: Double = (p1[index] - p0[index]) * legs[0].0, second: Double = (p2[index] - p1[index]) * legs[1].0, third: Double = (p3[index] - p2[index]) * legs[2].0
                    return p0[index] + first + second + third
                }
            }
            let raw = lerp(tetra(ci), tetra(ci + 1), c - Double(ci))
            let v = [
                min(1, max(0, raw[0] >= 0.7 ? pow(raw[0], 2.0) + 0.05 : 0.5 * raw[0] + 0.02)),
                min(1, max(0, pow(raw[1], 1.25))),
                min(1, max(0, raw[2])),
            ]
            let mx0 = min(1, max(0, matrix[0] * v[0] + matrix[1] * v[1] + matrix[2] * v[2] + matrix[9]))
            let mx1 = min(1, max(0, matrix[3] * v[0] + matrix[4] * v[1] + matrix[5] * v[2] + matrix[10]))
            let mx2 = min(1, max(0, matrix[6] * v[0] + matrix[7] * v[1] + matrix[8] * v[2] + matrix[11]))
            let l = min(1, max(0, pow(mx0, 0.9))) * 65535
            let a = min(1, max(0, mx1 >= -0.05 / 0.9 ? pow(max(0, 0.9 * mx1 + 0.05), 1.2) : 0)) * 65535
            let b = min(1, max(0, mx2 >= -0.1 / 0.8 ? max(0, 0.8 * mx2 + 0.1) + 0.02 : 0.02)) * 65535
            return ProfileWriter.bgraFromLabV4(l, a, b)
        }
        let expected = sampleInks.flatMap(expectedColor)
        for precision in [1, 2] {
            let icc = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 0, tags: [("A2B0", ProfileWriter.mab(channels: 4, precision: precision, dims: dims, aCurves: aCurves, mCurves: mCurves, matrix: matrix, bCurves: bCurves, clut: { clutValue($0[0], $0[1], $0[2], $0[3]) }))])
            for depth in [8, 16] {
                for (index, row) in try pictures(icc, depth: depth, inks: sampleInks).enumerated() {
                    let error = zip(row, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255
                    XCTAssertLessThanOrEqual(error, precision == 1 ? 2 : 1, "\(index == 0 ? "TIFF" : "PSD") \(depth) p\(precision) \(row) != \(expected)")
                }
            }
        }
    }

    func testMABUsesV4NeutralAndWhiteLabEncodingWithoutMOrMatrix() throws {
        func clutValue(_ c: Int, _ m: Int, _ y: Int, _ k: Int) -> [Int] {
            if c == 1 { return [0x8080, 0x8080, 0x8080] }
            if k == 1 { return [0, 0x8080, 0x8080] }
            return [0xFFFF, 0x8080, 0x8080]
        }
        let curves4 = (0 ..< 4).map { _ in ProfileWriter.identityCurve() }
        let curves3 = (0 ..< 3).map { _ in ProfileWriter.identityCurve() }
        let icc = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 0, tags: [("A2B0", ProfileWriter.mab(channels: 4, precision: 1, dims: [2, 2, 2, 2], aCurves: curves4, bCurves: curves3, clut: { clutValue($0[0], $0[1], $0[2], $0[3]) }))])
        let testInks: [[UInt8]] = [[0, 0, 0, 0], [255, 0, 0, 0], [0, 0, 0, 255]]
        let expected = ProfileWriter.bgraFromLabV4(65535, 0x8080, 0x8080) + ProfileWriter.bgraFromLabV4(0x8080, 0x8080, 0x8080) + ProfileWriter.bgraFromLabV4(0, 0x8080, 0x8080)
        for row in try pictures(icc, depth: 8, inks: testInks) {
            XCTAssertEqual(row, expected)
            XCTAssertEqual(row[4], row[5])
            XCTAssertEqual(row[5], row[6])
        }
    }

    func testMixedV2PerceptualAndV4RelativeIntentSelection() throws {
        func v4Clut(_ c: Int, _ m: Int, _ y: Int, _ k: Int) -> [Int] { [0xFFFF - 0x4000 * c, 0x8080, 0x8080] }
        let mab = ProfileWriter.mab(channels: 4, precision: 2, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in ProfileWriter.identityCurve() }, bCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, clut: { v4Clut($0[0], $0[1], $0[2], $0[3]) })
        let mft = mftTable(2)
        let testInks: [[UInt8]] = [[0, 0, 0, 0], [255, 0, 0, 0]]
        let v4Only = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 1, tags: [("A2B1", mab)])
        let mixed = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 1, tags: [("A2B0", mft), ("A2B1", mab)])
        let v4Expected = try pictures(v4Only, depth: 8, inks: testInks)
        XCTAssertEqual(try pictures(mixed, depth: 8, inks: testInks), v4Expected)
        let perceptual = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 0, tags: [("A2B0", mft), ("A2B1", mab)])
        XCTAssertNotEqual(try pictures(perceptual, depth: 8, inks: testInks), v4Expected)
        let fallback = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 1, tags: [("A2B0", mab)])
        XCTAssertEqual(try pictures(fallback, depth: 8, inks: testInks), v4Expected)
    }

    func testXYZPCSInMFTAndMABMatchesD50LinearSRGB() throws {
        let targets: [(Double, Double, Double)] = [
            (0.9642, 1.0, 0.8249),
            (0.43607, 0.22250, 0.01393),
            (0.38506, 0.71687, 0.09710),
            (0.14307, 0.06062, 0.71417),
            (0.0, 0.0, 0.0),
            (1.9, 1.9, 1.9),
        ]
        func encodedXYZ(_ xyz: (Double, Double, Double)) -> [Int] {
            [xyz.0, xyz.1, xyz.2].map { min(65535, max(0, Int(($0 * 32768).rounded()))) }
        }
        func clut(_ c: Int, _ m: Int, _ y: Int, _ k: Int) -> [Int] {
            if c == 1 { return encodedXYZ(targets[1]) }
            if m == 1 { return encodedXYZ(targets[2]) }
            if y == 1 { return encodedXYZ(targets[3]) }
            if k == 1 { return encodedXYZ(targets[4]) }
            return encodedXYZ(targets[0])
        }
        let sampleInks: [[UInt8]] = [[0, 0, 0, 0], [255, 0, 0, 0], [0, 255, 0, 0], [0, 0, 255, 0], [0, 0, 0, 255]]
        let expected = targets.prefix(5).flatMap { xyz -> [UInt8] in
            let rgb = ProfileWriter.srgbFromD50(xyz.0, xyz.1, xyz.2)
            return [rgb[2], rgb[1], rgb[0], 255]
        }
        let mft1 = ProfileWriter.icc(version: 2, space: "CMYK", pcs: "XYZ ", intent: 0, tags: [("A2B0", mftTable(1, pcs: "XYZ ", grid: clut))])
        let mft2 = ProfileWriter.icc(version: 2, space: "CMYK", pcs: "XYZ ", intent: 0, tags: [("A2B0", mftTable(2, pcs: "XYZ ", grid: clut))])
        let mab = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "XYZ ", intent: 0, tags: [("A2B0", ProfileWriter.mab(channels: 4, precision: 2, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in ProfileWriter.identityCurve() }, bCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, clut: { clut($0[0], $0[1], $0[2], $0[3]) }))])
        let mft1Expected = targets.prefix(5).flatMap { xyz -> [UInt8] in
            let quantized = encodedXYZ(xyz).map { Double(($0 + 128) / 257 * 257) / 32768 }
            let rgb = ProfileWriter.srgbFromD50(quantized[0], quantized[1], quantized[2])
            return [rgb[2], rgb[1], rgb[0], 255]
        }
        for (icc, target) in [(mft1, mft1Expected), (mft2, expected), (mab, expected)] {
            for row in try pictures(icc, depth: 8, inks: sampleInks) {
                let error = zip(row, target).map { abs(Int($0) - Int($1)) }.max() ?? 255
                XCTAssertLessThanOrEqual(error, 1, "\(row) != \(target)")
            }
        }
        let overWhite = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "XYZ ", intent: 0, tags: [("A2B0", ProfileWriter.mab(channels: 4, precision: 2, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in ProfileWriter.identityCurve() }, bCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, clut: { _ in encodedXYZ(targets[5]) }))])
        for row in try pictures(overWhite, depth: 8, inks: [[0, 0, 0, 0]]) {
            XCTAssertEqual(row, [255, 255, 255, 255])
        }
    }

    func testMABPremultiplicationAndWhiteMatteRemoval() throws {
        func clut(_ c: Int, _ m: Int, _ y: Int, _ k: Int) -> [Int] {
            k == 1 ? [0x6000, 0x8080, 0x8080] : [0xFFFF, 0x8080, 0x8080]
        }
        let icc = ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 0, tags: [("A2B0", ProfileWriter.mab(channels: 4, precision: 2, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in ProfileWriter.identityCurve() }, bCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, clut: { clut($0[0], $0[1], $0[2], $0[3]) }))])
        let black = ProfileWriter.bgraFromLabV4(0x6000, 0x8080, 0x8080)
        let premultiplied = black.map { UInt8((Int($0) * 128 + 127) / 255) }
        var tiff = TIFFWriter(2, 1, samples: 5, photometric: 5, cells: [[0, 0, 0, 255, 128, 0, 255, 0, 0, 0]])
        tiff.fields[338] = [2]
        tiff.fields[34675] = icc.map(Int.init)
        XCTAssertEqual(try pixels(tiff), premultiplied + [0, 0, 0, 0])
        XCTAssertEqual(try pixels(tiff, width: 1), premultiplied.map { $0 / 2 })
        let white: [UInt8] = [255, 255]
        let writer = PhotoshopWriter(width: 2, height: 1, mode: 4, planes: [white, white, white, [127, 255], [128, 0]], resources: [(1039, icc), (1053, [0, 0, 0, 0])])
        let psd = try XCTUnwrap(PhotoshopPicture(writer.file))
        XCTAssertEqual(psd.premultipliedBGRA(width: 2, height: 1, isTurned: false, isCancelled: { false }), premultiplied + [0, 0, 0, 0])
    }

    func testMalformedMABTablesKeepTheUntaggedInkMix() throws {
        let expected = try pictures(nil, depth: 8)
        let number = PhotoshopWriter.number
        let validTag = ProfileWriter.mab(channels: 4, precision: 2, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in ProfileWriter.identityCurve() }, mCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0], bCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, clut: { _ in [0x8000, 0x8080, 0x8080] })
        func wrap(_ tag: [UInt8], extra: [(String, [UInt8])] = []) -> [UInt8] {
            ProfileWriter.icc(version: 4, space: "CMYK", pcs: "Lab ", intent: 0, tags: [("A2B0", tag)] + extra)
        }
        var variants: [[UInt8]] = []
        for fieldOffset in [12, 16, 20, 24, 28] {
            var missing = validTag
            missing[fieldOffset ..< fieldOffset + 4] = [0, 0, 0, 0][...]
            variants.append(wrap(missing))
        }
        for badOffset in [28, 34, validTag.count] {
            var bad = validTag
            bad[12 ..< 16] = number(badOffset, 4)[...]
            variants.append(wrap(bad))
        }
        var wrongChannels = validTag
        wrongChannels[8] = 3
        variants.append(wrap(wrongChannels))
        var wrongOut = validTag
        wrongOut[9] = 4
        variants.append(wrap(wrongOut))
        let clutOffset = Int(validTag[24]) << 24 | Int(validTag[25]) << 16 | Int(validTag[26]) << 8 | Int(validTag[27])
        for badDim in [1, 34] {
            var bad = validTag
            bad[clutOffset] = UInt8(badDim)
            variants.append(wrap(bad))
        }
        for badPrecision in [0, 3] {
            var bad = validTag
            bad[clutOffset + 16] = UInt8(badPrecision)
            variants.append(wrap(bad))
        }
        variants.append(wrap(Array(validTag.dropLast())))
        var shortMatrix = validTag
        shortMatrix[16 ..< 20] = number(validTag.count - 44, 4)[...]
        variants.append(wrap(shortMatrix))
        var badCurve = validTag
        badCurve[32 ..< 36] = Array("nope".utf8)[...]
        variants.append(wrap(badCurve))
        var badPara = validTag
        badPara[32 ..< 44] = (Array("para".utf8) + [0, 0, 0, 0, 0, 5, 0, 0])[...]
        variants.append(wrap(badPara))
        var zeroAPara = validTag
        let badCurveBytes = ProfileWriter.paraCurve(1, [1.0, 0.0, 0.0])
        zeroAPara[32 ..< 32 + badCurveBytes.count] = badCurveBytes[...]
        variants.append(wrap(zeroAPara))
        var escaped = validTag
        escaped[12 ..< 16] = number(validTag.count, 4)[...]
        variants.append(wrap(escaped, extra: [("A2B2", ProfileWriter.identityCurve() + ProfileWriter.identityCurve() + ProfileWriter.identityCurve())]))
        var escapingCurve = validTag + Array("curv".utf8) + [0, 0, 0, 0, 0, 0, 0, 1]
        escapingCurve[12 ..< 16] = number(validTag.count, 4)[...]
        variants.append(wrap(escapingCurve, extra: [("A2B2", [0, 0, 0, 0] + ProfileWriter.identityCurve() + ProfileWriter.identityCurve())]))
        let zeroA = validTag[0 ..< validTag.count] + zeroAPara + ProfileWriter.identityCurve() + ProfileWriter.identityCurve()
        var zeroATag = Array(zeroA)
        zeroATag[12 ..< 16] = number(validTag.count, 4)[...]
        variants.append(wrap(zeroATag))
        var overflowingCount = validTag
        overflowingCount[32 ..< 44] = (Array("curv".utf8) + [0, 0, 0, 0] + number(100, 4))[...]
        variants.append(wrap(overflowingCount))
        for (index, damaged) in variants.enumerated() {
            XCTAssertEqual(try pictures(damaged, depth: 8), expected, "variant \(index)")
        }
    }
}
