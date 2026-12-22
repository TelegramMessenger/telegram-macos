import CoreGraphics
import Foundation
import BoundedMemory
import DocumentRecords

public enum DocumentPixelBytes {
    static func appendRows(of image: CGImage, rowBytes row: Int, to data: inout Data) -> Bool {
        let stride = image.bytesPerRow, height = image.height
        guard row > 0, height > 0, stride >= row, let source = image.dataProvider?.data, stride <= CFDataGetLength(source) / height,
              let rows = HeapBytes.rows(of: source, sourceRow: stride, rowBytes: row, rows: height, prefix: data) else { return false }
        data = rows
        return true
    }

    public static func render(prefix: Data, width: Int, height: Int, space: CGColorSpace, bitmapInfo: UInt32, draw: (CGContext) -> Bool) -> Data? {
        guard width > 0, height > 0, width <= 8192, height <= 8192 else { return nil }
        let row = width * 4, count = row * height
        guard count <= DocumentLimits.maximumPixelBytes, prefix.count <= DocumentNaturalWire.maximumReplyBytes - count else { return nil }
        return HeapBytes.render(prefix: prefix, width: width, height: height, bytesPerRow: row, space: space, bitmapInfo: bitmapInfo, limit: DocumentNaturalWire.maximumReplyBytes) { context in
            context.bytesPerRow == row && context.height == height && draw(context)
        }
    }
}
