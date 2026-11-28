import AppKit
import CoreText
import Vision
import DocumentXPC

final class DocumentServiceWarmup {
    private var pdfReady = false
    private var visionReady = false
    private var textReady = false
    private var contactReady = false
    private var subjectReady = false
    static let contactSample = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Sample;Document;;;\r\nFN:Document Sample\r\nTEL;TYPE=CELL:+1 202 555 0100\r\nEMAIL:sample@example.org\r\nEND:VCARD\r\n"

    func prepareText() -> Bool {
        if textReady { return true }
        let rtf = Data("{\\rtf1\\ansi {\\b warm} {\\field{\\*\\fldinst HYPERLINK \"https://example.org\"}{\\fldrslt link}}}".utf8)
        guard DocumentParser.importText(data: rtf, format: .rtf) != nil else { return false }
        if #available(macOS 12.0, *) {
            guard DocumentParser.importPreparedMarkdown(data: Data("# warm\n\n**bold** *italic* [link](https://example.org)\n\n> quote\n".utf8)) != nil else { return false }
        }
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\" fill=\"red\"/></svg>".utf8)
        guard DocumentParser.renderFavicon(DocumentFaviconInput(data: svg, size: CGSize(width: 16, height: 16), scale: 2, allowSVG: true)) != nil else { return false }
        textReady = true
        return true
    }

    func prepareContact() -> Bool {
        if contactReady { return true }
        contactReady = DocumentNativeParser.parseContact(Data(Self.contactSample.utf8)) != nil
        return contactReady
    }

    func preparePDF() -> Bool {
        if pdfReady { return true }
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 64, height: 64)
        guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return false }
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        pdfReady = DocumentParser.renderReceivedPDFPreviewParts(data: data as Data) != nil
        return pdfReady
    }

    @available(macOS 14.0, *)
    func prepareSubject(register: (([VNRequest]) -> Void)? = nil) -> Bool {
        if subjectReady { return true }
        let side = 128
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
        context.setFillColor(CGColor(gray: 0.92, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(red: 0.85, green: 0.2, blue: 0.15, alpha: 1))
        context.fillEllipse(in: CGRect(x: 32, y: 24, width: 64, height: 80))
        guard let image = context.makeImage(), DocumentSubjectLifting.lift(image: image, point: nil, register: register) != nil else { return false }
        subjectReady = true
        return true
    }

    @available(macOS 10.15, *)
    func prepareRecognition(runtime: DocumentRecognitionRuntime) -> Bool {
        if visionReady { return true }
        guard let context = CGContext(data: nil, width: 320, height: 120, bitsPerComponent: 8, bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 120))
        context.textPosition = CGPoint(x: 12, y: 50)
        let text = NSAttributedString(string: "Document service 0123456789", attributes: [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 20, nil), NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)])
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        guard let image = context.makeImage() else { return false }
        visionReady = DocumentParser.recognize(image: image, mode: .textAndQR, runtime: runtime) != nil
        return visionReady
    }
}
