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
        for row in 0 ..< down {
            let lines = row * 16 ..< min(row * 16 + 16, height)
            let bytes = rows(lines)
            guard bytes.count == lines.count * width * 4 else { return nil }
            strip.read(bytes, lines: lines.count)
            for column in 0 ..< across {
                strip.write(column: column, row: row, luma: &luma, blue: &blue, red: &red)
            }
        }

        var file = Data([0xff, 0xd8])
        segment(0xe0, Array("JFIF\0".utf8) + [1, 1, 0, 0, 1, 0, 1, 0, 0], in: &file)
        segment(0xdb, [0] + tables.luminance, in: &file)
        segment(0xdb, [1] + tables.chrominance, in: &file)
        segment(0xc2, [8] + imageWord(height) + imageWord(width) + [3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1], in: &file)
        var scan = PhotoJPEGScan()
        func finish(_ header: [UInt8], tables: [(source: Int, id: UInt8)]) {
            let codes = tables.map { scan.table($0.source, id: $0.id) }
            for code in codes { segment(0xc4, code.definition, in: &file) }
            segment(0xda, header, in: &file)
            scan.write(codes, to: &file)
        }
        func lines(_ plane: PhotoJPEGPlane, component: UInt8, _ first: UInt8, _ last: UInt8, high: UInt8 = 0, low: UInt8) {
            for block in 0 ..< plane.present.count {
                if high == 0 {
                    scan.addCoefficients(of: plane, block: block, from: Int(first), through: Int(last), shift: Int(low))
                } else {
                    scan.refineCoefficients(of: plane, block: block, from: Int(first), through: Int(last), shift: Int(low))
                }
            }
            scan.flushRun()
            let table: UInt8 = component == 1 ? 0 : 1
            finish([1, component, table, first, last, high << 4 | low], tables: [(0, 0x10 | table)])
        }
        scan.addAverages(luma: luma, blue: blue, red: red)
        finish([3, 1, 0, 2, 0x10, 3, 0x10, 0, 0, 1], tables: [(0, 0), (1, 1)])
        lines(luma, component: 1, 1, 5, low: 2)
        lines(red, component: 3, 1, 63, low: 1)
        lines(blue, component: 2, 1, 63, low: 1)
        lines(luma, component: 1, 6, 63, low: 2)
        lines(luma, component: 1, 1, 63, high: 2, low: 1)
        scan.refineAverages(luma: luma, blue: blue, red: red)
        finish([3, 1, 0, 2, 0, 3, 0, 0, 0, 0x10], tables: [])
        lines(red, component: 3, 1, 63, high: 1, low: 0)
        lines(blue, component: 2, 1, 63, high: 1, low: 0)
        lines(luma, component: 1, 1, 63, high: 1, low: 0)
        file.append(contentsOf: [0xff, 0xd9])
        return file
    }

    private static func segment(_ marker: UInt8, _ payload: [UInt8], in file: inout Data) {
        file.append(contentsOf: [0xff, marker] + imageWord(payload.count + 2) + payload)
    }
}
