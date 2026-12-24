import Foundation

package enum HTMLDocumentPolicy {
    package static let maxSize: Int64 = 256 * 1024

    package static func debugBotIds(_ values: [Any]) -> Set<Int64> {
        return Set(values.compactMap { value -> Int64? in
            if let number = value as? NSNumber {
                return number.int64Value
            }
            if let string = value as? String {
                return Int64(string)
            }
            return nil
        })
    }

    package static func isHTMLDocument(mimeType: String, fileName: String?, size: Int64?) -> Bool {
        guard let size = size, size > 0, size <= maxSize else {
            return false
        }
        if mimeType.lowercased().trimmingCharacters(in: .whitespaces) == "text/html" {
            return true
        }
        if let fileName = fileName, fileName.lowercased().hasSuffix(".html") {
            return true
        }
        return false
    }
}
