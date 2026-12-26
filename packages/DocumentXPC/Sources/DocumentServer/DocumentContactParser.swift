import Foundation
import DocumentContactCore
import DocumentXPC

enum DocumentContactParser {
    static func parse(_ data: Data, formatPhone: (String) -> DocumentPhone?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        return DocumentVCardParser.contact(data) { formatPhone($0)?.formatted }
    }
}
