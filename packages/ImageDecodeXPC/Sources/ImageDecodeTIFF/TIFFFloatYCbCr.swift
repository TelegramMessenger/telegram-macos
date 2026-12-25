import Foundation

enum TIFFFloat {
    static func halfToFloat(_ bits: UInt16) -> Float {
        let sign = UInt32(bits & 0x8000) << 16, exp = Int((bits >> 10) & 0x1f), mant = UInt32(bits & 0x3ff)
        if exp == 0 {
            if mant == 0 { return Float(bitPattern: sign) }
            var m = mant, e: UInt32 = 113
            while m & 0x400 == 0 { (m, e) = (m << 1, e - 1) }
            return Float(bitPattern: sign | (e << 23) | ((m & 0x3ff) << 13))
        }
        if exp == 31 { return Float(bitPattern: sign | 0x7f80_0000 | (mant << 13)) }
        return Float(bitPattern: sign | (UInt32(exp + 112) << 23) | (mant << 13))
    }

    @inline(__always)
    static func uint16(_ value: Float) -> UInt16 {
        guard value.isFinite else { return value > 0 ? 65535 : 0 }
        return UInt16((Double(min(1, max(0, value))) * 65535).rounded())
    }

    @inline(__always)
    static func uint16(_ word: UInt32) -> UInt16 {
        UInt16((UInt64(word) * 65535 + 0x7fff_ffff) / 0xffff_ffff)
    }

    @inline(__always)
    static func readUInt32(_ bytes: [UInt8], at offset: Int, isLittleEndian: Bool) -> UInt32 {
        isLittleEndian
            ? UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
            : UInt32(bytes[offset]) << 24 | UInt32(bytes[offset + 1]) << 16 | UInt32(bytes[offset + 2]) << 8 | UInt32(bytes[offset + 3])
    }
}

struct TIFFYCbCr {
    let subX: Int
    let subY: Int
    private let yTable: [Float]
    private let yToG: [Float]
    private let crToR: [Float]
    private let cbToB: [Float]
    private let crToG: [Float]
    private let cbToG: [Float]

    init?(directory: TIFFDirectory, file: TIFFBytes) {
        let sub = directory.fields[.ycbcrSubSampling] == nil ? [2, 2] : directory.values(.ycbcrSubSampling, atMost: 2, in: file) ?? []
        guard sub.count == 2, [1, 2, 4].contains(sub[0]), [1, 2, 4].contains(sub[1]), sub[1] <= sub[0] else { return nil }
        let luma = directory.fields[.ycbcrCoefficients] == nil ? [0.299, 0.587, 0.114] : directory.ratios(.ycbcrCoefficients, count: 3, in: file) ?? []
        guard luma.count == 3, luma.allSatisfy(\.isFinite), luma[0] > 0, luma[0] < 1, luma[2] > 0, luma[2] < 1, luma[1] > 1e-6 else { return nil }
        let rbw = directory.fields[.referenceBlackWhite] == nil ? [0, 255, 128, 255, 128, 255] : directory.ratios(.referenceBlackWhite, count: 6, in: file) ?? []
        guard rbw.count == 6, rbw.allSatisfy(\.isFinite), rbw[1] > rbw[0], rbw[3] > rbw[2], rbw[5] > rbw[4] else { return nil }
        (subX, subY) = (sub[0], sub[1])
        let yScale = 255.0 / (rbw[1] - rbw[0]), cbScale = 127.0 / (rbw[3] - rbw[2]), crScale = 127.0 / (rbw[5] - rbw[4])
        let rCoeff = 2.0 - 2.0 * luma[0], bCoeff = 2.0 - 2.0 * luma[2]
        let yGCoeff = (1.0 - luma[0] - luma[2]) / luma[1], crGCoeff = -luma[0] * rCoeff / luma[1], cbGCoeff = -luma[2] * bCoeff / luma[1]
        yTable = (0 ..< 256).map { Float((Double($0) - rbw[0]) * yScale) }
        yToG = (0 ..< 256).map { Float((Double($0) - rbw[0]) * yScale * yGCoeff) }
        crToR = (0 ..< 256).map { Float((Double($0) - rbw[4]) * crScale * rCoeff) }
        cbToB = (0 ..< 256).map { Float((Double($0) - rbw[2]) * cbScale * bCoeff) }
        crToG = (0 ..< 256).map { Float((Double($0) - rbw[4]) * crScale * crGCoeff) }
        cbToG = (0 ..< 256).map { Float((Double($0) - rbw[2]) * cbScale * cbGCoeff) }
    }

    private var blockBytes: Int { subX * subY + 2 }
    private func blocksWide(_ width: Int) -> Int { (width + subX - 1) / subX }
    private func blocksHigh(_ height: Int) -> Int { (height + subY - 1) / subY }

    func cellBytes(cellWidth: Int, cellRows: Int, plane: Int, isPlanar: Bool) -> Int {
        isPlanar ? (plane == 0 ? cellWidth * cellRows : blocksWide(cellWidth) * blocksHigh(cellRows)) : blocksHigh(cellRows) * blocksWide(cellWidth) * blockBytes
    }

    func totalCellBytes(cellWidth: Int, cellRows: Int, isPlanar: Bool) -> Int {
        isPlanar ? cellWidth * cellRows + 2 * blocksWide(cellWidth) * blocksHigh(cellRows) : cellBytes(cellWidth: cellWidth, cellRows: cellRows, plane: 0, isPlanar: false)
    }

    @inline(__always)
    private static func byte(_ value: Float) -> UInt8 {
        guard value.isFinite else { return value > 0 ? 255 : 0 }
        return UInt8(min(255, max(0, value)).rounded())
    }

    @inline(__always)
    private func put(_ y: UInt8, _ cb: UInt8, _ cr: UInt8, into output: inout [UInt8], at out: Int) {
        let yi = Int(y), cbi = Int(cb), cri = Int(cr)
        output[out] = Self.byte(yTable[yi] + crToR[cri])
        output[out + 1] = Self.byte(yToG[yi] + crToG[cri] + cbToG[cbi])
        output[out + 2] = Self.byte(yTable[yi] + cbToB[cbi])
    }

    func expand(_ planes: [(bytes: [UInt8], range: Range<Int>)], cellWidth: Int, cellRows: Int, isPlanar: Bool, isPredicted: Bool) -> [UInt8] {
        guard planes.contains(where: { !$0.range.isEmpty }) else { return [] }
        var output = [UInt8](repeating: 0, count: cellWidth * cellRows * 3)
        if isPlanar {
            let chromaWidth = blocksWide(cellWidth)
            var yLine = [UInt8](repeating: 0, count: cellWidth), cbLine = [UInt8](repeating: 128, count: chromaWidth), crLine = [UInt8](repeating: 128, count: chromaWidth), lastChroma = -1
            func loadRow(_ plane: Int, _ row: Int, _ line: inout [UInt8], _ fill: UInt8) {
                let (bytes, range) = planes[plane], width = line.count, from = min(range.upperBound, range.lowerBound + row * width), length = min(width, range.upperBound - from)
                if length > 0 { line.replaceSubrange(0 ..< length, with: bytes[from ..< from + length]) }
                if isPredicted { TIFFPicture.undoBytes(&line, count: length, step: 1) }
                for index in length ..< width { line[index] = fill }
            }
            for y in 0 ..< cellRows {
                loadRow(0, y, &yLine, 0)
                let cy = y / subY
                if cy != lastChroma {
                    loadRow(1, cy, &cbLine, 128)
                    loadRow(2, cy, &crLine, 128)
                    lastChroma = cy
                }
                let outBase = y * cellWidth * 3
                for x in 0 ..< cellWidth { put(yLine[x], cbLine[x / subX], crLine[x / subX], into: &output, at: outBase + x * 3) }
            }
            return output
        }
        let (bytes, range) = planes[0], rowStride = blocksWide(cellWidth) * blockBytes
        if isPredicted {
            var line = [UInt8](repeating: 0, count: cellWidth * 3)
            for y in 0 ..< cellRows {
                let from = min(range.upperBound, range.lowerBound + y * rowStride), length = min(line.count, range.upperBound - from)
                if length == 0 { break }
                line.replaceSubrange(0 ..< length, with: bytes[from ..< from + length])
                TIFFPicture.undoBytes(&line, count: length, step: 3)
                let outBase = y * cellWidth * 3
                for x in 0 ..< cellWidth {
                    let i = x * 3
                    put(i < length ? line[i] : 0, i + 1 < length ? line[i + 1] : 128, i + 2 < length ? line[i + 2] : 128, into: &output, at: outBase + i)
                }
            }
            return output
        }
        let cbOffset = subX * subY, crOffset = cbOffset + 1, bSize = blockBytes
        for y in 0 ..< cellRows {
            let blockRowBase = range.lowerBound + (y / subY) * rowStride
            if blockRowBase >= range.upperBound { break }
            let lumaOffset = (y % subY) * subX, outBase = y * cellWidth * 3
            for x in 0 ..< cellWidth {
                let blockStart = blockRowBase + (x / subX) * bSize, yPos = blockStart + lumaOffset + (x % subX), cbPos = blockStart + cbOffset, crPos = blockStart + crOffset
                put(yPos < range.upperBound ? bytes[yPos] : 0, cbPos < range.upperBound ? bytes[cbPos] : 128, crPos < range.upperBound ? bytes[crPos] : 128, into: &output, at: outBase + x * 3)
            }
        }
        return output
    }
}
