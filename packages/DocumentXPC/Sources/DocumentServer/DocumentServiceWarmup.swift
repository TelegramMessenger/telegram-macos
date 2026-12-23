import Foundation
import Vision
import DocumentXPC

final class DocumentServiceWarmup {
    private var pdfReady = false, visionReady = false, textReady = false, contactReady = false, subjectReady = false
    static let contactSample = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Sample;Document;;;\r\nFN:Document Sample\r\nTEL;TYPE=CELL:+1 202 555 0100\r\nEMAIL:sample@example.org\r\nEND:VCARD\r\n"
    private static let pdfSample = Data("%PDF-1.4\n1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n2 0 obj\n<< /Type /Pages /Kids [3 0 R] /Count 1 >>\nendobj\n3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 64 64] /Contents 4 0 R >>\nendobj\n4 0 obj\n<< /Length 19 >>\nstream\n1 g 0 0 64 64 re f\nendstream\nendobj\nxref\n0 5\n0000000000 65535 f \n0000000009 00000 n \n0000000058 00000 n \n0000000115 00000 n \n0000000200 00000 n \ntrailer\n<< /Size 5 /Root 1 0 R >>\nstartxref\n268\n%%EOF\n".utf8)
    private static let glyphs: [Character: UInt64] = [
        "D": 0x7A318C63E, "O": 0x3A318C62E, "C": 0x3A308422E, "U": 0x46318C62E, "M": 0x4775AC631, "E": 0x7E10F421F,
        "N": 0x47359C631, "T": 0x7C8421084, "0": 0x3A33AE62E, "1": 0x11842108E, "2": 0x3A213221F, "3": 0x3A213062E,
        "4": 0x08CA97C42, "5": 0x7E1E0862E, "6": 0x3A1E8C62E, "7": 0x7C2222108, "8": 0x3A317462E, "9": 0x3A317862E
    ]

    func prepareText() -> Bool {
        if textReady { return true }
        let rtf = Data("{\\rtf1\\ansi {\\b warm} {\\field{\\*\\fldinst HYPERLINK \"https://example.org\"}{\\fldrslt link}}}".utf8)
        guard DocumentParser.importText(data: rtf, format: .rtf) != nil else { return false }
        if #available(macOS 12.0, *), DocumentParser.importPreparedMarkdown(data: Data("# warm\n\n**bold** *italic* [link](https://example.org)\n\n> quote\n".utf8)) == nil { return false }
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\" fill=\"red\"/></svg>".utf8)
        guard DocumentParser.renderFavicon(DocumentFaviconInput(data: svg, size: CGSize(width: 16, height: 16), scale: 2, allowSVG: true)) != nil else { return false }
        textReady = true; return true
    }

    func prepareContact() -> Bool {
        if !contactReady { contactReady = DocumentNativeParser.parseContact(Data(Self.contactSample.utf8)) != nil }
        return contactReady
    }

    func preparePDF() -> Bool {
        if !pdfReady { pdfReady = DocumentParser.renderReceivedPDFSurface(data: Self.pdfSample) != nil }
        return pdfReady
    }

    @available(macOS 14.0, *)
    func prepareSubject(register: (([() -> Void]) -> Void)? = nil) -> Bool {
        if subjectReady { return true }
        let side = 128
        var pixels = [UInt8](repeating: 255, count: side * side * 4)
        for y in 0 ..< side { for x in 0 ..< side {
            let dx = x - 64, dy = y - 64, inside = dx * dx * 25 + dy * dy * 16 <= 25600, o = (y * side + x) * 4
            pixels[o] = inside ? 51 : 235; pixels[o + 1] = inside ? 51 : 235; pixels[o + 2] = inside ? 204 : 235
        } }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let image = Self.makeImage(pixels: pixels, width: side, height: side, bitmapInfo: info),
              DocumentSubjectLifting.lift(image: image, point: nil, register: register) != nil else { return false }
        subjectReady = true; return true
    }

    @available(macOS 10.15, *)
    func prepareRecognition(runtime: DocumentRecognitionRuntime) -> Bool {
        if visionReady { return true }
        let width = 320, height = 120, scale = 3
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for (lineIndex, line) in ["DOCUMENT", "0123456789"].enumerated() { for (charIndex, char) in line.enumerated() {
            guard let bits = Self.glyphs[char] else { continue }
            for row in 0 ..< 7 { for col in 0 ..< 5 where (bits >> ((6 - row) * 5 + (4 - col))) & 1 != 0 {
                for sy in 0 ..< scale { for sx in 0 ..< scale {
                    let o = ((26 + lineIndex * 42 + row * scale + sy) * width + 24 + charIndex * 18 + col * scale + sx) * 4
                    pixels[o] = 0; pixels[o + 1] = 0; pixels[o + 2] = 0
                } }
            } }
        } }
        guard let image = Self.makeImage(pixels: pixels, width: width, height: height, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)) else { return false }
        visionReady = DocumentParser.recognize(image: image, mode: .textAndQR, runtime: runtime) != nil; return visionReady
    }

    private static func makeImage(pixels: [UInt8], width: Int, height: Int, bitmapInfo: CGBitmapInfo) -> CGImage? {
        CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmapInfo, provider: $0, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }
}
