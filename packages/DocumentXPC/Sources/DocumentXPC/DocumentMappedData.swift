import Foundation
import DocumentNative
import DocumentMessages
import DocumentRecords

public struct DocumentMappedData {
    public let data: NSData
    public let offset: Int
    public let count: Int

    public init?(snapshot: CFData) {
        var offset = 0
        guard let data = document_xpc_data_pages(snapshot, &offset) else { return nil }
        self.data = data as NSData
        self.offset = offset
        self.count = CFDataGetLength(snapshot)
    }

    public static func isValid(_ data: NSData, offset: Int, count: Int) -> Bool {
        DocumentPixelMapping.isValid(length: data.length, offset: offset, count: count, page: Int(getpagesize()))
    }
}
