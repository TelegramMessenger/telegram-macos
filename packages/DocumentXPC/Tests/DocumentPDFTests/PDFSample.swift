import DocumentPDF
import Foundation
import Svg
import XCTest

enum PDFSample {
    private struct Blocks: SvgFont {
        let isItalic = false, ascent: Float = 1, descent: Float = 0, xHeight: Float = 0.5
        func glyph(for scalar: Unicode.Scalar) -> Int? { scalar == " " ? nil : Int(scalar.value) }
        func advance(of _: Int) -> Float { 1 }
        func kerning(_: Int, _: Int) -> Float { 0 }
        func outline(of _: Int) -> [[SIMD2<Float>]] { [[SIMD2(0, 0), SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(1, 1), SIMD2(1, 1), SIMD2(0, 1), SIMD2(0, 1)]] }
    }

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

    static func open(_ data: Data, isCancelled: @escaping () -> Bool = { false }) -> PDFDocument? { PDFDocument(data, isCancelled: isCancelled) { _ in [Blocks()] } }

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
