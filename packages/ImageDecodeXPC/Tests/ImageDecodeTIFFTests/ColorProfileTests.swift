import Foundation
import ImageDecodeTIFF
import XCTest

final class ColorProfileTests: XCTestCase {
    private func fixed(_ value: Double) -> [UInt8] {
        PhotoshopWriter.number(Int(Int32((value * 65536).rounded())), 4)
    }

    private func identityCurve() -> [UInt8] {
        Array("curv".utf8) + [0, 0, 0, 0, 0, 0, 0, 0]
    }

    private func gammaCurve(_ gamma: Double) -> [UInt8] {
        Array("curv".utf8) + [0, 0, 0, 0, 0, 0, 0, 1] + PhotoshopWriter.number(Int((gamma * 256).rounded()), 2) + [0, 0]
    }

    private func paraCurve(_ form: Int, _ params: [Double]) -> [UInt8] {
        Array("para".utf8) + [0, 0, 0, 0] + PhotoshopWriter.number(form, 2) + [0, 0] + params.flatMap(fixed)
    }

    private func xyzTag(_ x: Double, _ y: Double, _ z: Double) -> [UInt8] {
        Array("XYZ ".utf8) + [0, 0, 0, 0] + fixed(x) + fixed(y) + fixed(z)
    }

    private func icc(version: UInt8, space: String, pcs: String, intent: Int = 0, tags: [(String, [UInt8])]) -> [UInt8] {
        let number = PhotoshopWriter.number
        var body: [UInt8] = []
        var directory = number(tags.count, 4)
        let dataStart = 132 + tags.count * 12
        for (name, content) in tags {
            directory += Array(name.utf8) + number(dataStart + body.count, 4) + number(content.count, 4)
            body += content
            body += [UInt8](repeating: 0, count: (4 - content.count % 4) % 4)
        }
        var header = [UInt8](repeating: 0, count: 128)
        header[0 ..< 4] = number(dataStart + body.count, 4)[...]
        header[8] = version
        header[12 ..< 24] = Array(("mntr" + space + pcs).utf8)[...]
        header[36 ..< 40] = Array("acsp".utf8)[...]
        header[67] = UInt8(intent)
        header[68 ..< 80] = [0x0000f6d6, 0x00010000, 0x0000d32d].flatMap { number($0, 4) }[...]
        return header + directory + body
    }

    private func mab(channels: Int, precision: Int = 2, dims: [Int]? = nil, aCurves: [[UInt8]]? = nil, mCurves: [[UInt8]]? = nil, matrix: [Double]? = nil, bCurves: [[UInt8]], clut: (([Int]) -> [Int])? = nil) -> [UInt8] {
        let number = PhotoshopWriter.number
        var body: [UInt8] = []
        let bOffset = 32
        body += Array(bCurves.joined())
        let matrixOffset: Int
        let mOffset: Int
        if let matrix, let mCurves {
            matrixOffset = 32 + body.count
            body += matrix.flatMap(fixed)
            mOffset = 32 + body.count
            body += Array(mCurves.joined())
        } else {
            matrixOffset = 0
            mOffset = 0
        }
        let clutOffset: Int
        let aOffset: Int
        if let dims, let clut, let aCurves {
            clutOffset = 32 + body.count
            var dimsBytes = dims.map(UInt8.init)
            dimsBytes += [UInt8](repeating: 0, count: 16 - dimsBytes.count)
            body += dimsBytes + [UInt8(precision), 0, 0, 0]
            func emit(_ coords: [Int]) {
                if coords.count == dims.count {
                    for value in clut(coords) {
                        body += number(precision == 1 ? (value + 128) / 257 : value, precision)
                    }
                    return
                }
                for index in 0 ..< dims[coords.count] {
                    emit(coords + [index])
                }
            }
            emit([])
            while body.count % 4 != 0 { body.append(0) }
            aOffset = 32 + body.count
            body += Array(aCurves.joined())
        } else {
            clutOffset = 0
            aOffset = 0
        }
        var header = Array("mAB ".utf8) + [0, 0, 0, 0, UInt8(channels), 3, 0, 0]
        for offset in [bOffset, matrixOffset, mOffset, clutOffset, aOffset] {
            header += number(offset, 4)
        }
        return header + body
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

    private func srgbFromD50(_ x: Double, _ y: Double, _ z: Double) -> [UInt8] {
        let linear = [
            3.1338561 * x - 1.6168667 * y - 0.4906146 * z,
            -0.9787684 * x + 1.9161415 * y + 0.0334540 * z,
            0.0719453 * x - 0.2289914 * y + 1.4052427 * z,
        ]
        return linear.map { channel in
            let v = min(1, max(0, channel))
            let s = v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
            return UInt8((s * 255).rounded())
        }
    }

    private func rgbFromLab(_ l: Double, _ a: Double, _ b: Double) -> [UInt8] {
        let fy = (l + 16) / 116
        let fx = fy + a / 500
        let fz = fy - b / 200
        func inv(_ v: Double) -> Double { v > 6.0 / 29 ? v * v * v : (v - 4.0 / 29) * 108 / 841 }
        return srgbFromD50(0.9642 * inv(fx), inv(fy), 0.8249 * inv(fz))
    }

    private func bgraFromLabV4(_ lRaw: Double, _ aRaw: Double, _ bRaw: Double) -> [UInt8] {
        let rgb = rgbFromLab(lRaw * 100 / 65535, aRaw / 257 - 128, bRaw / 257 - 128)
        return [rgb[2], rgb[1], rgb[0], 255]
    }

    private func tiffPixels(_ file: [UInt8]) throws -> [UInt8] {
        let picture = try XCTUnwrap(TIFFPicture(file, page: 0))
        return try XCTUnwrap(picture.premultipliedBGRA(width: picture.width, height: picture.height, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }))
    }

    private func psdPixels(_ file: [UInt8]) throws -> [UInt8] {
        let picture = try XCTUnwrap(PhotoshopPicture(file))
        return try XCTUnwrap(picture.premultipliedBGRA(width: picture.width, height: picture.height, isTurned: false, isCancelled: { false }))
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
        let table = mab(channels: 1, precision: 2, dims: [3], aCurves: [identityCurve()], mCurves: [identityCurve(), identityCurve(), identityCurve()], matrix: [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0], bCurves: [identityCurve(), identityCurve(), identityCurve()], clut: sepia)
        let profile = icc(version: 4, space: "GRAY", pcs: "Lab ", tags: [("A2B0", table)])
        let expected = samples.flatMap { sample -> [UInt8] in
            let t = Double(sample) / 255
            return bgraFromLabV4(t * 65535, 0x8080 + t * 4000, 0x8080 + t * 8000)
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
        let assocExpected = bgraFromLabV4(65535, 0x8080 + 4000, 0x8080 + 8000).map { UInt8((Int($0) * 128 + 127) / 255) }
        XCTAssertEqual(zip(try tiffPixels(assocTIFF.file), assocExpected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 0)

        for bytes in [1, 2] {
            let mftProfile = icc(version: 2, space: "GRAY", pcs: "XYZ ", tags: [("A2B0", mft(bytes: bytes, channels: 1, side: 2, pcs: "XYZ ") { coords in
                coords[0] == 0 ? [0, 0, 0] : [Int((0.9642 * 32768).rounded()), 32768, Int((0.8249 * 32768).rounded())]
            })])
            let loaded = try XCTUnwrap(TIFFProfile(ArraySlice(mftProfile), levels: 256))
            XCTAssertEqual(loaded.channels, 1)
            XCTAssertEqual(loaded.grayColor(0), SIMD3(0, 0, 0))
            let white = loaded.grayColor(255)
            XCTAssertTrue([white.x, white.y, white.z].allSatisfy { $0 >= 253 })
        }
        let mftLabProfile = icc(version: 2, space: "GRAY", pcs: "Lab ", tags: [("A2B0", mft(bytes: 2, channels: 1, side: 2, pcs: "Lab ") { coords in
            coords[0] == 0 ? [0, 0x8000, 0x8000] : [0xFF00, 0x8000, 0x8000]
        })])
        let labLoaded = try XCTUnwrap(TIFFProfile(ArraySlice(mftLabProfile), levels: 256))
        XCTAssertEqual(labLoaded.grayColor(0), SIMD3(0, 0, 0))
        XCTAssertEqual(labLoaded.grayColor(255), SIMD3(255, 255, 255))
    }

    func testRGBMABAllFourTopologiesMatchReference() throws {
        let p3Matrix: [Double] = [
            0.515121, 0.291977, 0.157104,
            0.241196, 0.692245, 0.066574,
            -0.001053, 0.041885, 0.784073,
            0.0, 0.0, 0.0,
        ].enumerated().map { $0.offset < 9 ? $0.element * 32768 / 65535 : $0.element }
        let srgbCurve = paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        let mmbProfile = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", mab(channels: 3, mCurves: [srgbCurve, srgbCurve, srgbCurve], matrix: p3Matrix, bCurves: [identityCurve(), identityCurve(), identityCurve()]))])
        let mmb = try XCTUnwrap(TIFFProfile(ArraySlice(mmbProfile), levels: 256))
        for r in stride(from: 0, through: 255, by: 51) {
            for g in stride(from: 0, through: 255, by: 51) {
                for b in stride(from: 0, through: 255, by: 51) {
                    let got = mmb.color(r, g, b)
                    let want = TIFFProfile.displayP3.color(r, g, b)
                    XCTAssertLessThanOrEqual(max(abs(Int(got.x) - Int(want.x)), abs(Int(got.y) - Int(want.y)), abs(Int(got.z) - Int(want.z))), 1)
                }
            }
        }

        let bOnlyProfile = icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", mab(channels: 3, bCurves: [gammaCurve(2.0), identityCurve(), paraCurve(0, [0.5])]))])
        let bOnly = try XCTUnwrap(TIFFProfile(ArraySlice(bOnlyProfile), levels: 256))
        let mid = bOnly.color(128, 128, 128)
        let midExpected = bgraFromLabV4(pow(128.0 / 255, 2.0) * 65535, 128.0 / 255 * 65535, pow(128.0 / 255, 0.5) * 65535)
        XCTAssertLessThanOrEqual(max(abs(Int(mid.x) - Int(midExpected[2])), abs(Int(mid.y) - Int(midExpected[1])), abs(Int(mid.z) - Int(midExpected[0]))), 1)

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
            let raw = (0 ..< 3).map { p0[$0] + (p1[$0] - p0[$0]) * legs[0].0 + (p2[$0] - p1[$0]) * legs[1].0 + (p3[$0] - p2[$0]) * legs[2].0 }
            let m0 = min(1, max(0, fullMatrix[0] * raw[0] + fullMatrix[1] * raw[1] + fullMatrix[2] * raw[2] + fullMatrix[9])) * 65535
            let m1 = min(1, max(0, fullMatrix[3] * raw[0] + fullMatrix[4] * raw[1] + fullMatrix[5] * raw[2] + fullMatrix[10])) * 65535
            let m2 = min(1, max(0, fullMatrix[6] * raw[0] + fullMatrix[7] * raw[1] + fullMatrix[8] * raw[2] + fullMatrix[11])) * 65535
            return bgraFromLabV4(m0, m1, m2)
        }
        let aOnlyTag = mab(channels: 3, precision: 2, dims: dims, aCurves: [identityCurve(), identityCurve(), identityCurve()], bCurves: [identityCurve(), identityCurve(), identityCurve()], clut: clutValue)
        let fullTag = mab(channels: 3, precision: 2, dims: dims, aCurves: [identityCurve(), identityCurve(), identityCurve()], mCurves: [identityCurve(), identityCurve(), identityCurve()], matrix: fullMatrix, bCurves: [identityCurve(), identityCurve(), identityCurve()], clut: clutValue)
        let fullProfile = icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", fullTag)])
        let loadedFull = try XCTUnwrap(TIFFProfile(ArraySlice(fullProfile), levels: 256))
        for rgb in sampleRGB {
            let got = loadedFull.color(rgb.0, rgb.1, rgb.2)
            let want = evalFull(rgb)
            XCTAssertLessThanOrEqual(max(abs(Int(got.x) - Int(want[2])), abs(Int(got.y) - Int(want[1])), abs(Int(got.z) - Int(want[0]))), 1)
        }
        let aOnlyProfile = icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", aOnlyTag)])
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
        let a2b1Profile = icc(version: 4, space: "RGB ", pcs: "Lab ", intent: 1, tags: [("A2B0", mft2), ("A2B1", mab(channels: 3, bCurves: [identityCurve(), identityCurve(), identityCurve()]))])
        let selected = try XCTUnwrap(TIFFProfile(ArraySlice(a2b1Profile), levels: 256))
        let p = selected.color(255, 128, 128)
        XCTAssertGreaterThan(p.x, 200)
        let mft1Profile = icc(version: 2, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", mft1)])
        let loaded1 = try XCTUnwrap(TIFFProfile(ArraySlice(mft1Profile), levels: 256))
        XCTAssertEqual(loaded1.channels, 3)
        XCTAssertEqual(loaded1.color(0, 0, 0), SIMD3(0, 0, 0))

        let srgbCurve = paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        let srgbMatrix: [Double] = [
            0.43607, 0.38506, 0.14307,
            0.22250, 0.71687, 0.06062,
            0.01393, 0.09710, 0.71417,
            0, 0, 0,
        ].enumerated().map { $0.offset < 9 ? $0.element * 32768 / 65535 : $0.element }
        let srgbMAB = mab(channels: 3, mCurves: [srgbCurve, srgbCurve, srgbCurve], matrix: srgbMatrix, bCurves: [identityCurve(), identityCurve(), identityCurve()])
        let srgbV4 = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", srgbMAB)])
        XCTAssertNil(TIFFProfile(ArraySlice(srgbV4), levels: 256, keepsStandard: false))
        XCTAssertNotNil(TIFFProfile(ArraySlice(srgbV4), levels: 256, keepsStandard: true))

        let trcTags: [(String, [UInt8])] = [
            ("rXYZ", xyzTag(0.515121, 0.241196, -0.001053)),
            ("gXYZ", xyzTag(0.291977, 0.692245, 0.041885)),
            ("bXYZ", xyzTag(0.157104, 0.066574, 0.784073)),
            ("rTRC", srgbCurve), ("gTRC", srgbCurve), ("bTRC", srgbCurve),
        ]
        let mpet = Array("mpet".utf8) + [UInt8](repeating: 0, count: 32)
        let withMPET = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", mpet)] + trcTags)
        XCTAssertNotNil(TIFFProfile(ArraySlice(withMPET), levels: 256))
        var brokenMAB = mab(channels: 3, bCurves: [identityCurve(), identityCurve(), identityCurve()])
        brokenMAB[12 ..< 16] = [0, 0, 0, 0][...]
        let withBrokenMAB = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", brokenMAB)] + trcTags)
        XCTAssertNil(TIFFProfile(ArraySlice(withBrokenMAB), levels: 256))
    }

    func testInvalidProfilesAndFuzzAreSafelyRejected() {
        let number = PhotoshopWriter.number
        let srgbCurve = paraCurve(3, [2.4, 1 / 1.055, 0.055 / 1.055, 1 / 12.92, 0.04045])
        let grayMAB = icc(version: 4, space: "GRAY", pcs: "Lab ", tags: [("A2B0", mab(channels: 1, dims: [2], aCurves: [identityCurve()], bCurves: [identityCurve(), identityCurve(), identityCurve()], clut: { _ in [0x8000, 0x8080, 0x8080] }))])
        let rgbMAB = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", mab(channels: 3, dims: [2, 2, 2], aCurves: [identityCurve(), identityCurve(), identityCurve()], bCurves: [identityCurve(), identityCurve(), identityCurve()], clut: { _ in [0x4000, 0x4000, 0x4000] }))])
        let validTRC = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [
            ("rXYZ", xyzTag(0.515121, 0.241196, -0.001053)),
            ("gXYZ", xyzTag(0.291977, 0.692245, 0.041885)),
            ("bXYZ", xyzTag(0.157104, 0.066574, 0.784073)),
            ("rTRC", srgbCurve), ("gTRC", srgbCurve), ("bTRC", srgbCurve),
        ])
        XCTAssertNotNil(TIFFProfile(ArraySlice(grayMAB), levels: 256))
        XCTAssertNotNil(TIFFProfile(ArraySlice(rgbMAB), levels: 256))
        XCTAssertNotNil(TIFFProfile(ArraySlice(validTRC), levels: 256))

        let badGrayNoCLUT = icc(version: 4, space: "GRAY", pcs: "Lab ", tags: [("A2B0", mab(channels: 1, bCurves: [identityCurve(), identityCurve(), identityCurve()]))])
        let badXYZLength = icc(version: 4, space: "RGB ", pcs: "XYZ ", tags: [
            ("rXYZ", Array(xyzTag(0.5, 0.2, 0.0).prefix(16))),
            ("gXYZ", xyzTag(0.3, 0.7, 0.0)),
            ("bXYZ", xyzTag(0.1, 0.0, 0.8)),
            ("rTRC", srgbCurve), ("gTRC", srgbCurve), ("bTRC", srgbCurve),
        ])
        var badHeaderSize = validTRC
        badHeaderSize[0 ..< 4] = number(validTRC.count + 4, 4)[...]
        var badAligned = validTRC
        badAligned[136 ..< 140] = number(206, 4)[...]
        let badRGBSide = icc(version: 2, space: "RGB ", pcs: "XYZ ", tags: [("A2B0", {
            var t = mft(bytes: 1, channels: 3, side: 2, pcs: "XYZ ") { _ in [0, 0, 0] }
            t[10] = 66
            return t
        }())])
        let badChannelCount = icc(version: 4, space: "RGB ", pcs: "Lab ", tags: [("A2B0", mab(channels: 4, dims: [2, 2, 2, 2], aCurves: (0 ..< 4).map { _ in identityCurve() }, bCurves: (0 ..< 3).map { _ in identityCurve() }, clut: { _ in [0, 0, 0] }))])
        for broken in [badGrayNoCLUT, badXYZLength, badHeaderSize, badAligned, badRGBSide, badChannelCount] {
            XCTAssertNil(TIFFProfile(ArraySlice(broken), levels: 256))
        }
        XCTAssertNil(TIFFProfile(ArraySlice(rgbMAB), levels: 1))

        var state: UInt64 = 0x51e7_a4d1_9b32_0077
        func next(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        for seed in [grayMAB, rgbMAB, validTRC] {
            for _ in 0 ..< 200 {
                var damaged = seed
                for _ in 0 ... next(4) { damaged[next(damaged.count)] = UInt8(next(256)) }
                if let profile = TIFFProfile(ArraySlice(damaged), levels: 256) {
                    _ = profile.channels == 1 ? profile.grayColor(128) : profile.color(128, 64, 192)
                }
            }
        }
    }
}
