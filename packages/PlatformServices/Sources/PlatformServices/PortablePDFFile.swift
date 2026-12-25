import Foundation

struct PortablePDFFile {
    private var bytes = Array("%PDF-1.7\n%".utf8) + [0xE2, 0xE3, 0xCF, 0xD3, 0x0A]
    private var places: [Int: Int] = [:]

    mutating func object(_ number: Int, _ body: String) {
        places[number] = bytes.count
        bytes += Array("\(number) 0 obj\n\(body)\nendobj\n".utf8)
    }

    mutating func stream(_ number: Int, _ entries: String, compressed: [UInt8]) {
        places[number] = bytes.count
        bytes += Array("\(number) 0 obj\n<< /Length \(compressed.count) /Filter /FlateDecode\(entries) >>\nstream\n".utf8)
        bytes += compressed
        bytes += Array("\nendstream\nendobj\n".utf8)
    }

    mutating func finish(root: Int) -> Data {
        let table = bytes.count, count = places.count + 1
        var lines = "xref\n0 \(count)\n0000000000 65535 f \n"
        for number in 1 ..< count {
            let place = String(places[number] ?? 0)
            lines += String(repeating: "0", count: max(10 - place.count, 0)) + place + " 00000 n \n"
        }
        lines += "trailer\n<< /Size \(count) /Root \(root) 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        bytes += Array(lines.utf8)
        return Data(bytes)
    }

    static func deflated(_ bytes: [UInt8], stores: Bool) -> [UInt8] {
        var deflate = PlatformDeflate(stores: stores)
        deflate.write(bytes)
        deflate.finish()
        return deflate.takeOutput()
    }

    static func number(_ value: CGFloat) -> String {
        guard value.isFinite else { return "0" }
        let hundredths = Int((min(max(value, -1_000_000), 1_000_000) * 100).rounded())
        let whole = abs(hundredths) / 100, part = abs(hundredths) % 100
        let sign = hundredths < 0 ? "-" : ""
        guard part != 0 else { return sign + String(whole) }
        return sign + String(whole) + (part < 10 ? ".0" : ".") + String(part)
    }

    static func hex(_ value: UInt16) -> String {
        let digits = String(value, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(4 - digits.count, 0)) + digits
    }
}
