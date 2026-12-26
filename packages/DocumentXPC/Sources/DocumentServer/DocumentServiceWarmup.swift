import Foundation
import DocumentImportCore
import DocumentXPC
import MacPixels
import PlatformRasterMac
import PlatformServices

final class DocumentServiceWarmup {
    private var pdfReady = false
    private var visionReady = false
    private var textReady = false
    private var contactReady = false
    private var subjectReady = false
    static let pdfSample = "%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>> endobj\n2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>> endobj\n3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 64 64]/Contents 4 0 R>> endobj\n4 0 obj<</Length 18>>stream\n1 g 0 0 64 64 re f\nendstream endobj\nxref\n0 5\n0000000000 65535 f \n0000000009 00000 n \n0000000053 00000 n \n0000000103 00000 n \n0000000180 00000 n \ntrailer<</Size 5/Root 1 0 R>>\nstartxref\n244\n%%EOF"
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
        contactReady = DocumentImporter.contact(Data(Self.contactSample.utf8)) != nil
        return contactReady
    }

    func preparePDF() -> Bool {
        if pdfReady { return true }
        pdfReady = DocumentParser.renderReceivedPDFSurface(data: Data(Self.pdfSample.utf8)) != nil
        return pdfReady
    }

    @available(macOS 14.0, *)
    func prepareSubject(register: (([() -> Void]) -> Void)? = nil) -> Bool {
        if subjectReady { return true }
        let side = 128
        let image = MacRaster.image(width: side, height: side, space: CGColorSpaceCreateDeviceRGB(), .bgra) { context in
            context.setFillColor(gray: 0.92, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.setFillColor(red: 0.85, green: 0.2, blue: 0.15, alpha: 1)
            context.fillEllipse(in: CGRect(x: 32, y: 24, width: 64, height: 80))
        }.map { PlatformImage($0) }
        guard let image, DocumentSubjectLifting.lift(image: image, point: nil, register: register) != nil else { return false }
        subjectReady = true
        return true
    }

    @available(macOS 10.15, *)
    func prepareRecognition(runtime: DocumentRecognitionRuntime) -> Bool {
        if visionReady { return true }
        let image = MacRaster.image(width: 320, height: 120, space: CGColorSpaceCreateDeviceRGB()) { context in
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 120))
            MacRaster.draw("Document service 0123456789", font: "Helvetica", size: 20, at: CGPoint(x: 12, y: 50), in: context)
        }.map { PlatformImage($0) }
        guard let image else { return false }
        visionReady = DocumentParser.recognize(image: image, mode: .textAndQR, runtime: runtime) != nil
        return visionReady
    }
}
