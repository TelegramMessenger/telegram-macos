import Foundation

enum ProfileWriter {
    static func fixed(_ value: Double) -> [UInt8] {
        PhotoshopWriter.number(Int(Int32((value * 65536).rounded())), 4)
    }

    static func identityCurve() -> [UInt8] {
        Array("curv".utf8) + [0, 0, 0, 0, 0, 0, 0, 0]
    }

    static func gammaCurve(_ gamma: Double) -> [UInt8] {
        Array("curv".utf8) + [0, 0, 0, 0, 0, 0, 0, 1] + PhotoshopWriter.number(Int((gamma * 256).rounded()), 2) + [0, 0]
    }

    static func tableCurve(_ points: [Int]) -> [UInt8] {
        let number = PhotoshopWriter.number
        var data: [UInt8] = Array("curv".utf8) + [0, 0, 0, 0]
        data += number(points.count, 4) + points.flatMap { number($0, 2) }
        if data.count % 4 != 0 { data += [0, 0] }
        return data
    }

    static func paraCurve(_ form: Int, _ params: [Double]) -> [UInt8] {
        Array("para".utf8) + [0, 0, 0, 0] + PhotoshopWriter.number(form, 2) + [0, 0] + params.flatMap(fixed)
    }

    static func icc(version: UInt8, space: String, pcs: String, intent: Int = 0, tags: [(String, [UInt8])]) -> [UInt8] {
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

    static func mab(channels: Int, precision: Int = 2, dims: [Int]? = nil, aCurves: [[UInt8]]? = nil, mCurves: [[UInt8]]? = nil, matrix: [Double]? = nil, bCurves: [[UInt8]], clut: (([Int]) -> [Int])? = nil) -> [UInt8] {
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

    static func srgbFromD50(_ x: Double, _ y: Double, _ z: Double) -> [UInt8] {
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

    static func rgbFromLab(_ l: Double, _ a: Double, _ b: Double) -> [UInt8] {
        let fy = (l + 16) / 116
        let fx = fy + a / 500
        let fz = fy - b / 200
        func inv(_ v: Double) -> Double { v > 6.0 / 29 ? v * v * v : (v - 4.0 / 29) * 108 / 841 }
        return srgbFromD50(0.9642 * inv(fx), inv(fy), 0.8249 * inv(fz))
    }

    static func bgraFromLabV4(_ lRaw: Double, _ aRaw: Double, _ bRaw: Double) -> [UInt8] {
        let rgb = rgbFromLab(lRaw * 100 / 65535, aRaw / 257 - 128, bRaw / 257 - 128)
        return [rgb[2], rgb[1], rgb[0], 255]
    }
}
