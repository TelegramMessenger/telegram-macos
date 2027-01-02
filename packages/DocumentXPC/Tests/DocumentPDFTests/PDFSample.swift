import DocumentPDF
import Foundation
import Svg
import XCTest

enum PDFSample {
    private static let blocks: Data = {
        func words(_ values: [Int]) -> [UInt8] { values.flatMap { [UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] } }
        func zeros(_ count: Int) -> [Int] { [Int](repeating: 0, count: count) }
        let first = 0x21, last = 0x4FF, letters = [Int](repeating: 1, count: last - first + 1)
        let codes = [4, 32 + letters.count * 2, 0, 4, 0, 0, 0, last, 0xFFFF, 0, first, 0xFFFF, 0, 1, 4, 0] + letters
        let block = words([1, 0, 0, 1000, 1000, 3, 0]) + [1, 1, 1, 1] + words([0, 1000, 0, -1000, 0, 0, 1000, 0])
        let tables: [(String, [UInt8])] = [
            ("cmap", words([0, 1, 3, 1, 0, 12] + codes)), ("glyf", block), ("head", words(zeros(9) + [1000] + zeros(17))),
            ("hhea", words(zeros(17) + [1])), ("hmtx", words([1000, 0, 0])), ("loca", words([0, 0, block.count / 2])), ("maxp", words([1, 0, 2])),
        ]
        var head = words([1, 0, tables.count, 0, 0, 0]), body: [UInt8] = []
        for (name, table) in tables {
            let place = 12 + tables.count * 16 + body.count
            head += Array(name.utf8) + words([0, 0, place >> 16, place, 0, table.count])
            body += table
        }
        return Data(head + body)
    }()

    static let white: [UInt8] = [255, 255, 255, 255], red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255], black: [UInt8] = [0, 0, 0, 255]

    static func file(_ content: String, resources: String = "", page: String = "", _ objects: [(String, [UInt8]?)] = [], width: Int = 40, height: Int = 20, trailer: String = "") -> Data {
        var data = Data("%PDF-1.7\n".utf8), places: [Int] = []
        func add(_ text: String, _ stream: [UInt8]? = nil) {
            places.append(data.count)
            data += Data("\(places.count) 0 obj\n\(stream.map { text.dropLast(2) + "/Length \($0.count)>>" } ?? text)\n".utf8)
            if let stream { data += Data("stream\n".utf8) + Data(stream) + Data("\nendstream\n".utf8) }
            data += Data("endobj\n".utf8)
        }
        add("<</Type/Catalog/Pages 2 0 R>>")
        add("<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 \(width) \(height)]>>")
        add("<</Type/Page/Parent 2 0 R/Contents 4 0 R/Resources<<\(resources)>>\(page)>>")
        add("<<>>", Array(content.utf8))
        for (text, stream) in objects { add(text, stream) }
        let start = data.count
        data += Data("xref\n0 \(places.count + 1)\n0000000000 65535 f \n".utf8)
        for place in places { data += Data((String(repeating: "0", count: 10 - String(place).count) + "\(place) 00000 n \n").utf8) }
        return data + Data("trailer\n<</Size \(places.count + 1)/Root 1 0 R\(trailer)>>\nstartxref\n\(start)\n%%EOF\n".utf8)
    }

    static func bytes(_ hex: String) -> [UInt8] { stride(from: 0, to: hex.count, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) } }

    static func open(_ data: Data, isCancelled: @escaping () -> Bool = { false }) -> PDFDocument? { PDFDocument(data, isCancelled: isCancelled, fonts: PDFFonts { _ in [blocks] }) }

    static func check(_ data: Data, _ points: [(Int, Int, [UInt8])], tolerance: Int = 3, line: UInt = #line) throws {
        let document = try XCTUnwrap(open(data), line: line), size = try XCTUnwrap(document.size(ofPage: 0), line: line), width = Int(size.width)
        let pixels = try XCTUnwrap(document.pixels(ofPage: 0, width: width, height: Int(size.height)), line: line)
        XCTAssertEqual(pixels.count, width * Int(size.height) * 4, line: line)
        for (x, y, expected) in points {
            let color = Array(pixels[(y * width + x) * 4 ..< (y * width + x) * 4 + 4])
            XCTAssertTrue(zip(color, expected).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }, "\(x), \(y): \(color), not \(expected)", line: line)
        }
    }
}

extension PDFDocument {
    func pixels(ofPage index: Int, width: Int, height: Int) -> [UInt8]? {
        guard let data = bgraPixels(ofPage: index, width: width, height: height) else { return nil }
        var pixels = [UInt8](data)
        for start in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(start, start + 2) }
        return pixels
    }
}
