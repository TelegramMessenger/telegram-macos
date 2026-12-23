import Foundation
import DocumentContactCore
import DocumentXPC

#if VCARD_LAB
public enum DocumentContactLab {
    public static var parserEntered: ((Data) -> Void)?
}
#endif

enum DocumentContactParser {
    static func parse(_ data: Data, formatPhone: (String) -> DocumentPhone?) -> DocumentContact? {
        guard !data.isEmpty, data.count <= DocumentLimits.maximumContactBytes else { return nil }
        #if VCARD_LAB
        DocumentContactLab.parserEntered?(data)
        #endif
        return DocumentVCardParser.contact(data) { formatPhone($0)?.formatted }
    }
}
