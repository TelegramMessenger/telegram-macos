#if canImport(CoreGraphics)
import Foundation
import BoundedMemory
import DocumentRecords

public enum DocumentPixelBytes {
    static func appendRows(of image: DocumentPixelImage, rowBytes row: Int, to data: inout Data) -> Bool {
        let stride = image.bytesPerRow, height = image.height
        guard row > 0, height > 0, stride >= row, let source = image.dataProvider?.data, stride <= CFDataGetLength(source) / height,
              let rows = HeapBytes.rows(of: source, sourceRow: stride, rowBytes: row, rows: height, prefix: data) else { return false }
        data = rows
        return true
    }
}
#endif
