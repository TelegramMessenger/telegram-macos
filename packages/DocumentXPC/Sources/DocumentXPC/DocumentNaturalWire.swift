import DocumentMessages
import DocumentRecords
import Foundation
import PlatformServices

public enum DocumentNaturalWire {
    public static let maximumReplyBytes = min(DocumentRasterFrame.maximumReplyBytes, DocumentLimits.maximumCarriedBytes)

    public static func decode(_ data: Data) -> DocumentPDFPage? {
        guard let frame = DocumentNaturalFrame.decode(data) else { return nil }
        let layout = PlatformPixelLayout(width: frame.width, height: frame.height, bytesPerRow: frame.width * 4, offset: frame.pixelOffset, format: .bgra8)
        return DocumentPDFPage(imageSize: frame.metadata.imageSize, raster: PlatformImage(data: data, layout: layout), pageCount: frame.metadata.pageCount)
    }
}
