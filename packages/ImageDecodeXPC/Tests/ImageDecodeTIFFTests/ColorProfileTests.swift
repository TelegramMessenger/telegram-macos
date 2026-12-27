import Foundation
import ImageDecodeTIFF
import XCTest

final class ColorProfileTests: XCTestCase {
    private func xyzTag(_ x: Double, _ y: Double, _ z: Double) -> [UInt8] {
        Array("XYZ ".utf8) + [0, 0, 0, 0] + ProfileWriter.fixed(x) + ProfileWriter.fixed(y) + ProfileWriter.fixed(z)
    }

    private func mft(bytes: Int, channels: Int, side: Int, pcs: String, clut: ([Int]) -> [Int]) -> [UInt8] {
        let number = PhotoshopWriter.number
        var table = Array((bytes == 1 ? "mft1" : "mft2").utf8) + [0, 0, 0, 0, UInt8(channels), 3, UInt8(side), 0]
        for i in 0 ..< 9 { table += number(i % 4 == 0 ? 65536 : 0, 4) }
        if bytes == 2 { table += [1, 0, 1, 0] }
        let scale = bytes == 1 ? 1 : 257
        for _ in 0 ..< channels {
            for i in 0 ... 255 { table += number(i * scale, bytes) }
        }
        func emit(_ coords: [Int]) {
            if coords.count == channels {
                for value in clut(coords) {
                    table += number(bytes == 1 ? (value + 128) / 257 : value, bytes)
                }
                return
            }
            for index in 0 ..< side {
                emit(coords + [index])
            }
        }
        emit([])
        for _ in 0 ..< 3 {
            for i in 0 ... 255 {
                let value = bytes == 1 ? i : i * 257
                table += number(value, bytes)
            }
        }
        return table
    }

    private func tiffPixels(_ file: [UInt8]) throws -> [UInt8] {
        let picture = try XCTUnwrap(TIFFPicture(file, page: 0))
        return try XCTUnwrap(picture.premultipliedBGRA(width: picture.width, height: picture.height, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }))
    }

    private func psdPixels(_ file: [UInt8]) throws -> [UInt8] {
        let picture = try XCTUnwrap(PhotoshopPicture(file))
        return try XCTUnwrap(picture.premultipliedBGRA(width: picture.width, height: picture.height, isTurned: false, isCancelled: { false }))
    }

    private func rgb(_ profile: [UInt8]?, _ colors: [(Int, Int, Int)]) throws -> [[UInt8]] {
        var tiff = TIFFWriter(colors.count, 1, samples: 3, photometric: 2, cells: [colors.flatMap { [UInt8($0.0), UInt8($0.1), UInt8($0.2)] }])
        tiff.fields[34675] = profile.map { $0.map(Int.init) }
        let pixels = try tiffPixels(tiff.file)
        return colors.indices.map { [pixels[$0 * 4 + 2], pixels[$0 * 4 + 1], pixels[$0 * 4]] }
    }

    private func gray(_ profile: [UInt8]?, _ levels: [UInt8]) throws -> [UInt8] {
        var tiff = TIFFWriter(levels.count, 1, samples: 1, photometric: 1, cells: [levels])
        tiff.fields[34675] = profile.map { $0.map(Int.init) }
        return try tiffPixels(tiff.file)
    }

    private func p3Profile(_ first: [(String, [UInt8])] = []) -> [UInt8] {
        let curve = ProfileWriter.paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        return ProfileWriter.icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: first + [
            ("rXYZ", xyzTag(0.515121, 0.241196, -0.001053)),
            ("gXYZ", xyzTag(0.291977, 0.692245, 0.041885)),
            ("bXYZ", xyzTag(0.157104, 0.066574, 0.784073)),
            ("rTRC", curve), ("gTRC", curve), ("bTRC", curve),
        ])
    }

    private func assertNear(_ got: [[UInt8]], _ want: [[UInt8]], line: UInt = #line) {
        let error = zip(got.joined(), want.joined()).map { abs(Int($0) - Int($1)) }.max() ?? 255
        XCTAssertLessThanOrEqual(error, 1, line: line)
    }

    func testGrayMABMFTAndTintedLabInTIFFAndPhotoshop() throws {
        let samples: [UInt8] = [0, 64, 128, 192, 255]
        func sepia(_ coords: [Int]) -> [Int] {
            let t = Double(coords[0]) / 2
            let l = Int((t * 65535).rounded())
            let a = Int((0x8080 + t * 4000).rounded())
            let b = Int((0x8080 + t * 8000).rounded())
            return [l, a, b]
        }
        let table = ProfileWriter.mab(channels: 1, precision: 2, dims: [3], aCurves: [ProfileWriter.identityCurve()], mCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0], bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], clut: sepia)
        let profile = ProfileWriter.icc(version: 4, space: "GRAY", pcs: "Lab ", tags: [("A2B0", table)])
        let expected = samples.flatMap { sample -> [UInt8] in
            let t = Double(sample) / 255
            return ProfileWriter.bgraFromLabV4(t * 65535, 0x8080 + t * 4000, 0x8080 + t * 8000)
        }
        var tiff = TIFFWriter(samples.count, 1, samples: 1, photometric: 1, cells: [samples])
        tiff.fields[34675] = profile.map(Int.init)
        var whiteZero = TIFFWriter(samples.count, 1, samples: 1, photometric: 0, cells: [samples.map { 255 - $0 }])
        whiteZero.fields[34675] = profile.map(Int.init)
        var psd = PhotoshopWriter(width: samples.count, height: 1, mode: 1, planes: [samples])
        psd.resources = [(1039, profile)]
        for got in [try tiffPixels(tiff.file), try tiffPixels(whiteZero.file), try psdPixels(psd.file)] {
            let error = zip(got, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255
            XCTAssertLessThanOrEqual(error, 1, "\(got) != \(expected)")
        }
        XCTAssertNotEqual(expected[18], expected[16])
        var assocTIFF = TIFFWriter(1, 1, samples: 2, photometric: 1, cells: [[128, 128]])
        assocTIFF.fields[338] = [1]
        assocTIFF.fields[34675] = profile.map(Int.init)
        let assocExpected = ProfileWriter.bgraFromLabV4(65535, 0x8080 + 4000, 0x8080 + 8000).map { UInt8((Int($0) * 128 + 127) / 255) }
        XCTAssertEqual(zip(try tiffPixels(assocTIFF.file), assocExpected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 0)

        for bytes in [1, 2] {
            let mftProfile = ProfileWriter.icc(version: 2, space: "GRAY", pcs: "XYZ ", tags: [("A2B0", mft(bytes: bytes, channels: 1, side: 2, pcs: "XYZ ") { coords in
                coords[0] == 0 ? [0, 0, 0] : [Int((0.9642 * 32768).rounded()), 32768, Int((0.8249 * 32768).rounded())]
            })])
            let got = try gray(mftProfile, [0, 255])
            XCTAssertEqual(Array(got.prefix(4)), [0, 0, 0, 255])
            XCTAssertTrue(got.suffix(4).allSatisfy { $0 >= 253 })
        }
        let mftLabProfile = ProfileWriter.icc(version: 2, space: "GRAY", pcs: "Lab ", tags: [("A2B0", mft(bytes: 2, channels: 1, side: 2, pcs: "Lab ") { coords in
            coords[0] == 0 ? [0, 0x8000, 0x8000] : [0xFF00, 0x8000, 0x8000]
        })])
        XCTAssertEqual(try gray(mftLabProfile, [0, 255]), [0, 0, 0, 255, 255, 255, 255, 255])
    }

    func testRGBMABAllFourTopologiesMatchReference() throws {
        let p3Matrix: [Double] = [
            0.515121, 0.291977, 0.157104,
            0.241196, 0.692245, 0.066574,
            -0.001053, 0.041885, 0.784073,
            0.0, 0.0, 0.0,
        ].enumerated().map { $0.offset < 9 ? $0.element * 32768 / 65535 : $0.element }
        let srgbCurve = ProfileWriter.paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        let mmbProfile = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", ProfileWriter.mab(channels: 3, mCurves: [srgbCurve, srgbCurve, srgbCurve], matrix: p3Matrix, bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()]))])
        let steps = Array(stride(from: 0, through: 255, by: 51))
        let cube = steps.flatMap { r in steps.flatMap { g in steps.map { b in (r, g, b) } } }
        assertNear(try rgb(mmbProfile, cube), try rgb(p3Profile(), cube))
        let bOnlyProfile = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", ProfileWriter.mab(channels: 3, bCurves: [ProfileWriter.gammaCurve(2.0), ProfileWriter.identityCurve(), ProfileWriter.paraCurve(0, [0.5])]))])
        let midExpected = ProfileWriter.bgraFromLabV4(pow(128.0 / 255, 2.0) * 65535, 128.0 / 255 * 65535, pow(128.0 / 255, 0.5) * 65535)
        assertNear(try rgb(bOnlyProfile, [(128, 128, 128)]), [[midExpected[2], midExpected[1], midExpected[0]]])
        let dims = [2, 3, 4]
        func clutValue(_ coords: [Int]) -> [Int] {
            let r = coords[0], g = coords[1], b = coords[2]
            return [
                max(0, min(65535, 16000 + 25000 * r + 8000 * g)),
                max(0, min(65535, 0x8080 + 6000 * r - 4000 * g)),
                max(0, min(65535, 0x8080 + 5000 * b - 3000 * r)),
            ]
        }
        let sampleRGB: [(Int, Int, Int)] = [(0, 0, 0), (255, 0, 0), (128, 96, 170), (255, 255, 255), (64, 200, 32)]
        let fullMatrix: [Double] = [0.9, 0.05, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.95, 0.02, -0.01, 0.0]
        func evalFull(_ rgb: (Int, Int, Int)) -> [UInt8] {
            let x = Double(rgb.0) / 255, y = Double(rgb.1) / 255 * 2, z = Double(rgb.2) / 255 * 3
            let xi = min(0, Int(x)), yi = min(1, Int(y)), zi = min(2, Int(z))
            var legs = [(x - Double(xi), (1, 0, 0)), (y - Double(yi), (0, 1, 0)), (z - Double(zi), (0, 0, 1))]
            legs.sort { $0.0 > $1.0 }
            func sample(_ i: Int, _ j: Int, _ k: Int) -> [Double] { clutValue([i, j, k]).map { Double($0) / 65535 } }
            let p0 = sample(xi, yi, zi)
            let p1 = sample(xi + legs[0].1.0, yi + legs[0].1.1, zi + legs[0].1.2)
            let p2 = sample(xi + legs[0].1.0 + legs[1].1.0, yi + legs[0].1.1 + legs[1].1.1, zi + legs[0].1.2 + legs[1].1.2)
            let p3 = sample(xi + 1, yi + 1, zi + 1)
            let raw = (0 ..< 3).map { (i: Int) -> Double in
                let first: Double = (p1[i] - p0[i]) * legs[0].0, second: Double = (p2[i] - p1[i]) * legs[1].0, third: Double = (p3[i] - p2[i]) * legs[2].0
                return p0[i] + first + second + third
            }
            let m0 = min(1, max(0, fullMatrix[0] * raw[0] + fullMatrix[1] * raw[1] + fullMatrix[2] * raw[2] + fullMatrix[9])) * 65535
            let m1 = min(1, max(0, fullMatrix[3] * raw[0] + fullMatrix[4] * raw[1] + fullMatrix[5] * raw[2] + fullMatrix[10])) * 65535
            let m2 = min(1, max(0, fullMatrix[6] * raw[0] + fullMatrix[7] * raw[1] + fullMatrix[8] * raw[2] + fullMatrix[11])) * 65535
            return ProfileWriter.bgraFromLabV4(m0, m1, m2)
        }
        let aOnlyTag = ProfileWriter.mab(channels: 3, precision: 2, dims: dims, aCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], clut: clutValue)
        let fullTag = ProfileWriter.mab(channels: 3, precision: 2, dims: dims, aCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], mCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], matrix: fullMatrix, bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], clut: clutValue)
        let fullProfile = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", fullTag)])
        assertNear(try rgb(fullProfile, sampleRGB), sampleRGB.map { Array(evalFull($0).prefix(3).reversed()) })
        let aOnlyProfile = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", aOnlyTag)])
        let tiffBytes = sampleRGB.flatMap { [UInt8($0.0), UInt8($0.1), UInt8($0.2)] }
        var tiff = TIFFWriter(sampleRGB.count, 1, samples: 3, photometric: 2, cells: [tiffBytes])
        tiff.fields[34675] = aOnlyProfile.map(Int.init)
        var psd = PhotoshopWriter(width: sampleRGB.count, height: 1, mode: 3, planes: [sampleRGB.map { UInt8($0.0) }, sampleRGB.map { UInt8($0.1) }, sampleRGB.map { UInt8($0.2) }])
        psd.resources = [(1039, aOnlyProfile)]
        XCTAssertEqual(try tiffPixels(tiff.file), try psdPixels(psd.file))
    }

    func testRGBMFTIntentSelectionMPETFallbackAndStandardDetection() throws {
        let mft2 = mft(bytes: 2, channels: 3, side: 2, pcs: "Lab ") { coords in
            [0x4000 + coords[0] * 0x8000, 0x8000, 0x8000]
        }
        let mft1 = mft(bytes: 1, channels: 3, side: 2, pcs: "XYZ ") { coords in
            [coords[0] * 32768, coords[1] * 32768, coords[2] * 27030]
        }
        let a2b1Profile = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "Lab ", intent: 1, tags: [("A2B0", mft2), ("A2B1", ProfileWriter.mab(channels: 3, bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()]))])
        XCTAssertGreaterThan(try rgb(a2b1Profile, [(255, 128, 128)])[0][0], 200)
        let mft1Profile = ProfileWriter.icc(version: 2, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", mft1)])
        XCTAssertEqual(try rgb(mft1Profile, [(0, 0, 0)]), [[0, 0, 0]])
        let srgbCurve = ProfileWriter.paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        let srgbMatrix: [Double] = [
            0.43607, 0.38506, 0.14307,
            0.22250, 0.71687, 0.06062,
            0.01393, 0.09710, 0.71417,
            0, 0, 0,
        ].enumerated().map { $0.offset < 9 ? $0.element * 32768 / 65535 : $0.element }
        let srgbMAB = ProfileWriter.mab(channels: 3, mCurves: [srgbCurve, srgbCurve, srgbCurve], matrix: srgbMatrix, bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()])
        let srgbV4 = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", srgbMAB)])
        let probe = [(64, 128, 192), (200, 40, 90)]
        let untagged = try rgb(nil, probe)
        assertNear(try rgb(srgbV4, probe), untagged)
        let mpet = Array("mpet".utf8) + [UInt8](repeating: 0, count: 32)
        let withMPET = p3Profile([("A2B0", mpet)])
        XCTAssertEqual(try rgb(withMPET, probe), try rgb(p3Profile(), probe))
        XCTAssertNotEqual(try rgb(p3Profile(), probe), untagged)
        var brokenMAB = ProfileWriter.mab(channels: 3, bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()])
        brokenMAB[12 ..< 16] = [0, 0, 0, 0][...]
        let withBrokenMAB = p3Profile([("A2B0", brokenMAB)])
        XCTAssertEqual(try rgb(withBrokenMAB, probe), untagged)
    }

    func testInvalidProfilesAndFuzzAreSafelyRejected() throws {
        let number = PhotoshopWriter.number
        let srgbCurve = ProfileWriter.paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        let grayMAB = ProfileWriter.icc(version: 4, space: "GRAY", pcs: "Lab ", tags: [("A2B0", ProfileWriter.mab(channels: 1, dims: [2], aCurves: [ProfileWriter.identityCurve()], bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], clut: { _ in [0x8000, 0x8080, 0x8080] }))])
        let rgbMAB = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", ProfileWriter.mab(channels: 3, dims: [2, 2, 2], aCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()], clut: { _ in [0x4000, 0x4000, 0x4000] }))])
        let validTRC = p3Profile()
        let probe = [(64, 128, 192), (200, 40, 90)]
        let untagged = try rgb(nil, probe)
        let untaggedGray = try gray(nil, [64, 192])
        XCTAssertNotEqual(try gray(grayMAB, [64, 192]), untaggedGray)
        XCTAssertNotEqual(try rgb(rgbMAB, probe), untagged)
        XCTAssertNotEqual(try rgb(validTRC, probe), untagged)

        let badGrayNoCLUT = ProfileWriter.icc(version: 4, space: "GRAY", pcs: "Lab ", tags: [("A2B0", ProfileWriter.mab(channels: 1, bCurves: [ProfileWriter.identityCurve(), ProfileWriter.identityCurve(), ProfileWriter.identityCurve()]))])
        let badXYZLength = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [
            ("rXYZ", Array(xyzTag(0.5, 0.2, 0.0).prefix(16))),
            ("gXYZ", xyzTag(0.3, 0.7, 0.0)),
            ("bXYZ", xyzTag(0.1, 0.0, 0.8)),
            ("rTRC", srgbCurve), ("gTRC", srgbCurve), ("bTRC", srgbCurve),
        ])
        var badHeaderSize = validTRC
        badHeaderSize[0 ..< 4] = number(validTRC.count + 4, 4)[...]
        var badAligned = validTRC
        badAligned[136 ..< 140] = number(206, 4)[...]
        let badRGBSide = ProfileWriter.icc(version: 2, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", {
            var t = mft(bytes: 1, channels: 3, side: 2, pcs: "XYZ ") { _ in [0, 0, 0] }
            t[10] = 66
            return t
        }())])
        let badChannelCount = ProfileWriter.icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", ProfileWriter.mab(channels: 4, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in ProfileWriter.identityCurve() }, bCurves: (0 ..< 3).map { _ in ProfileWriter.identityCurve() }, clut: { _ in [0, 0, 0] }))])
        XCTAssertEqual(try gray(badGrayNoCLUT, [64, 192]), untaggedGray)
        for broken in [badXYZLength, badHeaderSize, badAligned, badRGBSide, badChannelCount] {
            XCTAssertEqual(try rgb(broken, probe), untagged)
        }

        let next = makeDamageTestRandom(seed: 0x51e7_a4d1_9b32_0077)
        for seed in [grayMAB, rgbMAB, validTRC] {
            for _ in 0 ..< 200 {
                var damaged = seed
                for _ in 0 ... next(4) { damaged[next(damaged.count)] = UInt8(next(256)) }
                _ = seed == grayMAB ? try gray(damaged, [128]) : try rgb(damaged, [(128, 64, 192)]).flatMap { $0 }
            }
        }
    }
}
