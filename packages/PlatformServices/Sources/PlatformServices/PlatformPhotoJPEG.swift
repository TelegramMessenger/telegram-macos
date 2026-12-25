import Foundation

public enum PlatformPhotoJPEG {
    public enum Layout {
        case bgrx
        case premultipliedRGBA
    }

    public static func fits(width: Int, height: Int) -> Bool {
        (1 ... 65_500).contains(width) && (1 ... 65_500).contains(height) && (width * 4 + 15) / 16 * 16 <= Int(Int32.max) / height
    }

    public static func encode(width: Int, height: Int, quality: Float, layout: Layout, rows: (Range<Int>) -> [UInt8]) -> Data? {
        guard fits(width: width, height: height), quality.isFinite else { return nil }
        let percent = Int(max(1, min(100, quality * 100)))
        let tables = JPEGEncodingTables(quality: Double(percent) / 100)
        let across = (width + 15) / 16, down = (height + 15) / 16
        var luma = PhotoJPEGPlane(columns: (width + 7) / 8, rows: (height + 7) / 8, table: tables.luminance)
        var blue = PhotoJPEGPlane(columns: across, rows: down, table: tables.chrominance)
        var red = PhotoJPEGPlane(columns: across, rows: down, table: tables.chrominance)
        var strip = PhotoJPEGStrip(width: width, across: across, layout: layout)
        var buffer = PhotoJPEGScan.buffer(columns: luma.columns)
        var low = PhotoJPEGScan(), high = low, second = low, third = low
        var blueFirst = low, blueSecond = low, redFirst = low, redSecond = low
        for row in 0 ..< down {
            let lines = row * 16 ..< min(row * 16 + 16, height)
            let bytes = rows(lines)
            guard bytes.count == lines.count * width * 4 else { return nil }
            strip.read(bytes, lines: lines.count)
            for part in 0 ... (lines.count - 1) / 8 {
                luma.transform(strip.luma, stride: across * 2, start: part * across * 16, lines: lines.count - part * 8, row: row * 2 + part)
                low.addCoefficients(of: luma, from: 1, through: 5, shift: 2, buffer: &buffer)
                high.addCoefficients(of: luma, from: 6, through: 63, shift: 2, buffer: &buffer)
                second.refineCoefficients(of: luma, from: 1, through: 63, shift: 1, buffer: &buffer)
                third.refineCoefficients(of: luma, from: 1, through: 63, shift: 0, buffer: &buffer)
            }
            blue.transform(strip.blue, stride: across, start: 0, lines: (lines.count + 1) / 2, row: row)
            blueFirst.addCoefficients(of: blue, from: 1, through: 63, shift: 1, buffer: &buffer)
            blueSecond.refineCoefficients(of: blue, from: 1, through: 63, shift: 0, buffer: &buffer)
            red.transform(strip.red, stride: across, start: 0, lines: (lines.count + 1) / 2, row: row)
            redFirst.addCoefficients(of: red, from: 1, through: 63, shift: 1, buffer: &buffer)
            redSecond.refineCoefficients(of: red, from: 1, through: 63, shift: 0, buffer: &buffer)
        }

        var file = Data([0xff, 0xd8])
        segment(0xe0, Array("JFIF\0".utf8) + [1, 1, 0, 0, 1, 0, 1, 0, 0], in: &file)
        segment(0xdb, [0] + tables.luminance, in: &file)
        segment(0xdb, [1] + tables.chrominance, in: &file)
        segment(0xc2, [8] + imageWord(height) + imageWord(width) + [3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1], in: &file)
        func write(_ scan: inout PhotoJPEGScan, _ header: [UInt8], tables: [(source: Int, id: UInt8)]) {
            scan.flushRun()
            let codes = tables.map { scan.table($0.source, id: $0.id) }
            for code in codes { segment(0xc4, code.definition, in: &file) }
            segment(0xda, header, in: &file)
            scan.write(codes, to: &file)
        }
        var averages = PhotoJPEGScan()
        averages.addAverages(luma: luma, blue: blue, red: red, buffer: &buffer)
        write(&averages, [3, 1, 0, 2, 0x10, 3, 0x10, 0, 0, 1], tables: [(0, 0), (1, 1)])
        write(&low, [1, 1, 0, 1, 5, 2], tables: [(0, 0x10)])
        write(&redFirst, [1, 3, 1, 1, 63, 1], tables: [(0, 0x11)])
        write(&blueFirst, [1, 2, 1, 1, 63, 1], tables: [(0, 0x11)])
        write(&high, [1, 1, 0, 6, 63, 2], tables: [(0, 0x10)])
        write(&second, [1, 1, 0, 1, 63, 0x21], tables: [(0, 0x10)])
        averages = PhotoJPEGScan()
        averages.refineAverages(luma: luma, blue: blue, red: red, buffer: &buffer)
        write(&averages, [3, 1, 0, 2, 0, 3, 0, 0, 0, 0x10], tables: [])
        write(&redSecond, [1, 3, 1, 1, 63, 0x10], tables: [(0, 0x11)])
        write(&blueSecond, [1, 2, 1, 1, 63, 0x10], tables: [(0, 0x11)])
        write(&third, [1, 1, 0, 1, 63, 0x10], tables: [(0, 0x10)])
        file.append(contentsOf: [0xff, 0xd9])
        return file
    }

    private static func segment(_ marker: UInt8, _ payload: [UInt8], in file: inout Data) {
        file.append(contentsOf: [0xff, marker] + imageWord(payload.count + 2) + payload)
    }
}
