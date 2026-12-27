import Foundation
import Svg

public final class PDFDocument {
    public static let mostPixels = 1 << 24

    private let file: PDFFile
    private let fonts: SvgFonts, isCancelled: () -> Bool
    public var pageCount: Int { file.pageCount }

    public init?(_ data: Data, isCancelled: @escaping () -> Bool = { false }, fonts: @escaping SvgFonts) {
        guard let file = PDFFile(data, isCancelled: isCancelled) else { return nil }
        (self.file, self.fonts, self.isCancelled) = (file, fonts, isCancelled)
    }

    public func size(ofPage index: Int) -> CGSize? {
        file.pageSize(at: index)
    }

    public func pixels(ofPage index: Int, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= Self.mostPixels / height, let canvas = canvas(ofPage: index, width, height), let page = file.page(at: index) else { return nil }
        if page.dictionary["Group"] == nil { canvas.erase(255) }
        PDFPainter(file, canvas, matrix(page, Double(width), Double(height)), fonts: fonts).draw(page)
        canvas.flatten()
        return file.budget.isStopped ? nil : canvas.pixels
    }

    private func canvas(ofPage index: Int, _ width: Int, _ height: Int) -> PDFCanvas? {
        guard index >= 0, index < file.pageCount else { return nil }
        file.budget = PDFBudget(PDFBudget.page, isCancelled: isCancelled)
        return PDFCanvas(width: width, height: height, file.budget)
    }

    public func text(ofPage index: Int) -> String? {
        guard let size = size(ofPage: index), let canvas = canvas(ofPage: index, 1, 1), let page = file.page(at: index) else { return nil }
        let painter = PDFPainter(file, canvas, matrix(page, Double(size.width), Double(size.height)), isTextOnly: true, fonts: fonts)
        painter.draw(page)
        return file.budget.isStopped ? nil : painter.string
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
