import Foundation
import Svg

public final class PDFDocument {
    public static let mostPixels = 1 << 24

    private let file: PDFFile
    private let fonts: SvgFonts
    public var pageCount: Int { file.pages.count }

    public init?(_ data: Data, fonts: @escaping SvgFonts) {
        guard let file = PDFFile(data) else { return nil }
        (self.file, self.fonts) = (file, fonts)
    }

    public func size(ofPage index: Int) -> CGSize? {
        guard file.pages.indices.contains(index) else { return nil }
        let page = file.pages[index], isTurned = page.turns % 2 == 1
        return CGSize(width: (isTurned ? page.box.height : page.box.width) * page.unit, height: (isTurned ? page.box.width : page.box.height) * page.unit)
    }

    public func pixels(ofPage index: Int, width: Int, height: Int) -> [UInt8]? {
        guard file.pages.indices.contains(index), width > 0, height > 0, width <= Self.mostPixels / height else { return nil }
        let canvas = PDFCanvas(width: width, height: height)
        if file.pages[index].dictionary["Group"] == nil { canvas.erase(255) }
        PDFPainter(file, canvas, matrix(file.pages[index], Double(width), Double(height)), fonts: fonts).draw(file.pages[index])
        canvas.flatten()
        return canvas.pixels
    }

    public func text(ofPage index: Int) -> String? {
        guard file.pages.indices.contains(index), let size = size(ofPage: index) else { return nil }
        let painter = PDFPainter(file, PDFCanvas(width: 1, height: 1), matrix(file.pages[index], Double(size.width), Double(size.height)), isTextOnly: true, fonts: fonts)
        painter.draw(file.pages[index])
        return painter.string
    }

    private func matrix(_ page: PDFFile.Page, _ width: Double, _ height: Double) -> PDFMatrix {
        let box = page.box, turned: PDFMatrix, size: PDFPoint
        switch page.turns {
        case 1: (turned, size) = (PDFMatrix(0, 1, 1, 0, -box.bottom, -box.left), PDFPoint(box.height, box.width))
        case 2: (turned, size) = (PDFMatrix(-1, 0, 0, 1, box.right, -box.bottom), PDFPoint(box.width, box.height))
        case 3: (turned, size) = (PDFMatrix(0, -1, -1, 0, box.top, box.right), PDFPoint(box.height, box.width))
        default: (turned, size) = (PDFMatrix(1, 0, 0, -1, -box.left, box.top), PDFPoint(box.width, box.height))
        }
        return turned * PDFMatrix(width / size.x, 0, 0, height / size.y)
    }
}
